import ActivityKit
import Foundation
import StackProtocols
import UserNotifications

// MARK: - Protocol

@MainActor
protocol PushSettingsViewModelProtocol: ObservableObject {
    var uiState: PushSettingsUiState { get set }
    /// The relay status, the host's accounts' repositories and which ones
    /// are on.
    func load() async
    /// "Activating your subscription…" › Try Again: the subscription is
    /// reported again and the status read again.
    func retryActivation() async
    /// The subscription flow of the status section's "See plans".
    func subscriptionFlowRequest() async -> PushSubscriptionFlowRequest
    /// The one-time prompt after the subscription lapsed: remove the
    /// webhooks (`removeWebhooks`), or keep them for 30 days.
    func answerLapsePrompt(removeWebhooks: Bool) async
    /// The webhook removal screen closed: the screen loads again.
    func webhookRemovalClosed() async
    /// Reads again whether Live Activities are allowed (back from iOS
    /// Settings).
    func refreshActivitiesAuthorization()
    func setEnabled(_ isOn: Bool, repositoryId: String, accountId: String) async
    func setScope(_ scope: CIPushScope, repositoryId: String, accountId: String) async
    /// The last failed action of the row, again.
    func retry(repositoryId: String, accountId: String) async
    /// Reads again whether notifications are allowed (back from iOS
    /// Settings).
    func refreshNotificationAuthorization() async
    /// Turns a code host alert category on or off (`PUT /v1/alert-prefs`).
    func setAlertCategory(_ category: PushAlertCategory, isOn: Bool) async
    /// Azure DevOps: the "missing scopes" sheet's buttons, "Update Token"
    /// (`updateToken`) or "Not Now".
    func closeTokenSheet(updateToken: Bool)
    /// The sheet is gone: the account's token wizard opens when asked.
    func tokenSheetDidDismiss()
    /// The token wizard closed: the scopes are checked again and, when they
    /// are there now, the repository waiting for them is turned on.
    func tokenUpdateDidFinish() async
    /// The no-account empty state's "Connect … Account": tracked, then the
    /// account wizard's entry on the host (the coordinator presents it).
    func connectAccount() -> AccountWizardEntry
}

// MARK: - UiState

/// The device on the relay.
enum PushSettingsStatus: Equatable {
    case loading
    /// Not on the relay yet: notifications never allowed and no repository
    /// turned on (the device registers with either).
    case notRegistered
    /// The relay delivers to this device.
    case ready
    /// Subscribed (StoreKit), but the relay doesn't deliver to this device
    /// yet: "Activating your subscription…" with Try Again (`isRetrying`
    /// while the report is in flight).
    case activating(isRetrying: Bool)
    /// Registered, without a subscription giving access: the paywall
    /// ("See plans"). The owner id shows in DEBUG builds only (the relay's
    /// allowlist).
    case subscriptionRequired(ownerId: String)
    /// The relay couldn't be read.
    case unavailable(message: String)
}

/// A row's action in flight, or the one that failed (for Retry).
enum PushSettingsRowAction: Equatable {
    case enable(CIPushScope)
    case disable
}

struct PushSettingsRepositoryRow: Identifiable, Equatable {
    let repository: CodeRepository
    /// Watched by Today (linked to a project, favorite or recent).
    let isWatched: Bool
    var subscription: CIPushSubscription?
    /// The scope shown (the subscription's, else the one picked before
    /// turning it on).
    var scope: CIPushScope = .mine
    var inFlight: PushSettingsRowAction?
    var failedAction: PushSettingsRowAction?
    var errorMessage: String?
    /// The error is a missing permission an admin grants: the row offers
    /// "Ask an Admin" with this request. `nil` for any other error (token
    /// scopes included: the person fixes their own token).
    var permissionRequest: CodeHostPermissionRequest?

    var id: String { repository.id }
    var isOn: Bool { subscription != nil }
    /// Azure DevOps: on although the user can't delete service hook
    /// subscriptions in the project (a note, never an error).
    var showsDeletePermissionWarning: Bool { subscription?.lacksDeletePermission ?? false }
    var isBusy: Bool { inFlight != nil }
}

