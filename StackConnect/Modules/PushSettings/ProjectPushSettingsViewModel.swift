import Foundation
import StackProtocols
import UserNotifications

// MARK: - Protocol

@MainActor
protocol ProjectPushSettingsViewModelProtocol: ObservableObject {
    var uiState: ProjectPushSettingsUiState { get set }
    /// Each provider row's "N of M on", from the device only (turned-on
    /// apps and repositories, Google Play accounts with alerts on).
    func load() async
    /// Each time the screen appears (only reachable with a subscription,
    /// through the push settings gate): asks for notification permission
    /// when never answered, otherwise reads whether notifications are off.
    func checkNotificationPermission() async
    /// Back in the foreground (from iOS Settings): whether notifications are
    /// off, without asking.
    func refreshNotificationAuthorization() async
    /// "Open Settings" in the notifications-off notice.
    func openNotificationSettings(via navigator: SystemSettingsOpening)
}

// MARK: - UiState

/// One provider of the project's items.
struct ProjectPushSettingsRow: Identifiable, Equatable {
    let destination: ScopedPushSettingsDestination
    /// The project's items of the provider.
    let itemCount: Int
    /// How many of them send alerts; `nil` while loading.
    var onCount: Int?

    var id: AccountPushSettingsDestination { destination.provider }
}

struct ProjectPushSettingsUiState: Equatable {
    let projectName: String
    var rows: [ProjectPushSettingsRow]
    /// Firebase projects of the project: no push settings, a note says so.
    let unavailableItemCount: Int
    /// The build has a push relay; without one the screen says push isn't
    /// configured (like Settings › Push).
    var isRelayConfigured = true
    /// Notifications are denied for StackConnect in iOS Settings: the
    /// notice with "Open Settings" shows at the top.
    var areNotificationsDenied = false

    /// No item of the project can send pushes.
    var isEmpty: Bool { rows.isEmpty }
}

// MARK: - Implementation

/// Edit Project › Push: the project's items grouped by provider, like
/// Settings › Push's rows, each opening the provider's push settings
/// limited to the project's items (`HomeRoute.scopedPushSettings`). Only
/// reachable through the push settings gate (an active subscription).
@MainActor
final class ProjectPushSettingsViewModel: ProjectPushSettingsViewModelProtocol {

    @Published var uiState: ProjectPushSettingsUiState

    private let service: CIPushSubscriptionManaging
    private let appStorePush: AppStorePushManaging
    private let revenueHooks: AppStoreRevenueHookStoring
    private let playRevenueHooks: GooglePlayRevenueHookStoring
    private let playReleaseAlerts: any GooglePlayReleaseAlertsSettingsStoring
    private let relay: any PushRelayClienting
    private let analytics: AnalyticsTracking
    private let notificationAuthorization: NotificationAuthorizationCenter
    private let permission: any PushNotificationPermissionRequesting
    private var isCheckingPermission = false

    init(scope: ProjectPushSettingsScope,
         storage: PersistentStorable? = nil,
         service: CIPushSubscriptionManaging? = nil,
         appStorePush: AppStorePushManaging? = nil,
         revenueHooks: AppStoreRevenueHookStoring? = nil,
         playRevenueHooks: GooglePlayRevenueHookStoring? = nil,
         playReleaseAlerts: (any GooglePlayReleaseAlertsSettingsStoring)? = nil,
         relay: (any PushRelayClienting)? = nil,
         analytics: AnalyticsTracking = AnalyticsService.shared,
         notificationAuthorization: NotificationAuthorizationCenter = SystemNotificationAuthorizationCenter(),
         permission: (any PushNotificationPermissionRequesting)? = nil) {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.service = service ?? CIPushSubscriptionService.shared
        self.appStorePush = appStorePush ?? AppStorePushService.shared
        self.revenueHooks = revenueHooks ?? AppStoreRevenueHookStore()
        self.playRevenueHooks = playRevenueHooks ?? GooglePlayRevenueHookStore()
        self.playReleaseAlerts = playReleaseAlerts ?? GooglePlayReleaseAlertsSettingsStore(storage: storage)
        self.relay = relay ?? BackendEnvironment.pushRelay
        self.analytics = analytics
        self.notificationAuthorization = notificationAuthorization
        self.permission = permission ?? LivePushNotificationPermission()
        uiState = ProjectPushSettingsUiState(
            projectName: scope.projectName,
            rows: scope.destinations.map { ProjectPushSettingsRow(destination: $0, itemCount: $0.scope.itemCount) },
            unavailableItemCount: scope.unavailableItemCount
        )
    }

    func load() async {
        uiState.isRelayConfigured = relay.isConfigured
        var rows = uiState.rows
        for index in rows.indices {
            rows[index].onCount = await onCount(of: rows[index].destination)
        }
        uiState.rows = rows
    }

    // MARK: - Summaries

    /// The scope's items sending alerts: App Store Connect apps with their
    /// webhook or "Revenue alerts" on, repositories turned on, Google Play
    /// apps whose account has "Release and rollout alerts" or "Revenue
    /// alerts" on (Google Play's alerts are per account).
    private func onCount(of destination: ScopedPushSettingsDestination) async -> Int {
        let scope = destination.scope
        switch destination.provider {
        case .appStoreConnect:
            let webhooks = await appStorePush.entries().map { ($0.accountId, $0.appId) }
            let revenue = await revenueHooks.entries().map { ($0.accountId, $0.appId) }
            let on = Set((webhooks + revenue)
                .filter { scope.contains(accountId: $0.0, key: $0.1) }
                .map { "\($0.0)|\($0.1)" })
            return on.count
        case .codeHost(let host):
            let on = Set(await service.subscriptions()
                .filter { $0.host == host && scope.contains(accountId: $0.accountId, key: $0.repositoryName) }
                .map { "\($0.accountId)|\($0.repositoryName.lowercased())" })
            return on.count
        case .googlePlay:
            let releaseOff = await playReleaseAlerts.offAccountIds()
            let revenueOn = Set(await playRevenueHooks.entries().map(\.accountId))
            return scope.itemsByAccount.reduce(0) { total, account in
                let isOn = !releaseOff.contains(account.key) || revenueOn.contains(account.key)
                return total + (isOn ? account.value.count : 0)
            }
        }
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
        Log.print.info("[ProjectPushSettings] Notification permission not asked yet: asking")
        let allowed = await permission.requestAuthorization()
        uiState.areNotificationsDenied = !allowed
    }

    func refreshNotificationAuthorization() async {
        uiState.areNotificationsDenied = await notificationAuthorization.authorizationStatus() == .denied
    }

    func openNotificationSettings(via navigator: SystemSettingsOpening) {
        analytics.track(.buttonTap(.openSystemSettings, on: .projectPushSettings))
        navigator.openNotificationSettings()
    }
}
