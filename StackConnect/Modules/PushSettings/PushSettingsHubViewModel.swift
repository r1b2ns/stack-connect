import Combine
import Foundation
import StackProtocols
import UserNotifications

// MARK: - Protocol

@MainActor
protocol PushSettingsHubViewModelProtocol: ObservableObject {
    var uiState: PushSettingsHubUiState { get set }
    /// Where the rows' taps and the toggles are reported: Settings › Push,
    /// or the subscription flow's "Choose what sends alerts".
    var analyticsScreen: AnalyticsScreen { get }
    /// The GitHub, GitLab, Azure DevOps and App Store Connect rows' summaries, from the device
    /// only (stored accounts, turned-on repositories and apps); then, once
    /// the device is on the relay, the "Background checks" toggle
    /// (`GET /v1/alert-prefs`).
    func load() async
    /// Turns the relay's silent background pushes on or off
    /// (`background_sync`, `PUT /v1/alert-prefs`).
    func setBackgroundSync(_ isOn: Bool) async
    /// Each time the screen appears (only reachable with a subscription,
    /// `HomeCoordinator.openPushDestination`): asks for notification
    /// permission when
    /// the user never answered the system prompt (once per call, never in a
    /// loop), otherwise reads whether notifications are off.
    func checkNotificationPermission() async
    /// Back in the foreground (from iOS Settings): reads whether
    /// notifications are off again, without asking.
    func refreshNotificationAuthorization() async
    /// "Open Settings" in the notifications-off notice.
    func openNotificationSettings(via navigator: SystemSettingsOpening)
    /// Settings › Push only (never the subscription flow's configure step):
    /// the "Subscription" section's plan and renewal status, from StoreKit.
    /// Also runs back in the foreground (a change made in the App Store).
    func loadSubscription() async
    /// "Manage Subscription": Apple's manage subscriptions sheet.
    func manageSubscription()
    /// The "renewal failed" billing push (`DeepLink.pushSubscriptionManage`)
    /// opened the screen: Apple's manage subscriptions sheet, untracked as
    /// a tap (the open is tracked as `app_opened_from`).
    func presentManageSubscriptionFromLink()
    /// Apple's sheet closed: the plan or auto-renew may have changed.
    func manageSubscriptionDismissed() async
    /// "Restore Purchases", when no subscription shows.
    func restorePurchases() async
    /// The one-time prompt after the subscription lapsed (Settings › Push
    /// only): `true` opens the webhook removal screen; `false` keeps them (the relay drops its own hooks after 30 days).
    func answerLapsePrompt(removeWebhooks: Bool) async
    /// The webhook removal screen closed: the rows' counts load again.
    func webhookRemovalClosed() async
}

// MARK: - UiState

/// A code host row's secondary text (GitHub, GitLab, Azure DevOps).
enum PushSettingsGitHubSummary: Equatable {
    case loading
    /// No account of the host connected (its screen says how to add one).
    case noAccount
    /// How many repositories of the host's accounts are turned on (0: off).
    case repositoriesOn(Int)
}

/// The App Store Connect row's secondary text.
enum PushSettingsAppStoreSummary: Equatable {
    case loading
    /// No App Store Connect account connected.
    case noAccount
    /// How many apps of the connected App Store Connect accounts are on
    /// (0: off).
    case appsOn(Int)
}

/// Settings › Push's "Subscription" section.
enum PushSettingsSubscriptionSummary: Equatable {
    case loading
    case active(PushSubscriptionStatus)
    /// No active subscription on this Apple ID (expired, refunded, bought
    /// with another one): Restore Purchases.
    case none
    /// The App Store couldn't be read.
    case unavailable
}

