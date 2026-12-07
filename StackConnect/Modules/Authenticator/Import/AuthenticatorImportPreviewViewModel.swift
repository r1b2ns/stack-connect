import Foundation
import StackProtocols

// MARK: - Duplicates

/// When an imported code is the same as one already saved: same secret, same
/// issuer and same account (issuer and account compared trimmed and
/// case-insensitively). Codes repeated inside one import count too: only the
/// first is new.
struct AuthenticatorDuplicateKey: Hashable {
    let secret: Data
    let issuer: String
    let account: String

    init(secret: Data, issuer: String, account: String) {
        self.secret = secret
        self.issuer = Self.normalized(issuer)
        self.account = Self.normalized(account)
    }

    init(_ account: AuthenticatorAccount) {
        self.init(secret: account.secret, issuer: account.issuer, account: account.accountName)
    }

    init(_ draft: AuthenticatorDraft) {
        self.init(secret: draft.secret, issuer: draft.issuer, account: draft.accountName)
    }

    private static func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

// MARK: - Protocol

@MainActor
protocol AuthenticatorImportPreviewViewModelProtocol: ObservableObject {
    var uiState: AuthenticatorImportPreviewUiState { get set }
    /// Marks the codes already saved ("Already added") and selects the others.
    func load()
    /// Selects / unselects a new code ("Already added" ones can't be).
    func toggle(_ candidateId: Int)
    /// Select All / Select None (new codes only).
    func setAllSelected(_ selected: Bool)
    /// Saves the selected codes: their count (for the toast), or `nil` with
    /// `uiState.errorMessage`.
    func importSelected() async -> Int?
}

// MARK: - UiState

/// A code found by an import.
struct AuthenticatorImportCandidate: Identifiable, Equatable {
    /// Position in the import.
    let id: Int
    let draft: AuthenticatorDraft
    /// Already saved (or earlier in this import): shown as "Already added",
    /// never selected.
    var isDuplicate = false
    var isSelected = true

    var title: String {
        draft.issuer.isEmpty ? draft.accountName : draft.issuer
    }

    /// The account, under the issuer (none when it is already the title).
    var subtitle: String? {
        draft.issuer.isEmpty || draft.accountName.isEmpty ? nil : draft.accountName
    }
}

/// How the import preview is shown, which decides its way out: a pushed
/// step keeps the system Back button only; Cancel (closing the Add sheet) is
/// shown only when the preview is the root of its stack.
enum AuthenticatorImportPreviewPresentation: Equatable {
    /// Pushed on the Add sheet's stack (every current path: Bitwarden file,
    /// Google scanner, Add › Choose Photo, Scan QR Code reading an export).
    case pushed
    /// The first screen of its own stack: no Back button.
    case stackRoot

    var showsCancel: Bool { self == .stackRoot }
}

struct AuthenticatorImportPreviewUiState {
    let source: AuthenticatorImportSource
    let presentation: AuthenticatorImportPreviewPresentation
    var candidates: [AuthenticatorImportCandidate]
    let skipped: [AuthenticatorImportSkip]
    var isImporting = false
    var errorMessage: String?

    init(
        result: AuthenticatorImportResult,
        source: AuthenticatorImportSource,
        presentation: AuthenticatorImportPreviewPresentation = .pushed
    ) {
        self.source = source
        self.presentation = presentation
        candidates = result.drafts.enumerated().map { AuthenticatorImportCandidate(id: $0.offset, draft: $0.element) }
        skipped = result.skipped
    }

    /// Cancel in the toolbar: only without a Back button (stack root).
    var showsCancel: Bool { presentation.showsCancel }

    var selectedCount: Int { candidates.filter(\.isSelected).count }

    /// Codes not already added.
    var selectableCount: Int { candidates.filter { !$0.isDuplicate }.count }

    var areAllSelected: Bool { selectedCount == selectableCount }

    var canImport: Bool { selectedCount > 0 && !isImporting }

    /// "Import 3 Codes".
    var importButtonTitle: String {
        String(localized: "Import \(selectedCount) codes", comment: "Authenticator import preview: button that saves the selected codes. The parameter is how many.")
    }