struct PushSettingsAccountSection: Identifiable, Equatable {
    let account: AccountModel
    var repositories: [PushSettingsRepositoryRow] = []
    /// The repositories couldn't be read.
    var errorMessage: String?

    var id: String { account.id }
}

struct PushSettingsUiState: Equatable {
    /// The code host the screen is about (Settings › Push › GitHub or
    /// GitLab).
    var host: CodeHostKind = .github
    var areActivitiesEnabled = true
    var status: PushSettingsStatus = .loading
    var isLoading = false
    var accounts: [PushSettingsAccountSection] = []
    /// DEBUG builds: the owner id is shown (with a copy button) to add it
    /// to the relay's allowlist by hand.
    var showsOwnerId = false
    /// The subscription lapsed: "Remove webhooks" or "Keep for 30 days",
    /// once per lapse.
    var lapsePrompt: PushSettingsLapsePrompt?
    /// "Remove Webhooks" answered: the removal screen shows.
    var webhookRemoval: PushWebhookRemovalRequest?
    /// The code host alert categories (`/v1/alert-prefs`); `nil` until read
    /// (the device registers with the first repository).
    var alertPreferences: PushAlertPreferences?
    /// The categories couldn't be read, or the last change didn't go through.
    var alertPreferencesError: String?
    /// Categories whose change is in flight.
    var updatingCategories: Set<PushAlertCategory> = []
    /// Notifications are denied for the app in iOS Settings: alerts can't
    /// show (Open Settings).
    var areNotificationsDenied = false
    /// The repository search (`StackSearch`): owner/name and the short name.
    var searchQuery = ""
    /// Azure DevOps: the token lacks the push scopes. The sheet says which,
    /// then "Update Token" opens the account's token wizard.
    var tokenFlow = CodeReadOnlyTokenFlow()
    /// The account whose token the sheet and the wizard are about.
    var tokenAccount: AccountModel?
    /// Opened from an account's settings: only that account and its
    /// repositories show; `nil` (Settings › Push) for every account of `host`.
    var accountScope: String?
    /// Opened from a repository or a project: only its repositories show
    /// (`PushSettingsItemScope`); `nil` for every repository.
    var itemScope: PushSettingsItemScope?
    /// The first load is done (the empty state waits for it, so it never
    /// flashes before the accounts are read).
    var hasLoaded = false

    /// The scoped account's name (the screen's title) once loaded.
    var scopedAccountName: String? {
        guard let accountScope else { return nil }
        return accounts.first { $0.id == accountScope }?.account.name
    }

    /// Limited to one account or to some repositories (not Settings › Push).
    var isScoped: Bool { accountScope != nil || itemScope != nil }

    /// The screen's title: the scope's (a repository), the scoped
    /// account's, else the host's.
    var title: String { itemScope?.title ?? scopedAccountName ?? host.displayName }

    /// At least one account of `host` is connected.
    var hasAccounts: Bool { !accounts.isEmpty }

    /// The account provider of `host` (the empty state's tile and wizard).
    var provider: ProviderType { host.providerType }

    /// No account of `host` once loaded (Settings › Push, not one account's
    /// screen): the whole screen is the empty state, without the search.
    var showsEmptyState: Bool { hasLoaded && !isLoading && !hasAccounts && !isScoped }

    /// The repository search: hidden once loaded without any account, and
    /// on an item's screen (its few repositories all show).
    var showsSearch: Bool { itemScope == nil && (!hasLoaded || hasAccounts) }
    var hasGitHubAccounts: Bool { hasAccounts }

    /// A query is typed: only the matching repositories show; the status,
    /// notifications and Live Activities sections step aside.
    var isSearching: Bool { StackSearch.isActive(searchQuery) }