struct PushSettingsHubUiState: Equatable {
    var gitHub: PushSettingsGitHubSummary = .loading
    var gitLab: PushSettingsGitHubSummary = .loading
    /// Always shown, like GitHub and GitLab ("Not connected" without an
    /// account: its screen offers to connect one).
    var azureDevOps: PushSettingsGitHubSummary = .loading
    var appStoreConnect: PushSettingsAppStoreSummary = .loading
    /// Google Play: the apps of the accounts with "Release and rollout
    /// alerts" (ON by default) or "Revenue alerts" on.
    var googlePlay: PushSettingsAppStoreSummary = .loading
    /// The Google Play row shows (App Review guideline 2.3.10): while
    /// `googlePlayAccounts` is ON or a Google Play account is stored
    /// (`FeatureFlags.showsProvider(.googlePlay, accounts:)`). With the flag
    /// OFF and no Google Play account there is no Google Play row. Set by the
    /// ViewModel, live with the flag.
    var showsGooglePlay = false
    /// The code hosts not supported yet, in `CodeHostKind` order ("Coming
    /// soon"), shown whether or not the user has an account on them.
    /// The build has a push relay (`PushRelayConfiguration`); without one
    /// the screen says push isn't configured.
    var isRelayConfigured = true
    var comingSoonHosts: [CodeHostKind] = CodeHostKind.allCases.filter { !CodeHostCIWebhookRegistrar.supportedHosts.contains($0) }
    /// "Background checks" (`background_sync`); `nil` (hidden) until the
    /// device is on the relay and its categories are known.
    var backgroundSync: Bool?
    var isUpdatingBackgroundSync = false
    var backgroundSyncError: String?
    /// Notifications are denied for StackConnect in iOS Settings: the
    /// notice with "Open Settings" shows at the top.
    var areNotificationsDenied = false
    /// The "Subscription" section (Settings › Push only).
    var subscription: PushSettingsSubscriptionSummary = .loading
    /// Apple's manage subscriptions sheet (`.manageSubscriptionsSheet`).
    var isManageSubscriptionPresented = false
    var isRestoringPurchases = false
    /// Why Restore Purchases found nothing or failed.
    var subscriptionMessage: String?
    /// The subscription lapsed: "Remove Webhooks" or "Keep for 30 Days",
    /// once per lapse (shared with the provider screens'
    /// `PushLapsePromptStore`). Settings › Push only, never the
    /// subscription flow's "Choose what sends alerts".
    var lapsePrompt: PushSettingsLapsePrompt?
    /// "Remove Webhooks" answered: the removal screen shows.
    var webhookRemoval: PushWebhookRemovalRequest?

    var showsBackgroundSync: Bool { backgroundSync != nil }

    /// The code host rows, in `CodeHostKind` order: every supported host
    /// (GitHub, GitLab, Azure DevOps), with or without an account.
    var hostRows: [CodeHostKind] = CodeHostKind.allCases.filter { CodeHostCIWebhookRegistrar.supportedHosts.contains($0) }

    /// The summary of `host`'s row.
    func summary(of host: CodeHostKind) -> PushSettingsGitHubSummary {
        switch host {
        case .github:      return gitHub
        case .gitlab:      return gitLab
        case .azureDevOps: return azureDevOps
        }
    }
}

// MARK: - Implementation

/// Settings › Push: App Store Connect (`HomeRoute.pushSettingsAppStoreConnect`),
/// Google Play (`HomeRoute.pushSettingsGooglePlay`), then one row per code
/// host. GitHub, GitLab and Azure DevOps open their
/// settings (`HomeRoute.pushSettingsGitHub` / `.pushSettingsGitLab` /
/// `.pushSettingsAzureDevOps`); every row shows with or without an account
/// (each screen offers to connect one), except Google Play, which shows only
/// while `googlePlayAccounts` is ON or a Google Play account is stored
/// (`uiState.showsGooglePlay`, live with the flag).
@MainActor
final class PushSettingsHubViewModel: PushSettingsHubViewModelProtocol {

    @Published var uiState = PushSettingsHubUiState()
    let analyticsScreen: AnalyticsScreen

