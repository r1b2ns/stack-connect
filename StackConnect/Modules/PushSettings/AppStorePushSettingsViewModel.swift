import ActivityKit
import Foundation
import StackProtocols
import UserNotifications

// MARK: - Protocol

@MainActor
protocol AppStorePushSettingsViewModelProtocol: ObservableObject {
    var uiState: AppStorePushSettingsUiState { get set }
    /// The relay status, the App Store Connect categories and the accounts'
    /// apps (from the device: no App Store Connect call), then the last
    /// delivery of every app on.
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
    /// Reads again whether notifications are allowed (back from iOS
    /// Settings).
    func refreshNotificationAuthorization() async
    func setEnabled(_ isOn: Bool, appId: String, accountId: String) async
    /// The last failed action of the row, again.
    func retry(appId: String, accountId: String) async
    /// "Send test": a webhook ping (D14: enabled webhooks only).
    func sendTest(appId: String, accountId: String) async
    /// "Recreate": the app's webhook was deleted in App Store Connect
    /// (`.removed`); a new webhook and relay hook replace it.
    func recreate(appId: String, accountId: String) async
    /// Turns an App Store Connect alert category on or off
    /// (`PUT /v1/alert-prefs`); the webhooks' event types follow.
    func setAlertCategory(_ category: PushAlertCategory, isOn: Bool) async
    /// "Revenue alerts" of an app: its App Store Server Notifications URLs
    /// set to a relay revenue hook (only when both are empty), or cleared.
    func setRevenueAlerts(_ isOn: Bool, appId: String, accountId: String) async
    /// The last failed "Revenue alerts" change of the row, again.
    func retryRevenueAlerts(appId: String, accountId: String) async
    /// The no-account empty state's "Connect … Account": tracked, then the
    /// account wizard's entry on App Store Connect (the coordinator presents
    /// it; the wizard offers email and password only while `appleIdSignIn`
    /// is ON).
    func connectAccount() -> AccountWizardEntry
}

// MARK: - UiState

/// A row's action in flight, or the one that failed (for Retry).
enum AppStorePushRowAction: Equatable {
    case enable
    case disable
    case test
    /// A new webhook for one deleted in App Store Connect.
    case recreate
}

/// What the app's last delivery says (the last week).
enum AppStorePushDeliveryStatus: Equatable {
    /// No delivery in the last week.
    case none
    case pending(Date?)
    case succeeded(Date?)
    /// The endpoint's HTTP status code when it answered, else App Store
    /// Connect's error message (raw: it may contain the endpoint URL, so it is
    /// only shown through `AppStorePushDeliveryLine`, which strips URLs).
    case failed(Date?, httpStatusCode: Int?, errorMessage: String?)
    /// The deliveries couldn't be read.
    case unavailable
    /// The webhook was deleted in App Store Connect: alerts stopped until
    /// "Recreate".
    case removed

    init(_ delivery: AppStoreWebhookDelivery?) {
        guard let delivery else {
            self = .none
            return
        }
        let date = delivery.sentDate ?? delivery.createdDate
        switch delivery.state {
        case .pending:   self = .pending(date)
        case .succeeded: self = .succeeded(date)
        case .failed:
            let message = delivery.errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines)
            self = .failed(date,
                           httpStatusCode: delivery.httpStatusCode,
                           errorMessage: message?.isEmpty == false ? message : nil)
        }
    }
}

/// Why an app's "Revenue alerts" are off (not an error).
enum AppStoreRevenueNotice: Equatable {
    /// The app already sends its App Store Server Notifications elsewhere:
    /// StackConnect never replaces that URL (nor shows it).
    case urlInUse
    /// The hook's URL was changed in App Store Connect since: turned off.
    case changedInAppStoreConnect

    var message: String {
        switch self {
        case .urlInUse:
            return String(localized: "This app already sends its App Store Server Notifications to another URL, like your own server. StackConnect won't replace it, so revenue alerts stay off.",
                          comment: "Settings › Push › App Store Connect: 'Revenue alerts' can't be turned on because the app's App Store Server Notifications URL is already set. 'App Store Server Notifications' is Apple's feature name.")
        case .changedInAppStoreConnect:
            return String(localized: "Revenue alerts were turned off because this app's App Store Server Notifications URL was changed in App Store Connect.",
                          comment: "Settings › Push › App Store Connect: the URL StackConnect set was replaced in App Store Connect, so 'Revenue alerts' turned off.")
        }
    }
}