    /// The account sections shown: every section when not searching, else
    /// only the sections with a matching repository, each with its matches in
    /// the original order. Rows keep their ids, so actions on a filtered row
    /// still reach the right repository in `accounts`.
    var visibleAccounts: [PushSettingsAccountSection] {
        guard isSearching else { return accounts }
        return accounts.compactMap { section in
            let matches = StackSearch.filter(section.repositories, query: searchQuery) { row in
                [row.repository.fullPath, row.repository.name]
            }
            guard !matches.isEmpty else { return nil }
            var filtered = section
            filtered.repositories = matches
            return filtered
        }
    }

    /// The repositories shown (the search's result count).
    var visibleRepositoryCount: Int {
        visibleAccounts.reduce(0) { $0 + $1.repositories.count }
    }

    /// The list: the repositories receiving alerts first ("Receiving
    /// alerts"), then the others by account; both follow the search.
    var groupedRepositories: PushReceivingGroups<PushSettingsAccountSection, PushSettingsRepositoryRow> {
        Self.grouped(visibleAccounts)
    }

    /// The repositories receiving alerts, search aside: the list animates
    /// when one changes group (a toggle went through), not while typing.
    var receivingRepositoryIds: [String] {
        Self.grouped(accounts).receiving.map(\.id)
    }

    /// A repository receives alerts once its hook is on, after the change
    /// went through: a pending or failed toggle keeps the row where it was.
    static func grouped(_ sections: [PushSettingsAccountSection])
        -> PushReceivingGroups<PushSettingsAccountSection, PushSettingsRepositoryRow> {
        .split(sections, rows: \.repositories, isReceiving: \.isOn)
    }

    /// Searching and no repository matches.
    var showsNoResults: Bool { isSearching && visibleRepositoryCount == 0 }

    /// The Notifications section shows once the device is on the relay.
    var showsNotifications: Bool { alertPreferences != nil || alertPreferencesError != nil }

    /// The toggles of `group` on this host's screen: GitLab sends no
    /// security alerts, Azure DevOps neither security nor deployment alerts
    /// (the relay leaves them out), and only GitHub has a star webhook, so
    /// those toggles hide.
    func shownCategories(of group: PushAlertCategoryGroup) -> [PushAlertCategory] {
        group.categories.filter { category in
            switch host {
            case .github:      return true
            case .gitlab:      return category != .securityAlert && category != .star
            case .azureDevOps: return category != .securityAlert && category != .deployment && category != .star
            }
        }
    }

    /// The code host groups with at least one toggle on this host's screen
    /// (GitLab and Azure DevOps have no "Community" section).
    var shownGroups: [PushAlertCategoryGroup] {
        PushAlertCategoryGroup.codeHost.filter { !shownCategories(of: $0).isEmpty }
    }

    /// Before the relay answers, a category shows its default (a default-off
    /// toggle such as "New stars" never flashes on).
    func isAlertCategoryOn(_ category: PushAlertCategory) -> Bool {
        alertPreferences?.isOn(category) ?? category.isOnByDefault
    }
}

// MARK: - Implementation

/// Settings › Push › GitHub, GitLab or Azure DevOps (`GitHubPushSettingsView`,
/// built for `host`): the relay status, the code host alert categories and
/// the host's accounts' repositories.
///
/// Azure DevOps personal access tokens carry scopes reading doesn't need:
/// turning a repository on first checks, once per account and screen, that
/// the token can manage service hooks (`CodeHostPushScopeChecking`). When it
/// can't, nothing is turned on: a sheet names the scopes to add and offers
/// the account's token wizard ("Update Token", which replaces the token in
/// the Keychain); once it closes the scopes are checked again and the
/// repository is turned on. Account setup and reading are unchanged.
@MainActor
final class PushSettingsViewModel: PushSettingsViewModelProtocol {

    @Published var uiState = PushSettingsUiState()

