import Combine
import UIKit
import UserNotifications

// MARK: - Remote notification registration

/// `UIApplication.registerForRemoteNotifications()` behind a protocol, so
/// the alert token rules are unit tested without APNs.
@MainActor
protocol RemoteNotificationRegistering: AnyObject {
    func registerForRemoteNotifications()
}

@MainActor
final class UIApplicationRemoteNotificationRegistrar: RemoteNotificationRegistering {
    func registerForRemoteNotifications() {
        UIApplication.shared.registerForRemoteNotifications()
    }
}

// MARK: - Controller

/// What Settings › Push tells the controller when the repositories turned
/// on change.
@MainActor
protocol PushAlertTokenRefreshing: AnyObject {
    /// Registers for, or stops, the alert pushes to match the flag and the
    /// repositories turned on now.
    func refresh() async
}

/// The code host alert pushes' side of the device (plan
/// `push-subscription.md`, Phase 3): asks notification permission (through
/// `NotificationPermissionService`) when the first repository is turned on
/// and at launch while one is, registers for remote notifications and sends
/// the APNs device token to the relay (`PUT /v1/devices/me {alertToken}`)
/// only when it changed (the last one sent is in the Keychain).
///
/// - Flag `ciLiveActivity` OFF, or no repository nor App Store Connect app
///   turned on (webhook or "Revenue alerts"): the relay forgets the token
///   (`alertToken: null`).
/// - Once per launch while ON: the webhooks' events are brought up to date
///   (`CIPushSubscriptionManaging.syncWebhookEvents`).
/// - A background launch never shows the permission prompt.
/// - Does nothing in a unit-test host.
@MainActor
final class PushAlertTokenController: PushAlertTokenRefreshing {

    static let shared: PushAlertTokenController = {
        let isUnitTestHost = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        return PushAlertTokenController(isHostEnabled: !isUnitTestHost)
    }()

    static let authorizationOptions: UNAuthorizationOptions = [.alert, .sound, .badge]

    private let injectedRelay: (any PushRelayClienting)?
    private let injectedSubscriptions: CIPushSubscriptionStoring?
    private let injectedAppStoreHooks: AppStoreHookStoring?
    private let injectedRevenueHooks: AppStoreRevenueHookStoring?
    private let injectedPlayRevenueHooks: GooglePlayRevenueHookStoring?
    private let authorizationCenter: NotificationAuthorizationCenter
    private let injectedPermission: NotificationPermissionRequesting?
    private let remoteRegistrar: RemoteNotificationRegistering
    private let canPrompt: () -> Bool
    private let syncWebhookEvents: () async -> Void
    private let featureFlags: FeatureFlags
    private let isHostEnabled: Bool
    private var cancellables: Set<AnyCancellable> = []
    private var didSyncWebhookEvents = false

    /// Hex of the device token APNs gave this launch.
    private(set) var deviceToken: String?
    /// Alert pushes are wanted now (flag ON, a repository on, registered).
    private(set) var isActive = false

    init(
        relay: (any PushRelayClienting)? = nil,
        subscriptions: CIPushSubscriptionStoring? = nil,
        appStoreHooks: AppStoreHookStoring? = nil,
        revenueHooks: AppStoreRevenueHookStoring? = nil,
        playRevenueHooks: GooglePlayRevenueHookStoring? = nil,
        authorizationCenter: NotificationAuthorizationCenter = SystemNotificationAuthorizationCenter(),
        permission: NotificationPermissionRequesting? = nil,
        remoteRegistrar: RemoteNotificationRegistering? = nil,
        canPrompt: @escaping () -> Bool = { UIApplication.shared.applicationState != .background },
        syncWebhookEvents: (() async -> Void)? = nil,
        featureFlags: FeatureFlags = .shared,
        isHostEnabled: Bool = true
    ) {
        self.injectedRelay = relay
        self.injectedSubscriptions = subscriptions
        self.injectedAppStoreHooks = appStoreHooks
        self.injectedRevenueHooks = revenueHooks
        self.injectedPlayRevenueHooks = playRevenueHooks
        self.authorizationCenter = authorizationCenter
        self.injectedPermission = permission
        self.remoteRegistrar = remoteRegistrar ?? UIApplicationRemoteNotificationRegistrar()
        self.canPrompt = canPrompt
        self.syncWebhookEvents = syncWebhookEvents ?? {
            await CIPushSubscriptionService.shared.syncWebhookEvents()
            await AppStorePushService.shared.syncEventTypes()
        }
        self.featureFlags = featureFlags
        self.isHostEnabled = isHostEnabled
    }