struct AppStorePushAppRow: Identifiable, Equatable {
    let app: AppModel
    var entry: AppStoreHookEntry?
    var inFlight: AppStorePushRowAction?
    var failedAction: AppStorePushRowAction?
    var errorMessage: String?
    /// The key's role can't manage webhooks: "Ask an Admin" shares the steps
    /// for a new key.
    var permissionRequest: StoreAccountPermissionRequest?
    /// "Send test" went through (App Store Connect accepted the ping).
    var didSendTest = false
    var lastDelivery: AppStorePushDeliveryStatus?
    /// "Revenue alerts": the relay revenue hook set as the app's App Store
    /// Server Notifications URL.
    var revenueEntry: AppStoreRevenueHookEntry?
    var revenueInFlight: AppStorePushRowAction?
    var revenueFailedAction: AppStorePushRowAction?
    var revenueErrorMessage: String?
    /// The key's role can't set the App Store Server Notifications URL:
    /// "Ask an Admin" shares the steps for a new key.
    var revenuePermissionRequest: StoreAccountPermissionRequest?
    var revenueNotice: AppStoreRevenueNotice?

    var id: String { app.id }
    var isRevenueOn: Bool { revenueEntry != nil }
    var isRevenueBusy: Bool { revenueInFlight != nil }
    var isOn: Bool { entry != nil }
    var isBusy: Bool { inFlight != nil }
    /// The toggle's position: where the action in flight leads ("Send
    /// test" and "Recreate" keep the app on).
    var showsOn: Bool {
        switch inFlight {
        case .enable, .recreate: return true
        case .disable:           return false
        case .test, nil:         return isOn
        }
    }
    /// The webhook was deleted in App Store Connect: "Recreate" instead of
    /// "Send test".
    var isWebhookRemoved: Bool { isOn && lastDelivery == .removed }
    /// D14: a disabled webhook drops pings, so "Send test" is offered only
    /// for an enabled one (and never for a deleted one).
    var canSendTest: Bool { entry?.isEnabled == true && !isWebhookRemoved && !isBusy }
    var canRecreate: Bool { isWebhookRemoved && !isBusy }
    /// The webhook exists but is turned off in App Store Connect.
    var isWebhookDisabled: Bool { entry.map { !$0.isEnabled } ?? false }
}

struct AppStorePushAccountSection: Identifiable, Equatable {
    let account: AccountModel
    var apps: [AppStorePushAppRow] = []
    /// Why the account's apps can't be turned on: an imported account (D7),
    /// or an Apple ID session account (the webhooks need an API key).
    var unavailableReason: String?

    var id: String { account.id }
    var isEligible: Bool { unavailableReason == nil }
}

struct AppStorePushSettingsUiState: Equatable {
    var areActivitiesEnabled = true
    var status: PushSettingsStatus = .loading
    var isLoading = false
    var accounts: [AppStorePushAccountSection] = []
    /// DEBUG builds: the owner id is shown (with a copy button) to add it
    /// to the relay's allowlist by hand.
    var showsOwnerId = false
    /// The subscription lapsed: "Remove webhooks" or "Keep for 30 days",
    /// once per lapse.
    var lapsePrompt: PushSettingsLapsePrompt?
    /// "Remove Webhooks" answered: the removal screen shows.
    var webhookRemoval: PushWebhookRemovalRequest?
    /// `/v1/alert-prefs`; `nil` until read (the device registers with the
    /// first app or repository).
    var alertPreferences: PushAlertPreferences?
    var alertPreferencesError: String?
    var updatingCategories: Set<PushAlertCategory> = []
    var areNotificationsDenied = false
    /// The app search (`StackSearch`): name and bundle id.
    var searchQuery = ""
    /// Opened from an account's settings: only that account shows; `nil`
    /// (Settings › Push) for every App Store Connect account.
    var accountScope: String?
    /// Opened from an app or a project: only its apps show
    /// (`PushSettingsItemScope`); `nil` for every app.
    var itemScope: PushSettingsItemScope?
    /// The first load is done (the empty state waits for it, so it never
    /// flashes before the accounts are read).
    var hasLoaded = false
    /// New accounts of the provider may be added (its flag): the empty
    /// state offers "Connect … Account".
    var canConnectAccount = true