    /// The webhooks brought in line with the last categories known, in the
    /// background (never blocks the screen); chained so changes apply in
    /// order. Exposed for the tests to wait on.
    private(set) var webhookEventsTask: Task<Void, Never>?

    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let service: CIPushSubscriptionManaging
    private let relay: any PushRelayClienting
    private let injectedAccess: (any PushAccessResolving)?
    /// Built on first use (StoreKit, the sync and the stored accounts).
    private lazy var access: any PushAccessResolving = injectedAccess ?? PushAccessResolver.live()
    private let providers: (any CodeHostProviderMaking)?
    private let analytics: AnalyticsTracking
    private let areActivitiesEnabled: () -> Bool
    private let notificationAuthorization: NotificationAuthorizationCenter
    private let host: CodeHostKind
    /// Azure DevOps accounts whose token passed the push scope check.
    private var accountsWithPushScopes: Set<String> = []
    /// The repository turned on once the token has the push scopes.
    private var pendingEnable: (repositoryId: String, accountId: String, scope: CIPushScope)?

    init(
        host: CodeHostKind = .github,
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        service: CIPushSubscriptionManaging? = nil,
        relay: (any PushRelayClienting)? = nil,
        access: (any PushAccessResolving)? = nil,
        providers: (any CodeHostProviderMaking)? = nil,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        areActivitiesEnabled: @escaping () -> Bool = { ActivityAuthorizationInfo().areActivitiesEnabled },
        notificationAuthorization: NotificationAuthorizationCenter = SystemNotificationAuthorizationCenter(),
        showsOwnerId: Bool = PushSettingsViewModel.isDebugBuild,
        accountScope: String? = nil,
        itemScope: PushSettingsItemScope? = nil
    ) {
        self.notificationAuthorization = notificationAuthorization
        self.host = host
        self.storage = storage ?? SwiftDataStorable.shared
        self.keychain = keychain
        self.service = service ?? CIPushSubscriptionService.shared
        self.relay = relay ?? BackendEnvironment.pushRelay
        self.injectedAccess = access
        self.providers = providers
        self.analytics = analytics
        self.areActivitiesEnabled = areActivitiesEnabled
        uiState.host = host
        uiState.showsOwnerId = showsOwnerId
        uiState.accountScope = accountScope
        uiState.itemScope = itemScope
        uiState.areActivitiesEnabled = areActivitiesEnabled()
    }

    /// The analytics screen of `host`'s settings.
    private var screen: AnalyticsScreen { host.pushSettingsScreen }

    static var isDebugBuild: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    // MARK: - Load

    func load() async {
        uiState.isLoading = true
        refreshActivitiesAuthorization()
        async let status = loadStatus()
        async let sections = loadAccounts()
        let (loadedStatus, loadedSections) = await (status, sections)
        uiState.status = loadedStatus
        uiState.accounts = loadedSections
        await loadAlertPreferences()
        await refreshNotificationAuthorization()
        uiState.hasLoaded = true
        uiState.isLoading = false
    }

    // MARK: - No account

    func connectAccount() -> AccountWizardEntry {
        let provider = host.providerType
        Log.print.info("[PushSettings] Connect \(provider.rawValue, privacy: .public) Account tapped from the empty state")
        analytics.track(.buttonTap(.pushSettingsConnectAccount, on: screen,
                                   parameters: [AnalyticsParameterKey.kind: .string(provider.rawValue)]))
        return .kind(.provider(provider))
    }

    func refreshActivitiesAuthorization() {
        uiState.areActivitiesEnabled = areActivitiesEnabled()
    }

    func refreshNotificationAuthorization() async {
        uiState.areNotificationsDenied = await notificationAuthorization.authorizationStatus() == .denied
    }

    // MARK: - Alert categories

    /// `GET /v1/alert-prefs` once the device is on the relay.
    private func loadAlertPreferences() async {
        guard relay.isRegistered else {
            uiState.alertPreferences = nil
            uiState.alertPreferencesError = nil
            return
        }
        do {
            let preferences = try await relay.alertPreferences()
            uiState.alertPreferences = preferences
            uiState.alertPreferencesError = nil
            // The relay is the source of truth (another device may have
            // changed them): stored, and the webhooks follow if needed.
            applyToWebhooks(preferences)
        } catch {
            let relayError = PushRelayError.from(error)
            Log.print.error("[PushSettings] Alert preferences not read: \(relayError.category, privacy: .public)")
            uiState.alertPreferencesError = CIWebhookError.relay(relayError).message
        }
    }

