import Combine
import Foundation
import StackProtocols

// MARK: - Protocol

/// The code host engine of the account wizard (GitHub, GitLab, Azure DevOps):
/// the token form, its validation, the repositories it reaches and the save.
@MainActor
protocol CodeHostConnectionViewModelProtocol: ObservableObject {
    var uiState: CodeHostConnectionUiState { get set }
    /// Repositories step: ticks or unticks one repository.
    func toggleRepository(_ id: String)
    /// Repositories step: "Select All" / "Select None".
    func setAllRepositoriesSelected(_ selected: Bool)
}

// MARK: - UiState

struct CodeHostConnectionUiState {
    let host: CodeHostKind
    /// The account whose token is replaced (reconnect), `nil` for a new one.
    let reconnectAccount: AccountModel?

    var token = ""
    /// GitLab only; blank means gitlab.com.
    var instanceURL = ""
    /// Azure DevOps only.
    var organization = ""
    var accountName = ""

    var isBusy = false
    var errorMessage: String?
    /// Who the token belongs to, once validated.
    var user: CodeHostUser?
    /// The credentials that passed validation, until they are saved (then
    /// cleared, so the token doesn't stay in memory).
    var validatedCredentials: CodeHostCredentials?
    /// Where the validated account lives ("gitlab.example.com",
    /// "dev.azure.com/northwind"), kept for the review after the save.
    var locationLabel: String?
    /// What the token reaches, once validated.
    var repositories: [CodeRepository] = []
    var selectedIds: Set<String> = []
    var isSaved = false

    init(host: CodeHostKind, reconnectAccount: AccountModel? = nil) {
        self.host = host
        self.reconnectAccount = reconnectAccount
    }

    /// The form has what validation needs (no network call yet).
    var canValidate: Bool {
        guard !CodeHostInput.normalizedToken(token).isEmpty else { return false }
        if host == .azureDevOps {
            return !organization.trimmingCharacters(in: .whitespaces).isEmpty
        }
        return true
    }

    var areAllSelected: Bool {
        !repositories.isEmpty && selectedIds.count == repositories.count
    }

    /// Repositories step: at least one picked (or nothing to pick).
    var hasSelection: Bool {
        repositories.isEmpty || !selectedIds.isEmpty
    }