    var hasAccounts: Bool { !accounts.isEmpty }

    /// The empty state's tile and wizard.
    var provider: ProviderType { .apple }

    /// Limited to one account or to some apps (not Settings › Push).
    var isScoped: Bool { accountScope != nil || itemScope != nil }

    /// The screen's title: the scope's (an app), the scoped account's, else
    /// App Store Connect.
    var title: String { itemScope?.title ?? scopedAccountName ?? String(localized: "App Store Connect") }

    /// No App Store Connect account once loaded (Settings › Push, not one
    /// account's screen): the whole screen is the empty state, without the
    /// search.
    var showsEmptyState: Bool { hasLoaded && !isLoading && !hasAccounts && !isScoped }

    /// The app search: hidden once loaded without any account, and on an
    /// item's screen (its few apps all show).
    var showsSearch: Bool { itemScope == nil && (!hasLoaded || hasAccounts) }

    /// The scoped account's name (the screen's title) once loaded.
    var scopedAccountName: String? {
        guard let accountScope else { return nil }
        return accounts.first { $0.id == accountScope }?.account.name
    }

    var isSearching: Bool { StackSearch.isActive(searchQuery) }

    /// Every section when not searching, else the sections with a matching
    /// app, each with its matches in the original order.
    var visibleAccounts: [AppStorePushAccountSection] {
        guard isSearching else { return accounts }
        return accounts.compactMap { section in
            let matches = StackSearch.filter(section.apps, query: searchQuery) { row in
                [row.app.name, row.app.bundleId]
            }
            guard !matches.isEmpty else { return nil }
            var filtered = section
            filtered.apps = matches
            return filtered
        }
    }

    var visibleAppCount: Int {
        visibleAccounts.reduce(0) { $0 + $1.apps.count }
    }

    /// The list: the apps receiving alerts first ("Receiving alerts"), then
    /// the others by account; both follow the search.
    var groupedApps: PushReceivingGroups<AppStorePushAccountSection, AppStorePushAppRow> {
        Self.grouped(visibleAccounts)
    }

    /// The apps receiving alerts, search aside: the list animates when one
    /// changes group (a toggle went through), not while typing a query.
    var receivingAppIds: [String] {
        Self.grouped(accounts).receiving.map(\.id)
    }

    /// An app receives alerts once its webhook or its revenue alerts are on
    /// (after the change went through: a pending or failed toggle keeps the
    /// row where it was).
    static func isReceiving(_ row: AppStorePushAppRow) -> Bool {
        row.isOn || row.isRevenueOn
    }

    static func grouped(_ sections: [AppStorePushAccountSection]) -> PushReceivingGroups<AppStorePushAccountSection, AppStorePushAppRow> {
        .split(sections, rows: \.apps, isReceiving: isReceiving)
    }

    var showsNoResults: Bool { isSearching && visibleAppCount == 0 }

    var showsNotifications: Bool { alertPreferences != nil || alertPreferencesError != nil }

    func isAlertCategoryOn(_ category: PushAlertCategory) -> Bool {
        alertPreferences?.isOn(category) ?? category.isOnByDefault
    }
}

// MARK: - Implementation

/// Settings › Push › App Store Connect (`AppStorePushSettingsView`): the
/// relay status, the App Store Connect alert categories and, per App Store
/// Connect account, its apps (each one's webhook on or off, "Send test" and
/// the last delivery).
@MainActor
final class AppStorePushSettingsViewModel: AppStorePushSettingsViewModelProtocol {

    @Published var uiState = AppStorePushSettingsUiState()

    /// The webhooks brought in line with the categories, in the background,
    /// chained. Exposed for the tests to wait on.
    private(set) var eventTypesTask: Task<Void, Never>?