    func setAlertCategory(_ category: PushAlertCategory, isOn: Bool) async {
        guard let preferences = uiState.alertPreferences, !uiState.updatingCategories.contains(category),
              preferences.isOn(category) != isOn else { return }
        uiState.updatingCategories.insert(category)
        uiState.alertPreferencesError = nil
        // Shown at once; put back on failure.
        uiState.alertPreferences?.categories[category] = isOn
        var parameters: [String: AnalyticsValue] = [AnalyticsParameterKey.kind: .string(category.rawValue),
                                                    AnalyticsParameterKey.enabled: .bool(isOn)]
        do {
            let saved = try await relay.updateAlertPreferences([category: isOn])
            uiState.alertPreferences = saved
            applyToWebhooks(saved)
            analytics.track(.action(.toggleAlertCategory, on: screen, result: .success, parameters: parameters))
        } catch {
            let relayError = PushRelayError.from(error)
            Log.print.error("[PushSettings] Alert preference not saved: \(relayError.category, privacy: .public)")
            uiState.alertPreferences?.categories[category] = !isOn
            uiState.alertPreferencesError = CIWebhookError.relay(relayError).message
            parameters[AnalyticsParameterKey.errorCategory] = .string(CIWebhookError.relay(relayError).analyticsCategory.rawValue)
            analytics.track(.action(.toggleAlertCategory, on: screen, result: .failure, parameters: parameters))
        }
        uiState.updatingCategories.remove(category)
    }

    /// Stores `preferences` and patches the turned-on repositories' webhook
    /// events, best effort (errors are logged by the service).
    private func applyToWebhooks(_ preferences: PushAlertPreferences) {
        let previous = webhookEventsTask
        let service = service
        webhookEventsTask = Task {
            await previous?.value
            await service.applyAlertPreferences(preferences)
        }
    }

    // MARK: - Subscription

    func retryActivation() async {
        guard uiState.status == .activating(isRetrying: false) else { return }
        Log.print.info("[PushSettings] Activation retried")
        uiState.status = .activating(isRetrying: true)
        uiState.status = await loadStatus()
    }

    func subscriptionFlowRequest() async -> PushSubscriptionFlowRequest {
        Log.print.info("[PushSettings] See plans tapped")
        return await access.subscriptionFlowRequest()
    }

    func answerLapsePrompt(removeWebhooks: Bool) async {
        uiState.lapsePrompt = nil
        Log.print.info("[PushSettings] Lapse prompt answered: \(removeWebhooks ? "remove" : "keep", privacy: .public)")
        guard removeWebhooks else { return }
        uiState.webhookRemoval = PushWebhookRemovalRequest(remover: access.webhookRemover)
    }

    func webhookRemovalClosed() async {
        uiState.webhookRemoval = nil
        await load()
    }

    private func loadStatus() async -> PushSettingsStatus {
        guard relay.isConfigured else { return .unavailable(message: PushRelayError.notConfiguredMessage) }
        guard relay.isRegistered else { return .notRegistered }
        do {
            let status = try await relay.deviceStatus()
            let resolved = await access.status(for: status)
            if uiState.lapsePrompt == nil, case .subscriptionRequired = resolved {
                uiState.lapsePrompt = access.lapsePrompt(for: status)
            }
            return resolved
        } catch {
            let relayError = PushRelayError.from(error)
            Log.print.error("[PushSettings] Status not read: \(relayError.category, privacy: .public)")
            return .unavailable(message: CIWebhookError.relay(relayError).message)
        }
    }

