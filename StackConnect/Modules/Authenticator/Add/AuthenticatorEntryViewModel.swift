import Foundation

// MARK: - Mode

/// What the setup key form is used for.
enum AuthenticatorEntryMode: Hashable {
    /// Typing a setup key; `link` preselects a connected account (Suggested).
    case manual(link: AuthenticatorLinkSuggestion?)
    /// Confirming a scanned / picked QR code before saving it.
    case scanned(AuthenticatorDraft)
    /// Renaming / relinking a saved code (the key can't change).
    case edit(AuthenticatorAccount)
}

// MARK: - Key validation

/// Validation of a typed setup key: Base32, spaces ignored, at least 80 bits.
enum AuthenticatorKeyValidation {

    enum Issue: Error, Equatable {
        case empty
        case invalidCharacters
        case tooShort
    }

    /// 80 bits: the shortest key services hand out in practice.
    static let minimumByteCount = 10

    static func validate(_ key: String) -> Result<Data, Issue> {
        do {
            let data = try Base32.decode(key)
            guard data.count >= minimumByteCount else { return .failure(.tooShort) }
            return .success(data)
        } catch Base32.DecodingError.empty {
            return .failure(.empty)
        } catch {
            return .failure(.invalidCharacters)
        }
    }

    static func message(for issue: Issue) -> String? {
        switch issue {
        case .empty:
            return nil
        case .invalidCharacters:
            return String(localized: "The key can only contain the letters A–Z and the digits 2–7.", comment: "Authenticator setup key form: the key has characters outside Base32.")
        case .tooShort:
            return String(localized: "This key is too short.", comment: "Authenticator setup key form: the key decodes to fewer than 10 bytes.")
        }
    }
}

// MARK: - Renaming

/// Renaming a saved code: shared by Edit Code and the list's Rename, so both
/// clean the names and save the same way.
enum AuthenticatorAccountRenaming {

    /// A name as saved: surrounding spaces and newlines removed.
    static func cleaned(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `account` with the cleaned names and `linkedAccountId`, saved to
    /// `store`.
    @discardableResult
    static func save(
        _ account: AuthenticatorAccount,
        issuer: String,
        accountName: String,
        linkedAccountId: String?,
        to store: AuthenticatorStoring
    ) throws -> AuthenticatorAccount {
        var account = account
        account.issuer = cleaned(issuer)
        account.accountName = cleaned(accountName)
        account.linkedAccountId = linkedAccountId
        try store.save(account)
        Log.print.info("[Authenticator] Code renamed")
        return account
    }
}

// MARK: - Protocol

@MainActor
protocol AuthenticatorEntryViewModelProtocol: ObservableObject {
    var uiState: AuthenticatorEntryUiState { get set }
    func load() async
    /// Saves the code; `true` when the form can close.
    func save() async -> Bool
}

// MARK: - UiState

struct AuthenticatorEntryUiState {
    let mode: AuthenticatorEntryMode
    var issuer = ""
    var accountName = ""
    var secretKey = ""
    var linkedAccountId: String?
    var algorithm: OTPAlgorithm = .sha1
    var digits = 6
    var period: TimeInterval = 30
    var linkableAccounts: [AccountModel] = []
    var isSaving = false
    var errorMessage: String?

    init(mode: AuthenticatorEntryMode) {
        self.mode = mode
        switch mode {
        case .manual(let link):
            issuer = link?.issuer ?? ""
            accountName = link?.accountName ?? ""
            linkedAccountId = link?.accountId
        case .scanned(let draft):
            issuer = draft.issuer
            accountName = draft.accountName
            algorithm = draft.algorithm
            digits = draft.digits
            period = draft.period
        case .edit(let account):
            issuer = account.issuer
            accountName = account.accountName
            linkedAccountId = account.linkedAccountId
            algorithm = account.algorithm
            digits = account.digits
            period = account.period
        }
    }

    /// Only a typed code shows the key field and editable advanced options.
    var isManual: Bool {
        if case .manual = mode { return true }
        return false
    }

    var isEditing: Bool {
        if case .edit = mode { return true }
        return false
    }