    private let storage: PersistentStorable
    private let service: CIPushSubscriptionManaging
    private let appStorePush: AppStorePushManaging
    private let revenueHooks: AppStoreRevenueHookStoring
    private let playRevenueHooks: GooglePlayRevenueHookStoring
    private let playReleaseAlerts: any GooglePlayReleaseAlertsSettingsStoring

    private let relay: any PushRelayClienting
    private let preferences: PushAlertPreferencesStoring
    private let analytics: AnalyticsTracking
    private let notificationAuthorization: NotificationAuthorizationCenter
    private let permission: any PushNotificationPermissionRequesting
    private let subscriptionStatus: any PushSubscriptionStatusReading
    private let purchaseRestorer: any PushPurchaseRestoring
    /// A restored subscription is reported to the push service (A2).
    private let entitlementReporter: any PushEntitlementReporting
    /// Read again after a restore or Apple's manage sheet, so the tip prompts
    /// follow the subscription (`TipJarPromptService`).
    private let supporterStatus: any SupporterStatusRefreshing
    private let injectedAccess: (any PushAccessResolving)?
    /// The lapse prompt and "Remove Webhooks". Built on first use (StoreKit,
    /// the sync and the stored accounts): only when the relay reports a
    /// device that can't push.
    private lazy var access: any PushAccessResolving = injectedAccess ?? PushAccessResolver.live()
    /// A permission check in flight: a second one (the foreground refresh
    /// racing the appearance) doesn't ask again.
    private var isCheckingPermission = false
    private let featureFlags: FeatureFlags
    /// The stored accounts of the last `load()` (`showsGooglePlay` is
    /// recomputed from them when the flags change).
    private var storedAccounts: [AccountModel] = []
    private var flagCancellable: AnyCancellable?

    init(storage: PersistentStorable? = nil, service: CIPushSubscriptionManaging? = nil, appStorePush: AppStorePushManaging? = nil,
         revenueHooks: AppStoreRevenueHookStoring? = nil,
         playRevenueHooks: GooglePlayRevenueHookStoring? = nil,
         playReleaseAlerts: (any GooglePlayReleaseAlertsSettingsStoring)? = nil,
         relay: (any PushRelayClienting)? = nil, preferences: PushAlertPreferencesStoring? = nil,
         analytics: AnalyticsTracking = AnalyticsService.shared,
         notificationAuthorization: NotificationAuthorizationCenter = SystemNotificationAuthorizationCenter(),
         permission: (any PushNotificationPermissionRequesting)? = nil,
         subscriptionStatus: (any PushSubscriptionStatusReading)? = nil,
         purchaseRestorer: (any PushPurchaseRestoring)? = nil,
         entitlementReporter: (any PushEntitlementReporting)? = nil,
         supporterStatus: (any SupporterStatusRefreshing)? = nil,
         access: (any PushAccessResolving)? = nil,
         featureFlags: FeatureFlags = .shared,
         flagChanges: AnyPublisher<Void, Never>? = nil,
         analyticsScreen: AnalyticsScreen = .pushSettings) {
        self.featureFlags = featureFlags
        self.analyticsScreen = analyticsScreen
        self.subscriptionStatus = subscriptionStatus ?? StoreKitPushSubscriptionStatusReader()
        self.purchaseRestorer = purchaseRestorer ?? StoreKitPushSubscriptionPurchasing()
        self.entitlementReporter = entitlementReporter ?? RelayPushEntitlementReporter()
        self.supporterStatus = supporterStatus ?? ActiveSubscriptionsMonitor.shared
        self.injectedAccess = access
        self.notificationAuthorization = notificationAuthorization
        self.permission = permission ?? LivePushNotificationPermission()
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.relay = relay ?? BackendEnvironment.pushRelay
        self.storage = storage
        self.preferences = preferences ?? PushAlertPreferencesStore(storage: storage)
        self.analytics = analytics
        self.service = service ?? CIPushSubscriptionService.shared
        self.appStorePush = appStorePush ?? AppStorePushService.shared
        self.revenueHooks = revenueHooks ?? AppStoreRevenueHookStore()
        self.playRevenueHooks = playRevenueHooks ?? GooglePlayRevenueHookStore()
        self.playReleaseAlerts = playReleaseAlerts ?? GooglePlayReleaseAlertsSettingsStore(storage: storage)
        updateGooglePlayVisibility()
        // Remote Config changed `googlePlayAccounts`: the Google Play row
        // follows (from the accounts of the last load, no fetch).
        flagCancellable = (flagChanges ?? FeatureFlagsStore.shared.changes)
            .sink { [weak self] in self?.updateGooglePlayVisibility() }
    }