    private func loadAccounts() async -> [PushSettingsAccountSection] {
        let accounts: [AccountModel]
        do {
            // Scoped first: the other accounts' repositories aren't fetched.
            accounts = try await storage.fetchAll(AccountModel.self)
                .scoped(to: uiState.accountScope)
                .scoped(toItems: uiState.itemScope)
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        } catch {
            Log.print.error("[PushSettings] Accounts not read: \(error.localizedDescription, privacy: .public)")
            return []
        }
        let subscriptions = await service.subscriptions()
        var sections: [PushSettingsAccountSection] = []
        for account in accounts where account.providerType.codeHost == host {
            sections.append(await section(for: account, subscriptions: subscriptions.filter { $0.accountId == account.id }))
        }
        return sections
    }

    /// Watched repositories first (in Today's order), then the others, the
    /// most recently active first; a repository turned on but no longer
    /// listed still shows (to turn it off).
    private func section(for account: AccountModel, subscriptions: [CIPushSubscription]) async -> PushSettingsAccountSection {
        var section = PushSettingsAccountSection(account: account)
        let repositories: [CodeRepository]
        do {
            repositories = try await repositoryList(of: account)
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[PushSettings] Repositories not read: \(codeHostError.category, privacy: .public)")
            section.errorMessage = codeHostError.message(host: host)
            repositories = []
        }
        let snapshot = (try? await storage.fetch(CodeHostAccountSnapshot.self, id: CodeHostAccountSnapshot.storageId(accountId: account.id))) ?? nil
        let watchedIds = snapshot?.watchedRepositoryIds ?? []
        let watchOrder = Dictionary(watchedIds.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let byId = Dictionary(subscriptions.map { ($0.repositoryId, $0) }, uniquingKeysWith: { first, _ in first })

        let sorted = repositories.sorted { lhs, rhs in
            switch (watchOrder[lhs.id], watchOrder[rhs.id]) {
            case let (left?, right?): return left < right
            case (.some, nil):        return true
            case (nil, .some):        return false
            case (nil, nil):
                let left = lhs.lastActivityAt ?? .distantPast
                let right = rhs.lastActivityAt ?? .distantPast
                if left != right { return left > right }
                return lhs.fullPath.localizedStandardCompare(rhs.fullPath) == .orderedAscending
            }
        }
        var rows = sorted.map { repository in
            let subscription = byId[repository.id]
            return PushSettingsRepositoryRow(repository: repository, isWatched: watchOrder[repository.id] != nil,
                                             subscription: subscription, scope: subscription?.scope ?? .mine)
        }
        let listed = Set(repositories.map(\.id))
        for subscription in subscriptions where !listed.contains(subscription.repositoryId) {
            rows.insert(PushSettingsRepositoryRow(repository: CodeHostCIWebhookRegistrar.repository(of: subscription), isWatched: false,
                                                  subscription: subscription, scope: subscription.scope), at: 0)
        }
        // An item's screen: only its repositories.
        if let itemScope = uiState.itemScope {
            rows = rows.filter { itemScope.contains(accountId: account.id, key: $0.repository.fullPath) }
        }
        section.repositories = rows
        return section
    }

    /// The stored list (`CodeRepositoryListCache`), else the host's.
    private func repositoryList(of account: AccountModel) async throws -> [CodeRepository] {
        let cache = (try? await storage.fetch(CodeRepositoryListCache.self, id: CodeRepositoryListCache.storageId(accountId: account.id))) ?? nil
        if let cache {
            return cache.repositories.filter(account.allowsRepository)
        }
        guard let provider = (providers ?? BackendEnvironment.codeHostProviders).makeProvider(for: account, keychain: keychain) else {
            throw CodeHostError.invalidToken
        }
        return try await provider.repositories().filter(account.allowsRepository)
    }

    // MARK: - Actions

    func setEnabled(_ isOn: Bool, repositoryId: String, accountId: String) async {
        guard let row = row(repositoryId: repositoryId, accountId: accountId), !row.isBusy, row.isOn != isOn else { return }
        await perform(isOn ? .enable(row.scope) : .disable, repositoryId: repositoryId, accountId: accountId)
    }

    func setScope(_ scope: CIPushScope, repositoryId: String, accountId: String) async {
        guard let row = row(repositoryId: repositoryId, accountId: accountId), !row.isBusy, row.scope != scope else { return }
        update(repositoryId: repositoryId, accountId: accountId) { $0.scope = scope }
        // Off: only remembered for when it's turned on.
        guard row.isOn else { return }
        await perform(.enable(scope), repositoryId: repositoryId, accountId: accountId)
    }

    func retry(repositoryId: String, accountId: String) async {
        guard let row = row(repositoryId: repositoryId, accountId: accountId), !row.isBusy, let action = row.failedAction else { return }
        await perform(action, repositoryId: repositoryId, accountId: accountId)
    }

    private func perform(_ action: PushSettingsRowAction, repositoryId: String, accountId: String) async {
        guard let section = uiState.accounts.first(where: { $0.id == accountId }),
              let row = section.repositories.first(where: { $0.id == repositoryId }) else { return }
        let account = section.account
        let wasRegistered = relay.isRegistered
        update(repositoryId: repositoryId, accountId: accountId) {
            $0.inFlight = action
            $0.errorMessage = nil
            $0.failedAction = nil
            $0.permissionRequest = nil
        }
        if case .enable(let scope) = action, !(await hasPushScopes(account, repositoryId: repositoryId, scope: scope)) {
            update(repositoryId: repositoryId, accountId: accountId) { $0.inFlight = nil }
            return
        }
        do {
            switch action {
            case .enable(let scope):
                let subscription = try await service.enable(repository: row.repository, account: account, scope: scope)
                update(repositoryId: repositoryId, accountId: accountId) {
                    $0.subscription = subscription
                    $0.scope = subscription.scope
                }
            case .disable:
                if let subscription = row.subscription {
                    try await service.disable(subscription, account: account)
                }
                update(repositoryId: repositoryId, accountId: accountId) { $0.subscription = nil }
            }
            track(action, host: row.repository.host, failure: nil)
        } catch {
            let webhookError = CIWebhookError.from(error, host: row.repository.host)
            // Turned off, but some subscriptions stayed on the host (no
            // permission to delete them): the row is off, the message says
            // what's left and who can remove it. Retrying can't help.
            let isOffWithLeftovers = action == .disable && webhookError.leavesSubscriptionsOnHost
            update(repositoryId: repositoryId, accountId: accountId) {
                if isOffWithLeftovers {
                    $0.subscription = nil
                }
                $0.errorMessage = webhookError.message
                $0.failedAction = isOffWithLeftovers ? nil : action
                $0.permissionRequest = webhookError.permissionRequest(for: row.repository)
                // The scope picked stays the one in effect.
                $0.scope = $0.subscription?.scope ?? $0.scope
            }
            track(action, host: row.repository.host, failure: webhookError)
        }
        update(repositoryId: repositoryId, accountId: accountId) { $0.inFlight = nil }
        // The first repository registered the device: its status and alert
        // categories now (and whether notifications were allowed).
        if !wasRegistered || uiState.status == .notRegistered {
            uiState.status = await loadStatus()
        }
        if uiState.alertPreferences == nil {
            await loadAlertPreferences()
        }
        await refreshNotificationAuthorization()
    }

    private func track(_ action: PushSettingsRowAction, host: CodeHostKind, failure: CIWebhookError?) {
        let name: AnalyticsAction
        var parameters: [String: AnalyticsValue] = [AnalyticsParameterKey.kind: .string(host.providerType.rawValue)]
        switch action {
        case .enable(let scope):
            name = .enableCIPush
            parameters[AnalyticsParameterKey.scope] = .string(scope.rawValue)
        case .disable:
            name = .disableCIPush
        }
        if let failure {
            parameters[AnalyticsParameterKey.errorCategory] = .string(failure.analyticsCategory.rawValue)
            analytics.track(.action(name, on: screen, result: .failure, parameters: parameters))
        } else {
            analytics.track(.action(name, on: screen, result: .success, parameters: parameters))
        }
    }

    // MARK: - Push scopes (Azure DevOps)

    /// `true` when the account's token may manage the webhooks, or its host
    /// has no scopes to check. Missing scopes: the sheet, with the
    /// repository kept for after the token update. A probe that fails for
    /// another reason shows on the row (Retry).
    private func hasPushScopes(_ account: AccountModel, repositoryId: String, scope: CIPushScope) async -> Bool {
        guard host == .azureDevOps, !accountsWithPushScopes.contains(account.id) else { return true }
        guard let checker = (providers ?? BackendEnvironment.codeHostProviders).makePushScopeChecker(for: account, keychain: keychain) else {
            return true
        }
        do {
            switch try await checker.checkPushScopes() {
            case .granted:
                accountsWithPushScopes.insert(account.id)
                return true
            case .missing:
                Log.print.notice("[PushSettings] Azure DevOps token lacks the push scopes: asking for a new one")
                pendingEnable = (repositoryId, account.id, scope)
                uiState.tokenAccount = account
                uiState.tokenFlow.showSheet()
                analytics.track(.action(.enableCIPush, on: screen, result: .failure, parameters: [
                    AnalyticsParameterKey.kind: .string(host.providerType.rawValue),
                    AnalyticsParameterKey.scope: .string(scope.rawValue),
                    AnalyticsParameterKey.errorCategory: .string(AnalyticsErrorCategory.forbidden.rawValue)
                ]))
                return false
            }
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[PushSettings] Push scopes not checked: \(codeHostError.category, privacy: .public)")
            update(repositoryId: repositoryId, accountId: account.id) {
                $0.errorMessage = codeHostError.message(host: host)
                $0.failedAction = .enable(scope)
            }
            return false
        }
    }

    func closeTokenSheet(updateToken: Bool) {
        // SwiftUI also writes `false` through the sheet's binding once a
        // button closed it: that late call changes nothing.
        guard uiState.tokenFlow.isShowingSheet else { return }
        uiState.tokenFlow.closeSheet(updateToken: updateToken)
        if !updateToken {
            showMissingScopes()
        }
    }

    func tokenSheetDidDismiss() {
        uiState.tokenFlow.sheetDidDismiss()
    }

    func tokenUpdateDidFinish() async {
        guard uiState.tokenFlow.isShowingTokenUpdate else { return }
        uiState.tokenFlow.tokenUpdateDidFinish()
        guard let pending = pendingEnable else { return }
        // Checked again with the token the wizard left in the Keychain.
        accountsWithPushScopes.remove(pending.accountId)
        guard let account = uiState.accounts.first(where: { $0.id == pending.accountId })?.account,
              let checker = (providers ?? BackendEnvironment.codeHostProviders).makePushScopeChecker(for: account, keychain: keychain),
              (try? await checker.checkPushScopes()) == .granted else {
            Log.print.notice("[PushSettings] Azure DevOps token still lacks the push scopes")
            showMissingScopes()
            return
        }
        accountsWithPushScopes.insert(account.id)
        pendingEnable = nil
        uiState.tokenAccount = nil
        await perform(.enable(pending.scope), repositoryId: pending.repositoryId, accountId: pending.accountId)
    }

    /// The repository waiting for the scopes says why it stays off (Retry
    /// checks again).
    private func showMissingScopes() {
        guard let pending = pendingEnable else { return }
        pendingEnable = nil
        update(repositoryId: pending.repositoryId, accountId: pending.accountId) {
            $0.errorMessage = PushSettingsCopy.missingPushScopes(host)
            $0.failedAction = .enable(pending.scope)
        }
    }

    // MARK: - Rows

    private func row(repositoryId: String, accountId: String) -> PushSettingsRepositoryRow? {
        uiState.accounts.first { $0.id == accountId }?.repositories.first { $0.id == repositoryId }
    }

    private func update(repositoryId: String, accountId: String, _ change: (inout PushSettingsRepositoryRow) -> Void) {
        guard let sectionIndex = uiState.accounts.firstIndex(where: { $0.id == accountId }),
              let rowIndex = uiState.accounts[sectionIndex].repositories.firstIndex(where: { $0.id == repositoryId }) else { return }
        change(&uiState.accounts[sectionIndex].repositories[rowIndex])
    }
}