    var keyValidation: Result<Data, AuthenticatorKeyValidation.Issue> {
        AuthenticatorKeyValidation.validate(secretKey)
    }

    /// The message under the key field (nothing while it is empty).
    var keyMessage: String? {
        guard isManual, case .failure(let issue) = keyValidation else { return nil }
        return AuthenticatorKeyValidation.message(for: issue)
    }

    private var trimmedIssuer: String { AuthenticatorAccountRenaming.cleaned(issuer) }
    private var trimmedAccount: String { AuthenticatorAccountRenaming.cleaned(accountName) }

    var canSave: Bool {
        guard !isSaving, !(trimmedIssuer.isEmpty && trimmedAccount.isEmpty) else { return false }
        if isManual {
            guard case .success = keyValidation else { return false }
            return !trimmedIssuer.isEmpty
        }
        return true
    }

    var title: String {
        switch mode {
        case .manual:  return String(localized: "Enter Setup Key", comment: "Authenticator: add a code by typing its setup key.")
        case .scanned: return String(localized: "Add Code", comment: "Authenticator list: toolbar button that adds a code.")
        case .edit:    return String(localized: "Edit Code", comment: "Authenticator: title of the form that renames a code.")
        }
    }

    var cleanedIssuer: String { trimmedIssuer }
    var cleanedAccountName: String { trimmedAccount }
}

// MARK: - Implementation

@MainActor
final class AuthenticatorEntryViewModel: AuthenticatorEntryViewModelProtocol {

    @Published var uiState: AuthenticatorEntryUiState

    private let store: AuthenticatorStoring
    private let linkableAccounts: AuthenticatorLinkableAccountsProviding
    private let now: () -> Date

    init(
        mode: AuthenticatorEntryMode,
        store: AuthenticatorStoring = AuthenticatorStore.shared,
        linkableAccounts: AuthenticatorLinkableAccountsProviding? = nil,
        now: @escaping () -> Date = Date.init
    ) {
        self.uiState = AuthenticatorEntryUiState(mode: mode)
        self.store = store
        self.linkableAccounts = linkableAccounts ?? StorageAuthenticatorLinkableAccounts()
        self.now = now
    }

    func load() async {
        uiState.linkableAccounts = await linkableAccounts.linkableAccounts()
        // A link to an account that is gone is dropped from the picker.
        if let id = uiState.linkedAccountId, !uiState.linkableAccounts.contains(where: { $0.id == id }) {
            uiState.linkedAccountId = nil
        }
    }

    func save() async -> Bool {
        guard uiState.canSave else { return false }
        uiState.isSaving = true
        defer { uiState.isSaving = false }

        do {
            switch uiState.mode {
            case .manual:
                guard case .success(let secret) = uiState.keyValidation else { return false }
                try add(secret: secret)
            case .scanned(let draft):
                try add(secret: draft.secret)
            case .edit(let account):
                try AuthenticatorAccountRenaming.save(
                    account,
                    issuer: uiState.issuer,
                    accountName: uiState.accountName,
                    linkedAccountId: uiState.linkedAccountId,
                    to: store
                )
            }
            return true
        } catch {
            Log.print.error("[Authenticator] Saving a code failed: \(error.localizedDescription)")
            uiState.errorMessage = String(localized: "The code couldn't be saved to the Keychain.", comment: "Authenticator: saving a code failed.")
            return false
        }
    }

    private func add(secret: Data) throws {
        let nextOrder = (try store.loadAll().map(\.sortOrder).max() ?? -1) + 1
        let account = AuthenticatorAccount(
            issuer: uiState.cleanedIssuer,
            accountName: uiState.cleanedAccountName,
            secret: secret,
            algorithm: uiState.algorithm,
            digits: uiState.digits,
            period: uiState.period,
            sortOrder: nextOrder,
            linkedAccountId: uiState.linkedAccountId,
            createdAt: now()
        )
        try store.save(account)
        Log.print.info("[Authenticator] Code added (\(account.algorithm.rawValue, privacy: .public), \(account.digits) digits)")
    }
}