    /// `showsGooglePlay` from the flag and the stored accounts of the last
    /// load (the single policy `FeatureFlags.showsProvider`).
    private func updateGooglePlayVisibility() {
        uiState.showsGooglePlay = featureFlags.showsProvider(.googlePlay, accounts: storedAccounts)
    }

    func load() async {
        uiState.isRelayConfigured = relay.isConfigured
        await loadSummaries()
        await loadBackgroundSync()
        await loadLapsePrompt()
    }

    // MARK: - Notification permission

    func checkNotificationPermission() async {
        guard !isCheckingPermission else { return }
        isCheckingPermission = true
        defer { isCheckingPermission = false }
        let status = await notificationAuthorization.authorizationStatus()
        guard status == .notDetermined else {
            uiState.areNotificationsDenied = status == .denied
            return
        }
        Log.print.info("[PushSettings] Notification permission not asked yet: asking")
        // The app's one prompt (same options as the push pages); a grant
        // refreshes the alert token registration.
        let allowed = await permission.requestAuthorization()
        uiState.areNotificationsDenied = !allowed
    }

    func refreshNotificationAuthorization() async {
        uiState.areNotificationsDenied = await notificationAuthorization.authorizationStatus() == .denied
    }

    func openNotificationSettings(via navigator: SystemSettingsOpening) {
        analytics.track(.buttonTap(.openSystemSettings, on: analyticsScreen))
        Log.print.info("[PushSettings] Opening the app's notification settings in iOS Settings")
        navigator.openNotificationSettings()
    }

    // MARK: - Subscription

    func loadSubscription() async {
        do {
            if let status = try await subscriptionStatus.currentStatus() {
                uiState.subscription = .active(status)
                uiState.subscriptionMessage = nil
            } else {
                uiState.subscription = .none
            }
        } catch {
            Log.print.error("[PushSettings] Subscription status not read: \(error.localizedDescription, privacy: .public)")
            // Keep what showed before (a foreground refresh offline).
            if case .active = uiState.subscription { return }
            uiState.subscription = .unavailable
        }
    }

    func manageSubscription() {
        analytics.track(.buttonTap(.pushSubscriptionManage, on: analyticsScreen))
        Log.print.info("[PushSettings] Opening the App Store's manage subscriptions sheet")
        uiState.isManageSubscriptionPresented = true
    }

    func presentManageSubscriptionFromLink() {
        Log.print.info("[PushSettings] Billing push: opening the App Store's manage subscriptions sheet")
        uiState.isManageSubscriptionPresented = true
    }

    func manageSubscriptionDismissed() async {
        uiState.isManageSubscriptionPresented = false
        await loadSubscription()
        await supporterStatus.refreshSupporterState()
    }

    func restorePurchases() async {
        guard !uiState.isRestoringPurchases else { return }
        analytics.track(.buttonTap(.pushSubscriptionRestore, on: analyticsScreen))
        uiState.isRestoringPurchases = true
        uiState.subscriptionMessage = nil
        let outcome = await purchaseRestorer.restore()
        switch outcome {
        case .restored(let entitlement):
            await entitlementReporter.report(entitlement)
            await loadSubscription()
            await supporterStatus.refreshSupporterState()
        case .nothingToRestore:
            uiState.subscriptionMessage = PushOnboardingCopy.nothingToRestore
        case .failed:
            uiState.subscriptionMessage = PushOnboardingCopy.restoreFailed
        }
        uiState.isRestoringPurchases = false
    }