    private let storage: PersistentStorable
    private let service: AppStorePushManaging
    private let relay: any PushRelayClienting
    private let injectedAccess: (any PushAccessResolving)?
    /// Built on first use (StoreKit, the sync and the stored accounts).
    private lazy var access: any PushAccessResolving = injectedAccess ?? PushAccessResolver.live()
    private let analytics: AnalyticsTracking
    private let areActivitiesEnabled: () -> Bool
    private let notificationAuthorization: NotificationAuthorizationCenter
    private let revenue: AppStoreRevenueAlertManaging
    private let featureFlags: FeatureFlags

    init(
        storage: PersistentStorable? = nil,
        service: AppStorePushManaging? = nil,
        relay: (any PushRelayClienting)? = nil,
        access: (any PushAccessResolving)? = nil,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        areActivitiesEnabled: @escaping () -> Bool = { ActivityAuthorizationInfo().areActivitiesEnabled },
        notificationAuthorization: NotificationAuthorizationCenter = SystemNotificationAuthorizationCenter(),
        revenue: AppStoreRevenueAlertManaging? = nil,
        showsOwnerId: Bool = PushSettingsViewModel.isDebugBuild,
        accountScope: String? = nil,
        itemScope: PushSettingsItemScope? = nil,
        featureFlags: FeatureFlags = .shared
    ) {
        self.featureFlags = featureFlags
        self.storage = storage ?? SwiftDataStorable.shared
        self.service = service ?? AppStorePushService.shared
        self.relay = relay ?? BackendEnvironment.pushRelay
        self.injectedAccess = access
        self.revenue = revenue ?? AppStoreRevenueAlertService.shared
        self.analytics = analytics
        self.areActivitiesEnabled = areActivitiesEnabled
        self.notificationAuthorization = notificationAuthorization
        uiState.showsOwnerId = showsOwnerId
        uiState.accountScope = accountScope
        uiState.itemScope = itemScope
        uiState.areActivitiesEnabled = areActivitiesEnabled()
    }

    // MARK: - Load

    func load() async {
        uiState.isLoading = true
        refreshActivitiesAuthorization()
        uiState.status = await loadStatus()
        uiState.accounts = await loadAccounts()
        uiState.canConnectAccount = featureFlags.canAddAccounts(of: .apple)
        await loadRevenueEntries()
        await loadAlertPreferences()
        await refreshNotificationAuthorization()
        uiState.hasLoaded = true
        uiState.isLoading = false
        await loadDeliveries()
        await reconcileRevenue()
    }

    // MARK: - No account

    func connectAccount() -> AccountWizardEntry {
        Log.print.info("[PushSettings] Connect App Store Connect Account tapped from the empty state")
        analytics.track(.buttonTap(.pushSettingsConnectAccount, on: .pushSettingsAppStoreConnect,
                                   parameters: [AnalyticsParameterKey.kind: .string(ProviderType.apple.rawValue)]))
        return .kind(.provider(.apple))
    }

    func refreshActivitiesAuthorization() {
        uiState.areActivitiesEnabled = areActivitiesEnabled()
    }

    func refreshNotificationAuthorization() async {
        uiState.areNotificationsDenied = await notificationAuthorization.authorizationStatus() == .denied
    }

    // MARK: - Subscription

    func retryActivation() async {
        guard uiState.status == .activating(isRetrying: false) else { return }
        Log.print.info("[AppStorePushSettings] Activation retried")
        uiState.status = .activating(isRetrying: true)
        uiState.status = await loadStatus()
    }

    func subscriptionFlowRequest() async -> PushSubscriptionFlowRequest {
        Log.print.info("[AppStorePushSettings] See plans tapped")
        return await access.subscriptionFlowRequest()
    }

