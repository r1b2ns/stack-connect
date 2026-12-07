import Foundation
import StackProtocols

// MARK: - Outcomes

/// Where a picture picked in Add › Choose Photo leads.
enum AuthenticatorAddPhotoOutcome: Equatable {
    /// A setup code to confirm.
    case draft(AuthenticatorDraft)
    /// A single-code Google Authenticator export: the import preview.
    case importPreview(AuthenticatorImportResult)
    /// One code of a multi-code export: the import scanner, for the others.
    case importScanner(seed: GoogleAuthenticatorMigrationBatch)
}

// MARK: - Protocol

@MainActor
protocol AuthenticatorAddViewModelProtocol: ObservableObject {
    var uiState: AuthenticatorAddUiState { get set }
    func load() async
    /// Choose photo: where to go next, or `nil` with `uiState.message`.
    func handlePickedImage(_ data: Data) async -> AuthenticatorAddPhotoOutcome?
    /// Import from Bitwarden: the codes of the picked export, or `nil` with
    /// `uiState.message`.
    func handleBitwardenFile(_ url: URL) async -> AuthenticatorImportResult?
    /// The file picker failed or was dismissed with an error.
    func handleFilePickerFailure(_ error: Error)
}

// MARK: - UiState

struct AuthenticatorAddUiState {
    /// Connected Apple ID / Google accounts without a linked code yet.
    var suggestions: [AuthenticatorLinkSuggestion] = []
    var message: String?
    var isReadingPhoto = false
    var isReadingFile = false
}

// MARK: - Implementation

@MainActor
final class AuthenticatorAddViewModel: AuthenticatorAddViewModelProtocol {

    @Published var uiState = AuthenticatorAddUiState()

    private let store: AuthenticatorStoring
    private let linkableAccounts: AuthenticatorLinkableAccountsProviding
    private let imageDecoder: AuthenticatorQRImageDecoding
    private let fileReader: AuthenticatorImportFileReading
    private let analytics: AnalyticsTracking

    init(
        store: AuthenticatorStoring = AuthenticatorStore.shared,
        linkableAccounts: AuthenticatorLinkableAccountsProviding? = nil,
        imageDecoder: AuthenticatorQRImageDecoding = SystemAuthenticatorQRImageDecoder(),
        fileReader: AuthenticatorImportFileReading = SecurityScopedImportFileReader(),
        analytics: AnalyticsTracking = AnalyticsService.shared
    ) {
        self.store = store
        self.linkableAccounts = linkableAccounts ?? StorageAuthenticatorLinkableAccounts()
        self.imageDecoder = imageDecoder
        self.fileReader = fileReader
        self.analytics = analytics
    }

    func load() async {
        let linkedIds = Set(((try? store.loadAll()) ?? []).compactMap(\.linkedAccountId))
        uiState.suggestions = await linkableAccounts.linkableAccounts()
            .filter { $0.isPersonalSignIn && !linkedIds.contains($0.id) }
            .map {
                AuthenticatorLinkSuggestion(
                    accountId: $0.id,
                    accountName: $0.name,
                    issuer: $0.suggestedAuthenticatorIssuer,
                    provider: $0.providerType
                )
            }
    }

    func handlePickedImage(_ data: Data) async -> AuthenticatorAddPhotoOutcome? {
        uiState.isReadingPhoto = true
        defer { uiState.isReadingPhoto = false }
        switch AuthenticatorQRPayloadResolver.resolve(await imageDecoder.payloads(in: data)) {
        case .draft(let draft):
            uiState.message = nil
            return .draft(draft)
        case .migration(let batch):
            uiState.message = nil
            return batch.batchSize > 1 ? .importScanner(seed: batch) : .importPreview(batch.result)
        case .failure(let message):
            uiState.message = message
            return nil
        }
    }

    func handleBitwardenFile(_ url: URL) async -> AuthenticatorImportResult? {
        uiState.isReadingFile = true
        defer { uiState.isReadingFile = false }
        let reader = fileReader
        do {
            // Off the main actor: a whole vault export can be a few megabytes.
            let result = try await Task.detached(priority: .userInitiated) {
                try BitwardenExportParser.parse(try reader.read(url))
            }.value
            guard !result.isEmpty else {
                uiState.message = String(localized: "No two-factor codes were found in this file.", comment: "Authenticator import: the Bitwarden export has no item with a TOTP.")
                trackFileRead(.failure, category: .validation)
                return nil
            }
            uiState.message = nil
            Log.print.info("[Authenticator] Bitwarden export read: \(result.drafts.count) code(s), \(result.skipped.count) skipped")
            trackFileRead(.success, category: nil)
            return result
        } catch let error as BitwardenExportParser.ParseError {
            Log.print.error("[Authenticator] Bitwarden export refused: \(String(describing: error), privacy: .public)")
            uiState.message = BitwardenExportParser.message(for: error)
            trackFileRead(.failure, category: error == .encrypted ? .validation : .invalidFile)
            return nil
        } catch {
            Log.print.error("[Authenticator] Reading the export failed: \(error.localizedDescription)")
            uiState.message = Self.unreadableFileMessage
            trackFileRead(.failure, category: .invalidFile)
            return nil
        }
    }

    func handleFilePickerFailure(_ error: Error) {
        Log.print.error("[Authenticator] File picker failed: \(error.localizedDescription)")
        uiState.message = Self.unreadableFileMessage
    }

    private static var unreadableFileMessage: String {
        String(localized: "The file couldn't be read.", comment: "Authenticator import: the picked export file couldn't be opened.")
    }

    /// Never the file name nor its content.
    private func trackFileRead(_ result: AnalyticsResult, category: AnalyticsErrorCategory?) {
        var parameters: [String: AnalyticsValue] = [
            AnalyticsParameterKey.kind: .string(AuthenticatorImportSource.bitwarden.rawValue)
        ]
        if let category {
            parameters[AnalyticsParameterKey.errorCategory] = .string(category.rawValue)
        }
        analytics.track(.action(.readAuthenticatorImport, on: .authenticatorAdd, result: result, parameters: parameters))
    }
}
