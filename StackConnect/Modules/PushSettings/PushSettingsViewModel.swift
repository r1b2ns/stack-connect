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
}

// MARK: - UiState

/// The device on the relay.
enum PushSettingsStatus: Equatable {
    case loading
    /// No repository turned on yet: the device registers with the first.
    case notRegistered
    /// The relay delivers to this device.
    case ready
    /// Registered, but the relay doesn't deliver to this owner yet (not on
    /// its allowlist).
    case notEnabled(ownerId: String)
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

    var id: String { repository.id }
    var isOn: Bool { subscription != nil }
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

    /// At least one account of `host` is connected.
    var hasAccounts: Bool { !accounts.isEmpty }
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

    /// Searching and no repository matches.
    var showsNoResults: Bool { isSearching && visibleRepositoryCount == 0 }

    /// The Notifications section shows once the device is on the relay.
    var showsNotifications: Bool { alertPreferences != nil || alertPreferencesError != nil }

    /// The toggles of `group` on this host's screen: GitLab sends no
    /// security alerts (the relay leaves them out), so that toggle hides.
    func shownCategories(of group: PushAlertCategoryGroup) -> [PushAlertCategory] {
        group.categories.filter { host != .gitlab || $0 != .securityAlert }
    }

    func isAlertCategoryOn(_ category: PushAlertCategory) -> Bool {
        alertPreferences?.isOn(category) ?? true
    }
}

// MARK: - Implementation

/// Settings › Push › GitHub or GitLab (`GitHubPushSettingsView`, built for
/// `host`): the relay status, the code host alert categories and the
/// host's accounts' repositories.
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
    private let providers: (any CodeHostProviderMaking)?
    private let analytics: AnalyticsTracking
    private let areActivitiesEnabled: () -> Bool
    private let notificationAuthorization: NotificationAuthorizationCenter
    private let host: CodeHostKind

    init(
        host: CodeHostKind = .github,
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        service: CIPushSubscriptionManaging? = nil,
        relay: (any PushRelayClienting)? = nil,
        providers: (any CodeHostProviderMaking)? = nil,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        areActivitiesEnabled: @escaping () -> Bool = { ActivityAuthorizationInfo().areActivitiesEnabled },
        notificationAuthorization: NotificationAuthorizationCenter = SystemNotificationAuthorizationCenter(),
        showsOwnerId: Bool = PushSettingsViewModel.isDebugBuild
    ) {
        self.notificationAuthorization = notificationAuthorization
        self.host = host
        self.storage = storage ?? SwiftDataStorable.shared
        self.keychain = keychain
        self.service = service ?? CIPushSubscriptionService.shared
        self.relay = relay ?? BackendEnvironment.pushRelay
        self.providers = providers
        self.analytics = analytics
        self.areActivitiesEnabled = areActivitiesEnabled
        uiState.host = host
        uiState.showsOwnerId = showsOwnerId
        uiState.areActivitiesEnabled = areActivitiesEnabled()
    }

    /// The analytics screen of `host`'s settings.
    private var screen: AnalyticsScreen { host == .gitlab ? .pushSettingsGitLab : .pushSettingsGitHub }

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
        uiState.isLoading = false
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

    private func loadStatus() async -> PushSettingsStatus {
        guard relay.isConfigured else { return .unavailable(message: PushRelayError.notConfiguredMessage) }
        guard relay.isRegistered else { return .notRegistered }
        do {
            let status = try await relay.deviceStatus()
            return status.canPush ? .ready : .notEnabled(ownerId: status.ownerId)
        } catch {
            let relayError = PushRelayError.from(error)
            Log.print.error("[PushSettings] Status not read: \(relayError.category, privacy: .public)")
            return .unavailable(message: CIWebhookError.relay(relayError).message)
        }
    }

    private func loadAccounts() async -> [PushSettingsAccountSection] {
        let accounts: [AccountModel]
        do {
            accounts = try await storage.fetchAll(AccountModel.self)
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
            update(repositoryId: repositoryId, accountId: accountId) {
                $0.errorMessage = webhookError.message
                $0.failedAction = action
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