    var title: String {
        switch source {
        case .googleAuthenticator:
            return String(localized: "Import from Google Authenticator", comment: "Authenticator: import the codes of a Google Authenticator export.")
        case .bitwarden:
            return String(localized: "Import from Bitwarden", comment: "Authenticator: import the codes of a Bitwarden export file.")
        }
    }
}

// MARK: - Implementation

@MainActor
final class AuthenticatorImportPreviewViewModel: AuthenticatorImportPreviewViewModelProtocol {

    @Published var uiState: AuthenticatorImportPreviewUiState

    private let store: AuthenticatorStoring
    private let analytics: AnalyticsTracking
    private let now: () -> Date
    private var hasLoaded = false

    init(
        result: AuthenticatorImportResult,
        source: AuthenticatorImportSource,
        presentation: AuthenticatorImportPreviewPresentation = .pushed,
        store: AuthenticatorStoring = AuthenticatorStore.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        now: @escaping () -> Date = Date.init
    ) {
        self.uiState = AuthenticatorImportPreviewUiState(result: result, source: source, presentation: presentation)
        self.store = store
        self.analytics = analytics
        self.now = now
    }

    func load() {
        // Once: coming back to the screen keeps the user's picks.
        guard !hasLoaded else { return }
        hasLoaded = true
        let saved: [AuthenticatorAccount]
        do {
            saved = try store.loadAll()
        } catch {
            Log.print.error("[Authenticator] Failed to load codes for the import: \(error.localizedDescription)")
            saved = []
        }
        var known = Set(saved.map(AuthenticatorDuplicateKey.init))
        for index in uiState.candidates.indices {
            let isNew = known.insert(AuthenticatorDuplicateKey(uiState.candidates[index].draft)).inserted
            uiState.candidates[index].isDuplicate = !isNew
            uiState.candidates[index].isSelected = isNew
        }
    }

    func toggle(_ candidateId: Int) {
        guard let index = uiState.candidates.firstIndex(where: { $0.id == candidateId }),
              !uiState.candidates[index].isDuplicate else { return }
        uiState.candidates[index].isSelected.toggle()
    }

    func setAllSelected(_ selected: Bool) {
        for index in uiState.candidates.indices where !uiState.candidates[index].isDuplicate {
            uiState.candidates[index].isSelected = selected
        }
    }

    func importSelected() async -> Int? {
        guard uiState.canImport else { return nil }
        uiState.isImporting = true
        defer { uiState.isImporting = false }

        do {
            var nextOrder = (try store.loadAll().map(\.sortOrder).max() ?? -1) + 1
            let createdAt = now()
            // Unlinked: they land in "Other services"; Edit links them later.
            let accounts = uiState.candidates.filter(\.isSelected).map { candidate -> AuthenticatorAccount in
                defer { nextOrder += 1 }
                let draft = candidate.draft
                return AuthenticatorAccount(
                    issuer: draft.issuer,
                    accountName: draft.accountName,
                    secret: draft.secret,
                    algorithm: draft.algorithm,
                    digits: draft.digits,
                    period: draft.period,
                    sortOrder: nextOrder,
                    linkedAccountId: nil,
                    createdAt: createdAt
                )
            }
            try store.save(accounts)
            Log.print.info("[Authenticator] Imported \(accounts.count) code(s) from \(self.uiState.source.rawValue, privacy: .public)")
            analytics.track(.action(.importAuthenticatorCodes, on: .authenticatorImportPreview, result: .success, parameters: [
                AnalyticsParameterKey.count: .int(accounts.count),
                AnalyticsParameterKey.kind: .string(uiState.source.rawValue)
            ]))
            return accounts.count
        } catch {
            Log.print.error("[Authenticator] Import failed: \(error.localizedDescription)")
            uiState.errorMessage = String(localized: "The codes couldn't be saved to the Keychain.", comment: "Authenticator import: saving the imported codes failed.")
            analytics.track(.action(.importAuthenticatorCodes, on: .authenticatorImportPreview, result: .failure, parameters: [
                AnalyticsParameterKey.kind: .string(uiState.source.rawValue),
                AnalyticsParameterKey.errorCategory: .string(AnalyticsErrorCategory.storage.rawValue)
            ]))
            return nil
        }
    }
}