    /// Read late: the DEBUG fake data mode swaps them at launch.
    private var relay: any PushRelayClienting { injectedRelay ?? BackendEnvironment.pushRelay }
    private lazy var subscriptions: CIPushSubscriptionStoring = injectedSubscriptions ?? CIPushSubscriptionStore()
    private lazy var appStoreHooks: AppStoreHookStoring = injectedAppStoreHooks ?? AppStoreHookStore()
    private lazy var revenueHooks: AppStoreRevenueHookStoring = injectedRevenueHooks ?? AppStoreRevenueHookStore()
    private lazy var playRevenueHooks: GooglePlayRevenueHookStoring = injectedPlayRevenueHooks ?? GooglePlayRevenueHookStore()
    private var permission: NotificationPermissionRequesting { injectedPermission ?? NotificationPermissionService.shared }

    // MARK: - App wiring

    /// Called once at launch: follows the flag live.
    func start(flagChanges: AnyPublisher<Void, Never>? = nil) {
        guard isHostEnabled, cancellables.isEmpty else { return }
        (flagChanges ?? FeatureFlagsStore.shared.changes)
            .sink { [weak self] in
                guard let self else { return }
                Task { await self.refresh() }
            }
            .store(in: &cancellables)
        Task { await refresh() }
    }

    func refresh() async {
        guard isHostEnabled else { return }
        guard featureFlags.isEnabled(.ciLiveActivity) else {
            await turnOff()
            return
        }
        // A repository (code host alerts) or an App Store Connect app
        // (Phase 4) turned on.
        let hasRepositories = !(await subscriptions.subscriptions().isEmpty)
        let hasApps = await appStoreHooks.entries().contains(where: \.isEnabled)
        // An app with "Revenue alerts" on (its App Store Server
        // Notifications through the relay), or a Google Play account with
        // them on (its Real-time developer notifications).
        let hasAppStoreRevenueApps = !(await revenueHooks.entries().isEmpty)
        let hasPlayRevenueAccounts = !(await playRevenueHooks.entries().isEmpty)
        let hasRevenueApps = hasAppStoreRevenueApps || hasPlayRevenueAccounts
        guard hasRepositories || hasApps || hasRevenueApps else {
            await turnOff()
            return
        }
        // The first repository registers the device: nothing to send before.
        guard relay.isRegistered else {
            isActive = false
            return
        }
        isActive = true
        if !didSyncWebhookEvents {
            didSyncWebhookEvents = true
            await syncWebhookEvents()
        }
        guard await isAuthorized() else {
            Log.print.info("[PushAlerts] Notifications not allowed: no alert token")
            return
        }
        // Once per launch: a token the relay lost is forgotten, so the one
        // below (or APNs' callback) is sent again.
        await relay.reconcileSentTokens()
        remoteRegistrar.registerForRemoteNotifications()
        // Already known this launch (a repository turned on later): APNs
        // may not call back again.
        if let deviceToken {
            await forward(deviceToken)
        }
    }

    // MARK: - APNs callbacks

    /// `application(_:didRegisterForRemoteNotificationsWithDeviceToken:)`.
    func didRegister(deviceToken token: Data) async {
        let hex = token.pushTokenHex
        deviceToken = hex
        guard isActive else { return }
        await forward(hex)
    }

    /// `application(_:didFailToRegisterForRemoteNotificationsWithError:)`.
    func didFailToRegister(_ error: Error) {
        Log.print.error("[PushAlerts] Remote notification registration failed: \(error.localizedDescription, privacy: .public)")
    }

    // MARK: - Private

    /// Allowed now; asks first when the person never answered and the app
    /// is on screen.
    private func isAuthorized() async -> Bool {
        let status = await authorizationCenter.authorizationStatus()
        if status == .notDetermined {
            guard canPrompt() else { return false }
            return await permission.requestAuthorization(options: Self.authorizationOptions)
        }
        return NotificationPermissionService.isEnabled(status)
    }

    /// Sends `hex` unless the relay already has it.
    private func forward(_ hex: String) async {
        guard hex != relay.lastAlertToken else { return }
        do {
            try await relay.updateAlertToken(hex)
        } catch {
            Log.print.error("[PushAlerts] Alert token not sent: \(PushRelayError.from(error).category, privacy: .public)")
        }
    }

    /// The relay forgets the alert token (no repository on, or flag OFF).
    private func turnOff() async {
        isActive = false
        guard relay.isRegistered, relay.lastAlertToken != nil else { return }
        do {
            try await relay.updateAlertToken(nil)
        } catch {
            Log.print.error("[PushAlerts] Alert token not cleared: \(PushRelayError.from(error).category, privacy: .public)")
        }
    }
}