    // MARK: - Lapse prompt

    /// Settings › Push asks about a lapsed subscription; "Choose what sends
    /// alerts" comes right after subscribing and never does.
    private var offersLapsePrompt: Bool { analyticsScreen == .pushSettings }

    /// The relay's status, only when the device is on it and no prompt is
    /// up; a device that can't push and has no StoreKit subscription gets
    /// the prompt once per lapse (as the provider screens). A failed read
    /// shows nothing and blocks nothing.
    private func loadLapsePrompt() async {
        guard offersLapsePrompt, uiState.lapsePrompt == nil, relay.isConfigured, relay.isRegistered else { return }
        let status: PushRelayDeviceStatus
        do {
            status = try await relay.deviceStatus()
        } catch {
            let relayError = PushRelayError.from(error)
            Log.print.error("[PushSettings] Status not read for the lapse prompt: \(relayError.category, privacy: .public)")
            return
        }
        guard !status.canPush, case .subscriptionRequired = await access.status(for: status) else { return }
        uiState.lapsePrompt = access.lapsePrompt(for: status)
        if uiState.lapsePrompt != nil {
            Log.print.notice("[PushSettings] Subscription lapsed: showing the lapse prompt")
        }
    }

    func answerLapsePrompt(removeWebhooks: Bool) async {
        uiState.lapsePrompt = nil
        Log.print.info("[PushSettings] Lapse prompt answered: \(removeWebhooks ? "remove" : "keep", privacy: .public)")
        guard removeWebhooks else { return }
        uiState.webhookRemoval = PushWebhookRemovalRequest(remover: access.webhookRemover)
    }

    func webhookRemovalClosed() async {
        uiState.webhookRemoval = nil
        await loadSummaries()
    }

    // MARK: - Rows

    private func loadSummaries() async {
        let accounts: [AccountModel]
        do {
            accounts = try await storage.fetchAll(AccountModel.self)
        } catch {
            Log.print.error("[PushSettings] Accounts not read: \(error.localizedDescription, privacy: .public)")
            uiState.gitHub = .noAccount
            uiState.gitLab = .noAccount
            uiState.azureDevOps = .noAccount
            uiState.appStoreConnect = .noAccount
            uiState.googlePlay = .noAccount
            storedAccounts = []
            updateGooglePlayVisibility()
            return
        }
        storedAccounts = accounts
        updateGooglePlayVisibility()
        await loadAppStoreConnect(accounts)
        await loadGooglePlay(accounts)
        let subscriptions = await service.subscriptions()
        uiState.gitHub = Self.summary(of: .github, accounts: accounts, subscriptions: subscriptions)
        uiState.gitLab = Self.summary(of: .gitlab, accounts: accounts, subscriptions: subscriptions)
        uiState.azureDevOps = Self.summary(of: .azureDevOps, accounts: accounts, subscriptions: subscriptions)
    }

    /// `host`'s repositories on. Only the accounts still connected count (a
    /// deleted account's repositories are turned off with it).
    private static func summary(of host: CodeHostKind, accounts: [AccountModel],
                                subscriptions: [CIPushSubscription]) -> PushSettingsGitHubSummary {
        let ids = Set(accounts.filter { $0.providerType.codeHost == host }.map(\.id))
        guard !ids.isEmpty else { return .noAccount }
        return .repositoriesOn(subscriptions.filter { $0.host == host && ids.contains($0.accountId) }.count)
    }

    // MARK: - Background checks