    var canSave: Bool {
        validatedCredentials != nil && hasSelection
            && !accountName.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Anything was typed (`has_input` of the wizard's cancel).
    var hasCredentialInput: Bool {
        !token.isEmpty || !instanceURL.isEmpty || !organization.isEmpty
    }

    /// The scope saved on the account (`AccountModel.appsBundles`): `nil`
    /// with every repository ticked, so repositories the token reaches later
    /// show up too.
    var scope: [String]? {
        guard !areAllSelected, !repositories.isEmpty else { return nil }
        return repositories.filter { selectedIds.contains($0.id) }.map(\.fullPath).sorted()
    }

    var selectedRepositories: [CodeRepository] {
        repositories.filter { selectedIds.contains($0.id) }
    }
}

// MARK: - Implementation

/// Validates a personal access token against its host (`currentUser`, then
/// `repositories`), lets the person narrow the repositories, and saves the
/// account: the token in the Keychain (`CodeHostCredentials`), the account
/// and its first repository list (`CodeRepositoryListCache`) in storage.
/// Reconnect replaces the token of an existing account in place.
@MainActor
final class CodeHostConnectionViewModel: CodeHostConnectionViewModelProtocol {

    @Published var uiState: CodeHostConnectionUiState

    /// Every create / reconnect attempt: `nil` when it worked, else why not
    /// (`AccountWizardSession`).
    var onAttempt: ((AnalyticsFailure?) -> Void)?

    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking
    private let now: () -> Date

    init(
        host: CodeHostKind,
        reconnectAccount: AccountModel? = nil,
        storage: PersistentStorable,
        keychain: KeyStorable,
        analytics: AnalyticsTracking,
        providers: (any CodeHostProviderMaking)? = nil,
        now: @escaping () -> Date = Date.init
    ) {
        var state = CodeHostConnectionUiState(host: host, reconnectAccount: reconnectAccount)
        if let account = reconnectAccount,
           let stored = CodeHostCredentials.load(accountId: account.id, keychain: keychain) {
            // The token is typed again; where it lives is kept.
            state.instanceURL = stored.instanceURL?.absoluteString ?? ""
            state.organization = stored.organization ?? ""
        }
        self.uiState = state
        self.storage = storage
        self.keychain = keychain
        self.analytics = analytics
        self.providers = providers ?? BackendEnvironment.codeHostProviders
        self.now = now
    }

    // MARK: - Credentials

    /// Checks the form, then the token at the host: who it belongs to and
    /// the repositories it reaches (all ticked). - Returns: `true` when the
    /// wizard can move on.
    func validate() async -> Bool {
        guard uiState.canValidate, !uiState.isBusy else { return false }
        uiState.errorMessage = nil
        guard var credentials = makeCredentials() else {
            record(.validation)
            return false
        }
        if uiState.reconnectAccount == nil, let duplicate = await duplicateAccount(of: credentials) {
            uiState.errorMessage = String(localized: "An account with these credentials already exists: \"\(duplicate.name)\".")
            record(.duplicate)
            return false
        }

        if let account = uiState.reconnectAccount, let owner = otherLocation(of: account, than: credentials) {
            refuseOtherOwner(owner)
            return false
        }

        uiState.isBusy = true
        defer { uiState.isBusy = false }
        var provider = providers.makeProvider(credentials: credentials)
        do {
            var user = try await provider.currentUser()
            if let account = uiState.reconnectAccount, let owner = await otherOwner(of: account, than: user) {
                refuseOtherOwner(owner)
                return false
            }
            if credentials.host == .azureDevOps, let typed = credentials.organization {
                let organization = await organizationToStore(typed: typed, provider: provider)
                if organization != typed {
                    credentials.organization = organization
                    provider = providers.makeProvider(credentials: credentials)
                    // Azure DevOps names the organization as the user.
                    user = CodeHostUser(login: organization, displayName: user.displayName, id: user.id)
                }
            }
            let repositories = uiState.reconnectAccount == nil ? try await provider.repositories() : []
            uiState.user = user
            uiState.validatedCredentials = credentials
            uiState.locationLabel = credentials.locationLabel
            uiState.repositories = repositories
            uiState.selectedIds = Set(repositories.map(\.id))
            if uiState.accountName.trimmingCharacters(in: .whitespaces).isEmpty {
                uiState.accountName = user.suggestedAccountName
            }
            Log.print.info("[CodeHostConnection] \(credentials.host.rawValue, privacy: .public) token accepted (\(repositories.count) repositories)")
            return true
        } catch {
            let codeHostError = CodeHostError.from(error)
            uiState.errorMessage = codeHostError.message(host: credentials.host)
            uiState.validatedCredentials = nil
            uiState.locationLabel = nil
            Log.print.notice("[CodeHostConnection] \(credentials.host.rawValue, privacy: .public) token rejected: \(codeHostError.category, privacy: .public)")
            record(Self.failure(for: codeHostError))
            return false
        }
    }

    /// Reconnect: validates the new token, then replaces the stored one.
    /// - Returns: `true` once replaced.
    func reconnect() async -> Bool {
        guard let account = uiState.reconnectAccount else { return false }
        guard await validate(), let credentials = uiState.validatedCredentials else {
            analytics.track(.action(.updateToken, on: .accountWizardCredentials, result: .failure, parameters: kindParameters))
            return false
        }
        credentials.save(accountId: account.id, keychain: keychain)
        uiState.token = ""
        // The Keychain has it now: no copy of the token stays in memory.
        uiState.validatedCredentials = nil
        analytics.track(.action(.updateToken, on: .accountWizardCredentials, result: .success, parameters: kindParameters))
        Log.print.info("[CodeHostConnection] Token replaced for a \(credentials.host.rawValue, privacy: .public) account")
        AccountsChange.post()
        onAttempt?(nil)
        return true
    }

    /// Azure DevOps: the organization the account keeps. Reconnect keeps
    /// the stored one as it is (its repository ids, push subscriptions and
    /// annotations are spelled with it); a new account takes the host's
    /// spelling, else the typed name lowercased
    /// (`CodeHostInput.canonicalOrganization`).
    private func organizationToStore(typed: String, provider: any CodeHostProviding) async -> String {
        if let account = uiState.reconnectAccount,
           let stored = CodeHostCredentials.load(accountId: account.id, keychain: keychain)?.organization,
           stored.caseInsensitiveCompare(typed) == .orderedSame {
            return stored
        }
        let reported = await (provider as? any CodeHostOrganizationNaming)?.canonicalOrganization()
        return CodeHostInput.canonicalOrganization(typed: typed, reported: reported)
    }

    // MARK: - Same owner (reconnect)

    /// Reconnect: where the account lives (GitLab instance, Azure DevOps
    /// organization) when the new credentials point elsewhere, else `nil`.
    private func otherLocation(of account: AccountModel, than credentials: CodeHostCredentials) -> String? {
        guard let stored = CodeHostCredentials.load(accountId: account.id, keychain: keychain),
              stored.host == credentials.host,
              let location = stored.locationLabel,
              location.caseInsensitiveCompare(credentials.locationLabel ?? "") != .orderedSame else { return nil }
        return location
    }

    /// Reconnect: the account's user (as the sync stored it) when the new
    /// token belongs to another one, else `nil` (also when unknown).
    private func otherOwner(of account: AccountModel, than user: CodeHostUser) async -> String? {
        let id = CodeHostAccountSnapshot.storageId(accountId: account.id)
        guard let snapshot = try? await storage.fetch(CodeHostAccountSnapshot.self, id: id), let known = snapshot.user,
              known.login.caseInsensitiveCompare(user.login) != .orderedSame else { return nil }
        return known.login
    }

    /// A token of another user or organization can't replace this account's:
    /// its repositories, caches and Today data belong to the first one.
    private func refuseOtherOwner(_ owner: String) {
        uiState.errorMessage = String(localized: "code.write.reconnect.otherOwner",
                                      defaultValue: "This account belongs to \(owner). Create the new token with that same user or organization.",
                                      comment: "Account wizard, replacing a code host token: the new token is of another user, organization or GitLab address. The placeholder is the account's user login, organization or address.")
        uiState.validatedCredentials = nil
        Log.print.notice("[CodeHostConnection] Token refused: another owner")
        record(.validation)
    }

    private func makeCredentials() -> CodeHostCredentials? {
        let token = CodeHostInput.normalizedToken(uiState.token)
        switch uiState.host {
        case .github:
            return CodeHostCredentials(host: .github, token: token)
        case .gitlab:
            guard let url = CodeHostInput.normalizedInstanceURL(uiState.instanceURL) else {
                if CodeHostInput.isInsecureInstanceURL(uiState.instanceURL) {
                    uiState.errorMessage = String(localized: "The address must start with https://, like https://gitlab.example.com.",
                                                  comment: "Account wizard, GitLab: the instance URL starts with http://, which is refused (the token must not travel unencrypted).")
                } else {
                    uiState.errorMessage = String(localized: "Enter the address of your GitLab, like https://gitlab.example.com.",
                                                  comment: "Account wizard, GitLab: the instance URL is not a URL.")
                }
                return nil
            }
            return CodeHostCredentials(host: .gitlab, token: token, instanceURL: url)
        case .azureDevOps:
            guard let organization = CodeHostInput.normalizedOrganization(uiState.organization) else {
                uiState.errorMessage = String(localized: "Enter the organization name as it appears in dev.azure.com/organization.",
                                              comment: "Account wizard, Azure DevOps: the organization is empty or invalid.")
                return nil
            }
            return CodeHostCredentials(host: .azureDevOps, token: token, organization: organization)
        }
    }

    /// A stored account of the same host with the same token.
    private func duplicateAccount(of credentials: CodeHostCredentials) async -> AccountModel? {
        let accounts = (try? await storage.fetchAll(AccountModel.self)) ?? []
        return accounts.first { account in
            account.providerType == credentials.host.providerType
                && CodeHostCredentials.load(accountId: account.id, keychain: keychain)?.token == credentials.token
        }
    }

    // MARK: - Repositories

    func toggleRepository(_ id: String) {
        analytics.track(.buttonTap(.toggleRepository, on: .accountWizardItems))
        if uiState.selectedIds.contains(id) {
            uiState.selectedIds.remove(id)
        } else {
            uiState.selectedIds.insert(id)
        }
    }

    func setAllRepositoriesSelected(_ selected: Bool) {
        analytics.track(.buttonTap(selected ? .selectAll : .selectNone, on: .accountWizardItems))
        uiState.selectedIds = selected ? Set(uiState.repositories.map(\.id)) : []
    }

    // MARK: - Save

    /// Saves the account, its token and its first repository list.
    func save() async {
        // Saved already (its credentials are cleared): nothing to do again.
        guard !uiState.isSaved else { return }
        guard uiState.canSave, !uiState.isBusy, let credentials = uiState.validatedCredentials else {
            if uiState.accountName.trimmingCharacters(in: .whitespaces).isEmpty {
                uiState.errorMessage = String(localized: "Account name is required.")
            }
            trackCreate(failure: .validation)
            return
        }
        uiState.isBusy = true
        defer { uiState.isBusy = false }
        uiState.errorMessage = nil

        let account = AccountModel(
            name: uiState.accountName.trimmingCharacters(in: .whitespaces),
            providerType: credentials.host.providerType,
            role: .unspecified,
            appsBundles: uiState.scope,
            authMethod: .accessToken
        )
        credentials.save(accountId: account.id, keychain: keychain)
        do {
            try await storage.save(account, id: account.id)
        } catch {
            keychain.removeObject(forKey: CodeHostCredentials.storageKey(accountId: account.id))
            uiState.errorMessage = error.userFacingMessage
            Log.print.error("[CodeHostConnection] Saving the account failed: \(error.localizedDescription)")
            trackCreate(failure: AnalyticsFailure(error: error, category: .storage))
            return
        }
        // Best effort: the account screen opens on this list right away.
        let cache = CodeRepositoryListCache(
            accountId: account.id,
            repositories: uiState.repositories.filter(account.allowsRepository),
            fetchedAt: now()
        )
        try? await storage.save(cache, id: CodeRepositoryListCache.storageId(accountId: account.id))

        uiState.token = ""
        // The Keychain has it now: no copy of the token stays in memory.
        uiState.validatedCredentials = nil
        uiState.isSaved = true
        AccountsChange.post()
        Log.print.info("[CodeHostConnection] Account saved: \(account.name)")
        trackCreate(failure: nil)
    }

    // MARK: - Analytics

    private var kindParameters: [String: AnalyticsValue] {
        [
            AnalyticsParameterKey.kind: .string(uiState.host.providerType.rawValue),
            AnalyticsParameterKey.authMethod: .string(AccountAuthMethod.accessToken.analyticsValue)
        ]
    }

    private func trackCreate(failure: AnalyticsFailure?) {
        var parameters = kindParameters
        if let failure {
            parameters.merge(failure.parameters) { _, new in new }
        } else {
            parameters[AnalyticsParameterKey.count] = .int(uiState.selectedIds.count)
        }
        analytics.track(.action(.createAccount, on: .accountWizardReview, result: failure == nil ? .success : .failure, parameters: parameters))
        onAttempt?(failure)
    }

    /// A failed validation, reported as a `create_account` failure.
    private func record(_ failure: AnalyticsFailure) {
        guard uiState.reconnectAccount == nil else {
            onAttempt?(failure)
            return
        }
        trackCreate(failure: failure)
    }

    static func failure(for error: CodeHostError) -> AnalyticsFailure {
        error.analyticsFailure
    }
}

// MARK: - Token pages

extension CodeHostKind {

    /// The name the token pages are pre-filled with.
    static let prefilledTokenName = "StackConnect"
    /// The description the token pages are pre-filled with (a URL
    /// parameter, so not localized).
    static let prefilledTokenDescription = "Access for the StackConnect app"

    /// Where the person creates the token (opened from the Credentials step).
    ///
    /// GitHub and GitLab open their form pre-filled, read-only: GitHub's
    /// fine-grained token with Metadata, Contents, Pull requests, Actions
    /// and Issues set to read (its default expiry kept), GitLab's with the `read_api`
    /// scope. Azure DevOps has no pre-fill.
    func tokenPageURL(instanceURL: URL? = nil, organization: String? = nil) -> URL? {
        switch self {
        case .github:
            var components = URLComponents(string: "https://github.com/settings/personal-access-tokens/new")
            components?.queryItems = [
                URLQueryItem(name: "name", value: Self.prefilledTokenName),
                URLQueryItem(name: "description", value: Self.prefilledTokenDescription),
                URLQueryItem(name: "metadata", value: "read"),
                URLQueryItem(name: "contents", value: "read"),
                URLQueryItem(name: "pull_requests", value: "read"),
                URLQueryItem(name: "actions", value: "read"),
                URLQueryItem(name: "issues", value: "read")
            ]
            return components?.url
        case .gitlab:
            let base = instanceURL ?? CodeHostInput.defaultGitLabInstance
            let page = base.appendingPathComponent("-/user_settings/personal_access_tokens")
            var components = URLComponents(url: page, resolvingAgainstBaseURL: false)
            components?.queryItems = [
                URLQueryItem(name: "name", value: Self.prefilledTokenName),
                URLQueryItem(name: "description", value: Self.prefilledTokenDescription),
                URLQueryItem(name: "scopes", value: "read_api")
            ]
            return components?.url
        case .azureDevOps:
            guard let organization, !organization.isEmpty else {
                return URL(string: "https://dev.azure.com")
            }
            return URL(string: "https://dev.azure.com/\(organization)/_usersSettings/tokens")
        }
    }
}