    func answerLapsePrompt(removeWebhooks: Bool) async {
        uiState.lapsePrompt = nil
        Log.print.info("[AppStorePushSettings] Lapse prompt answered: \(removeWebhooks ? "remove" : "keep", privacy: .public)")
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
            Log.print.error("[AppStorePushSettings] Status not read: \(relayError.category, privacy: .public)")
            return .unavailable(message: CIWebhookError.relay(relayError).message)
        }
    }

    /// Why an account's apps can't be turned on, known without a request:
    /// an imported account (D7), or an Apple ID session account (the webhook
    /// endpoints need an API key). `nil` = eligible.
    static func eligibilityError(for account: AccountModel) -> AppStorePushError? {
        if account.origin != .created { return .importedAccount }
        if account.isAppleIdSession { return .apiKeyRequired }
        return nil
    }

    /// The App Store Connect accounts (only the scoped one, if any), by
    /// name; each with its stored apps
    /// (favorites first, then by name), archived and filtered-out apps left
    /// out, except an app still turned on (to turn it off).
    private func loadAccounts() async -> [AppStorePushAccountSection] {
        let accounts: [AccountModel]
        let apps: [AppModel]
        do {
            accounts = try await storage.fetchAll(AccountModel.self)
                .filter { $0.providerType == .apple }
                .scoped(to: uiState.accountScope)
                .scoped(toItems: uiState.itemScope)
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            apps = try await storage.fetchAll(AppModel.self)
        } catch {
            Log.print.error("[AppStorePushSettings] Accounts not read: \(error.localizedDescription, privacy: .public)")
            return []
        }
        let entries = await service.entries()
        return accounts.map { account in
            let entriesByApp = Dictionary(entries.filter { $0.accountId == account.id }.map { ($0.appId, $0) },
                                          uniquingKeysWith: { first, _ in first })
            var listed = apps
                .filter { app in
                    guard app.accountId == account.id else { return false }
                    // An item's screen shows its app even when hidden (the
                    // detail it was opened from can be a hidden app's).
                    if let itemScope = uiState.itemScope { return itemScope.contains(accountId: account.id, key: app.id) }
                    return !app.isArchived && account.allowsApp(bundleId: app.bundleId)
                }
                .sorted { lhs, rhs in
                    if lhs.isFavorite != rhs.isFavorite { return lhs.isFavorite }
                    return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                }
            let listedIds = Set(listed.map(\.id))
            for entry in entriesByApp.values where !listedIds.contains(entry.appId) {
                listed.insert(AppModel(id: entry.appId, name: entry.appName, bundleId: entry.bundleId, accountId: account.id,
                                       iconUrl: entry.iconUrl), at: 0)
            }
            // An item's screen: only its apps.
            if let itemScope = uiState.itemScope {
                listed = listed.filter { itemScope.contains(accountId: account.id, key: $0.id) }
            }
            let reason = Self.eligibilityError(for: account)?.message
            return AppStorePushAccountSection(
                account: account,
                apps: listed.map { AppStorePushAppRow(app: $0, entry: entriesByApp[$0.id]) },
                unavailableReason: reason
            )
        }
    }

    /// The last delivery of every app on, best effort.
    private func loadDeliveries() async {
        for section in uiState.accounts {
            for row in section.apps {
                guard let entry = row.entry else { continue }
                await refreshDelivery(entry, account: section.account)
            }
        }
    }

    private func refreshDelivery(_ entry: AppStoreHookEntry, account: AccountModel) async {
        let status: AppStorePushDeliveryStatus
        do {
            status = AppStorePushDeliveryStatus(try await service.lastDelivery(of: entry, account: account))
        } catch {
            let pushError = AppStorePushError.from(error)
            Log.print.notice("[AppStorePushSettings] Deliveries not read: \(pushError.analyticsCategory.rawValue, privacy: .public)")
            status = pushError == .webhookRemoved ? .removed : .unavailable
        }
        update(appId: entry.appId, accountId: entry.accountId) { $0.lastDelivery = status }
    }

    // MARK: - Alert categories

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
            // The relay is the source of truth: the webhooks follow if needed.
            applyToWebhooks(preferences)
        } catch {
            let relayError = PushRelayError.from(error)
            Log.print.error("[AppStorePushSettings] Alert preferences not read: \(relayError.category, privacy: .public)")
            uiState.alertPreferencesError = CIWebhookError.relay(relayError).message
        }
    }

    func setAlertCategory(_ category: PushAlertCategory, isOn: Bool) async {
        guard let preferences = uiState.alertPreferences, !uiState.updatingCategories.contains(category),
              preferences.isOn(category) != isOn else { return }
        uiState.updatingCategories.insert(category)
        uiState.alertPreferencesError = nil
        uiState.alertPreferences?.categories[category] = isOn
        var parameters: [String: AnalyticsValue] = [AnalyticsParameterKey.kind: .string(category.rawValue),
                                                    AnalyticsParameterKey.enabled: .bool(isOn)]
        do {
            let saved = try await relay.updateAlertPreferences([category: isOn])
            uiState.alertPreferences = saved
            applyToWebhooks(saved)
            analytics.track(.action(.toggleAlertCategory, on: .pushSettingsAppStoreConnect, result: .success, parameters: parameters))
        } catch {
            let relayError = PushRelayError.from(error)
            Log.print.error("[AppStorePushSettings] Alert preference not saved: \(relayError.category, privacy: .public)")
            uiState.alertPreferences?.categories[category] = !isOn
            uiState.alertPreferencesError = CIWebhookError.relay(relayError).message
            parameters[AnalyticsParameterKey.errorCategory] = .string(AppStorePushError.relay(relayError).analyticsCategory.rawValue)
            analytics.track(.action(.toggleAlertCategory, on: .pushSettingsAppStoreConnect, result: .failure, parameters: parameters))
        }
        uiState.updatingCategories.remove(category)
    }

    private func applyToWebhooks(_ preferences: PushAlertPreferences) {
        let previous = eventTypesTask
        let service = service
        eventTypesTask = Task {
            await previous?.value
            await service.applyAlertPreferences(preferences)
        }
    }

    // MARK: - Actions

    func setEnabled(_ isOn: Bool, appId: String, accountId: String) async {
        guard let row = row(appId: appId, accountId: accountId), !row.isBusy, row.isOn != isOn else { return }
        await perform(isOn ? .enable : .disable, appId: appId, accountId: accountId)
    }

    func retry(appId: String, accountId: String) async {
        guard let row = row(appId: appId, accountId: accountId), !row.isBusy, let action = row.failedAction else { return }
        await perform(action, appId: appId, accountId: accountId)
    }

    func sendTest(appId: String, accountId: String) async {
        guard let row = row(appId: appId, accountId: accountId), row.canSendTest else { return }
        await perform(.test, appId: appId, accountId: accountId)
    }

    func recreate(appId: String, accountId: String) async {
        guard let row = row(appId: appId, accountId: accountId), row.canRecreate else { return }
        await perform(.recreate, appId: appId, accountId: accountId)
    }

    private func perform(_ action: AppStorePushRowAction, appId: String, accountId: String) async {
        guard let section = uiState.accounts.first(where: { $0.id == accountId }),
              let row = section.apps.first(where: { $0.id == appId }) else { return }
        let account = section.account
        let wasRegistered = relay.isRegistered
        update(appId: appId, accountId: accountId) {
            $0.inFlight = action
            $0.errorMessage = nil
            $0.failedAction = nil
            $0.permissionRequest = nil
            $0.didSendTest = false
        }
        do {
            switch action {
            case .enable:
                if let error = Self.eligibilityError(for: account) { throw error }
                let entry = try await service.enable(app: row.app, account: account)
                update(appId: appId, accountId: accountId) {
                    $0.entry = entry
                    $0.lastDelivery = AppStorePushDeliveryStatus.none
                }
            case .disable:
                if let entry = row.entry {
                    try await service.disable(entry, account: account)
                }
                update(appId: appId, accountId: accountId) {
                    $0.entry = nil
                    $0.lastDelivery = nil
                }
            case .test:
                guard let entry = row.entry else { break }
                try await service.sendTest(entry, account: account)
                update(appId: appId, accountId: accountId) { $0.didSendTest = true }
            case .recreate:
                guard let entry = row.entry else { break }
                if let error = Self.eligibilityError(for: account) { throw error }
                let renewed = try await service.recreate(entry, app: row.app, account: account)
                update(appId: appId, accountId: accountId) {
                    $0.entry = renewed
                    $0.lastDelivery = AppStorePushDeliveryStatus.none
                }
            }
            track(action, failure: nil)
        } catch {
            let pushError = AppStorePushError.from(error)
            if action == .test, pushError == .webhookRemoved {
                // The delivery line says it ("Deleted in App Store Connect")
                // and offers "Recreate": no error text or Retry repeating it.
                update(appId: appId, accountId: accountId) { $0.lastDelivery = .removed }
            } else {
                update(appId: appId, accountId: accountId) {
                    $0.errorMessage = pushError.message
                    $0.failedAction = action
                    $0.permissionRequest = StoreAccountPermissionRequest.appStore(pushError, purpose: .webhooks)
                }
            }
            track(action, failure: pushError)
        }
        update(appId: appId, accountId: accountId) { $0.inFlight = nil }
        if action == .test, let row = self.row(appId: appId, accountId: accountId), let entry = row.entry, !row.isWebhookRemoved {
            await refreshDelivery(entry, account: account)
        }
        // The first app registered the device: its status and categories now.
        if !wasRegistered || uiState.status == .notRegistered {
            uiState.status = await loadStatus()
        }
        if uiState.alertPreferences == nil {
            await loadAlertPreferences()
        }
        await refreshNotificationAuthorization()
    }

    private func track(_ action: AppStorePushRowAction, failure: AppStorePushError?) {
        let name: AnalyticsAction
        switch action {
        case .enable:   name = .enableAppStorePush
        case .disable:  name = .disableAppStorePush
        case .test:     name = .sendAppStorePushTest
        case .recreate: name = .recreateAppStorePush
        }
        if let failure {
            analytics.track(.action(name, on: .pushSettingsAppStoreConnect, result: .failure,
                                    parameters: [AnalyticsParameterKey.errorCategory: .string(failure.analyticsCategory.rawValue)]))
        } else {
            analytics.track(.action(name, on: .pushSettingsAppStoreConnect, result: .success))
        }
    }

    // MARK: - Revenue alerts

    /// Each app's revenue hook; an app no longer listed (archived) but
    /// still on is shown, to turn it off.
    private func loadRevenueEntries() async {
        let entries = await revenue.entries()
        for entry in entries {
            guard let sectionIndex = uiState.accounts.firstIndex(where: { $0.id == entry.accountId }) else { continue }
            if !uiState.accounts[sectionIndex].apps.contains(where: { $0.id == entry.appId }) {
                let app = AppModel(id: entry.appId, name: entry.appName, bundleId: "", accountId: entry.accountId)
                uiState.accounts[sectionIndex].apps.insert(AppStorePushAppRow(app: app), at: 0)
            }
            update(appId: entry.appId, accountId: entry.accountId) { $0.revenueEntry = entry }
        }
    }

    /// Every app on, its URLs read back: a hook whose URL was changed in
    /// App Store Connect turns off (and goes).
    private func reconcileRevenue() async {
        for section in uiState.accounts where section.isEligible {
            for row in section.apps {
                guard let entry = row.revenueEntry, !row.isRevenueBusy else { continue }
                if await revenue.reconcile(entry, account: section.account) == .dropped {
                    update(appId: entry.appId, accountId: entry.accountId) {
                        $0.revenueEntry = nil
                        $0.revenueNotice = .changedInAppStoreConnect
                    }
                }
            }
        }
    }

    func setRevenueAlerts(_ isOn: Bool, appId: String, accountId: String) async {
        guard let row = row(appId: appId, accountId: accountId), !row.isRevenueBusy, row.isRevenueOn != isOn else { return }
        await performRevenue(isOn ? .enable : .disable, appId: appId, accountId: accountId)
    }

    func retryRevenueAlerts(appId: String, accountId: String) async {
        guard let row = row(appId: appId, accountId: accountId), !row.isRevenueBusy, let action = row.revenueFailedAction else { return }
        await performRevenue(action, appId: appId, accountId: accountId)
    }

    private func performRevenue(_ action: AppStorePushRowAction, appId: String, accountId: String) async {
        guard let section = uiState.accounts.first(where: { $0.id == accountId }),
              let row = section.apps.first(where: { $0.id == appId }) else { return }
        let account = section.account
        let wasRegistered = relay.isRegistered
        update(appId: appId, accountId: accountId) {
            $0.revenueInFlight = action
            $0.revenueErrorMessage = nil
            $0.revenueFailedAction = nil
            $0.revenuePermissionRequest = nil
            $0.revenueNotice = nil
        }
        let name: AnalyticsAction = action == .disable ? .disableRevenueAlerts : .enableRevenueAlerts
        do {
            switch action {
            case .enable:
                if let error = Self.eligibilityError(for: account) { throw error }
                switch try await revenue.enable(app: row.app, account: account) {
                case .enabled(let entry):
                    update(appId: appId, accountId: accountId) { $0.revenueEntry = entry }
                    analytics.track(.action(name, on: .pushSettingsAppStoreConnect, result: .success))
                case .urlInUse:
                    update(appId: appId, accountId: accountId) { $0.revenueNotice = .urlInUse }
                    analytics.track(.action(name, on: .pushSettingsAppStoreConnect, result: .failure,
                                            parameters: [AnalyticsParameterKey.errorCategory: .string(AnalyticsErrorCategory.duplicate.rawValue)]))
                }
            case .disable:
                if let entry = row.revenueEntry {
                    try await revenue.disable(entry, account: account)
                }
                update(appId: appId, accountId: accountId) { $0.revenueEntry = nil }
                analytics.track(.action(name, on: .pushSettingsAppStoreConnect, result: .success))
            case .test, .recreate:
                break
            }
        } catch {
            let pushError = AppStorePushError.from(error)
            update(appId: appId, accountId: accountId) {
                $0.revenueErrorMessage = Self.revenueMessage(for: pushError)
                $0.revenueFailedAction = action
                $0.revenuePermissionRequest = StoreAccountPermissionRequest.appStore(pushError, purpose: .serverNotifications)
            }
            analytics.track(.action(name, on: .pushSettingsAppStoreConnect, result: .failure,
                                    parameters: [AnalyticsParameterKey.errorCategory: .string(pushError.analyticsCategory.rawValue)]))
        }
        update(appId: appId, accountId: accountId) { $0.revenueInFlight = nil }
        // The first app registered the device: its status and categories now.
        if !wasRegistered || uiState.status == .notRegistered {
            uiState.status = await loadStatus()
        }
        if uiState.alertPreferences == nil {
            await loadAlertPreferences()
        }
        await refreshNotificationAuthorization()
    }

    /// The row's message: worded for the server notification URLs where
    /// the webhook wording wouldn't fit.
    static func revenueMessage(for error: AppStorePushError) -> String {
        switch error {
        case .missingRole:
            return String(localized: "This key can't change the app's App Store Server Notifications URL. Use a key with the Account Holder, Admin or App Manager role.",
                          comment: "Settings › Push › App Store Connect: 'Revenue alerts' failed with 403. Account Holder, Admin and App Manager are App Store Connect role names.")
        case .rejected:
            return String(localized: "App Store Connect refused the App Store Server Notifications URL. Try again later.",
                          comment: "Settings › Push › App Store Connect: App Store Connect refused to set the app's server notification URL (409/422).")
        case .relay(.rejected(statusCode: 409)):
            return String(localized: "Revenue alerts are on for 20 apps, the most allowed. Turn one off, then try again.",
                          comment: "Settings › Push › App Store Connect: the push service refused a 21st revenue hook.")
        default:
            return error.message
        }
    }

    // MARK: - Rows

    private func row(appId: String, accountId: String) -> AppStorePushAppRow? {
        uiState.accounts.first { $0.id == accountId }?.apps.first { $0.id == appId }
    }

    private func update(appId: String, accountId: String, _ change: (inout AppStorePushAppRow) -> Void) {
        guard let sectionIndex = uiState.accounts.firstIndex(where: { $0.id == accountId }),
              let rowIndex = uiState.accounts[sectionIndex].apps.firstIndex(where: { $0.id == appId }) else { return }
        change(&uiState.accounts[sectionIndex].apps[rowIndex])
    }
}