    /// The stored value first (no wait), then the relay's (the source of
    /// truth). Hidden before the device registers with its first app or
    /// repository: the relay has no categories for it yet.
    private func loadBackgroundSync() async {
        guard relay.isConfigured, relay.isRegistered else {
            uiState.backgroundSync = nil
            return
        }
        if uiState.backgroundSync == nil {
            uiState.backgroundSync = await preferences.preferences().isOn(.backgroundSync)
        }
        do {
            let current = try await relay.alertPreferences()
            await preferences.save(current)
            uiState.backgroundSync = current.isOn(.backgroundSync)
            uiState.backgroundSyncError = nil
        } catch {
            let relayError = PushRelayError.from(error)
            Log.print.error("[PushSettings] Alert preferences not read: \(relayError.category, privacy: .public)")
            uiState.backgroundSyncError = CIWebhookError.relay(relayError).message
        }
    }

    func setBackgroundSync(_ isOn: Bool) async {
        guard let current = uiState.backgroundSync, current != isOn, !uiState.isUpdatingBackgroundSync else { return }
        uiState.isUpdatingBackgroundSync = true
        uiState.backgroundSyncError = nil
        uiState.backgroundSync = isOn
        var parameters: [String: AnalyticsValue] = [AnalyticsParameterKey.kind: .string(PushAlertCategory.backgroundSync.rawValue),
                                                    AnalyticsParameterKey.enabled: .bool(isOn)]
        do {
            let saved = try await relay.updateAlertPreferences([.backgroundSync: isOn])
            await preferences.save(saved)
            uiState.backgroundSync = saved.isOn(.backgroundSync)
            analytics.track(.action(.toggleAlertCategory, on: analyticsScreen, result: .success, parameters: parameters))
        } catch {
            let relayError = PushRelayError.from(error)
            Log.print.error("[PushSettings] Background checks not saved: \(relayError.category, privacy: .public)")
            uiState.backgroundSync = !isOn
            uiState.backgroundSyncError = CIWebhookError.relay(relayError).message
            parameters[AnalyticsParameterKey.errorCategory] = .string(AppStorePushError.relay(relayError).analyticsCategory.rawValue)
            analytics.track(.action(.toggleAlertCategory, on: analyticsScreen, result: .failure, parameters: parameters))
        }
        uiState.isUpdatingBackgroundSync = false
    }

    // MARK: - Summaries

    /// Apps on of the App Store Connect accounts still connected: an app
    /// counts once when its webhook alerts or its "Revenue alerts" (or
    /// both) are on.
    private func loadAppStoreConnect(_ accounts: [AccountModel]) async {
        let appleIds = Set(accounts.filter { $0.providerType == .apple }.map(\.id))
        guard !appleIds.isEmpty else {
            uiState.appStoreConnect = .noAccount
            return
        }
        let webhookApps = await appStorePush.entries().filter { appleIds.contains($0.accountId) }.map(\.appKey)
        let revenueApps = await revenueHooks.entries().filter { appleIds.contains($0.accountId) }.map(\.appKey)
        uiState.appStoreConnect = .appsOn(Set(webhookApps).union(revenueApps).count)
    }

    /// Apps of the Google Play accounts still connected with an alert on:
    /// every stored app (archived ones left out) of an account with "Release
    /// and rollout alerts" on, and the apps of its "Revenue alerts" hook.
    /// Each app counts once.
    private func loadGooglePlay(_ accounts: [AccountModel]) async {
        let playIds = Set(accounts.filter { $0.providerType == .googlePlay }.map(\.id))
        guard !playIds.isEmpty else {
            uiState.googlePlay = .noAccount
            return
        }
        var apps = Set(await playRevenueHooks.entries()
            .filter { playIds.contains($0.accountId) }
            .flatMap { entry in entry.apps.map { "\(entry.accountId)|\($0.packageName)" } })
        let releaseAlertsOff = await playReleaseAlerts.offAccountIds()
        for accountId in playIds.subtracting(releaseAlertsOff) {
            let items = ((try? await storage.fetch([GooglePlayAppItem].self, id: GooglePlayAppItem.cacheKey(accountId: accountId))) ?? nil) ?? []
            apps.formUnion(items.filter { !$0.isArchived }.map { "\(accountId)|\($0.packageName)" })
        }
        uiState.googlePlay = .appsOn(apps.count)
    }
}
