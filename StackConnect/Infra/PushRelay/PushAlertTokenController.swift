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

/// What the push pages tell the controller when something changes (the
/// notification permission granted, a repository or app turned on or off).
@MainActor
protocol PushAlertTokenRefreshing: AnyObject {
    /// Registers the device and its alert token with the relay, or clears
    /// the token, to match the notification permission now.
    func refresh() async
}

/// The alert pushes' side of the device (plan `push-subscription.md`,
/// Phase 3): as soon as notifications are allowed, wherever they were
/// granted (`.notificationPermissionGranted`), and at launch and every time
/// the app becomes active while they are, registers the device with the
/// relay if it isn't yet (`PushRelayClienting.ensureRegistered`, App Attest
/// included), registers for remote notifications and sends the APNs device
/// token to the relay (`PUT /v1/devices/me {alertToken}`) only when it
/// changed (the last one sent is in the Keychain).
///
/// - Every user who allows notifications, with or without a StackConnect
///   Push subscription and with nothing turned on: the device can be reached
///   later (the billing alerts, `sc.kind == "billing"`, among others).
///   Nothing here reads the subscription. The relay pushes code host, App
///   Store Connect and revenue alerts only through hooks, so a token with no
///   hook gets none of those.
/// - Notifications not allowed (denied, never answered, turned off in
///   Settings): the relay forgets the token (`alertToken: null`) if one was
///   sent; the device is not registered for it.
/// - Once per launch while a repository or App Store Connect app is on and
///   the device is registered: the webhooks' events are brought up to date
///   (`CIPushSubscriptionManaging.syncWebhookEvents`).
/// - Concurrent refreshes (the grant, the app becoming active, a toggle) run
///   one at a time: one registration, and callers that arrive meanwhile
///   share one more pass that sees their change.
/// - A failure (registration, network) is only logged: the next refresh
///   tries again.
/// - Never shows the permission prompt (asked only where it is today, e.g.
///   the push onboarding's permission step). Never answered counts as not
///   allowed.
/// - Nothing without a relay address, nor in a unit-test host.
@MainActor
final class PushAlertTokenController: PushAlertTokenRefreshing {

    static let shared: PushAlertTokenController = {
        let isUnitTestHost = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        return PushAlertTokenController(isHostEnabled: !isUnitTestHost)
    }()

    private let injectedRelay: (any PushRelayClienting)?
    private let injectedSubscriptions: CIPushSubscriptionStoring?
    private let injectedAppStoreHooks: AppStoreHookStoring?
    private let injectedRevenueHooks: AppStoreRevenueHookStoring?
    private let injectedPlayRevenueHooks: GooglePlayRevenueHookStoring?
    private let authorizationCenter: NotificationAuthorizationCenter
    private let remoteRegistrar: RemoteNotificationRegistering
    private let syncWebhookEvents: () async -> Void
    private let notificationCenter: NotificationCenter
    private let isHostEnabled: Bool
    private var hasStarted = false
    private var didSyncWebhookEvents = false
    private var observers: [NSObjectProtocol] = []
    /// The refresh running now; callers that arrive meanwhile wait for it.
    private var refreshInFlight: Task<Void, Never>?
    /// A refresh was asked while one ran: one more pass after it.
    private var needsAnotherRefresh = false
    /// The alert token being sent now (APNs' callback and a refresh may
    /// forward the same one at once).
    private var alertTokenInFlight: String?

    /// Hex of the device token APNs gave this launch.
    private(set) var deviceToken: String?
    /// Alert pushes are wanted now (notifications allowed, device registered).
    private(set) var isActive = false

    init(
        relay: (any PushRelayClienting)? = nil,
        subscriptions: CIPushSubscriptionStoring? = nil,
        appStoreHooks: AppStoreHookStoring? = nil,
        revenueHooks: AppStoreRevenueHookStoring? = nil,
        playRevenueHooks: GooglePlayRevenueHookStoring? = nil,
        authorizationCenter: NotificationAuthorizationCenter = SystemNotificationAuthorizationCenter(),
        remoteRegistrar: RemoteNotificationRegistering? = nil,
        syncWebhookEvents: (() async -> Void)? = nil,
        notificationCenter: NotificationCenter = .default,
        isHostEnabled: Bool = true
    ) {
        self.injectedRelay = relay
        self.injectedSubscriptions = subscriptions
        self.injectedAppStoreHooks = appStoreHooks
        self.injectedRevenueHooks = revenueHooks
        self.injectedPlayRevenueHooks = playRevenueHooks
        self.authorizationCenter = authorizationCenter
        self.remoteRegistrar = remoteRegistrar ?? UIApplicationRemoteNotificationRegistrar()
        self.syncWebhookEvents = syncWebhookEvents ?? {
            await CIPushSubscriptionService.shared.syncWebhookEvents()
            await AppStorePushService.shared.syncEventTypes()
        }
        self.notificationCenter = notificationCenter
        self.isHostEnabled = isHostEnabled
    }

    /// Read late: the DEBUG fake data mode swaps them at launch.
    private var relay: any PushRelayClienting { injectedRelay ?? BackendEnvironment.pushRelay }
    private lazy var subscriptions: CIPushSubscriptionStoring = injectedSubscriptions ?? CIPushSubscriptionStore()
    private lazy var appStoreHooks: AppStoreHookStoring = injectedAppStoreHooks ?? AppStoreHookStore()
    private lazy var revenueHooks: AppStoreRevenueHookStoring = injectedRevenueHooks ?? AppStoreRevenueHookStore()
    private lazy var playRevenueHooks: GooglePlayRevenueHookStoring = injectedPlayRevenueHooks ?? GooglePlayRevenueHookStore()

    // MARK: - App wiring

    /// Called once at launch: refreshes now, on every grant of the
    /// notification permission (any screen) and every time the app becomes
    /// active (notifications turned on or off in Settings meanwhile, or a
    /// registration that failed before).
    func start() {
        guard isHostEnabled, !hasStarted else { return }
        hasStarted = true
        for name in [UIApplication.didBecomeActiveNotification, .notificationPermissionGranted] {
            observers.append(notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in await self?.refresh() }
            })
        }
        Task { await refresh() }
    }

    func refresh() async {
        guard isHostEnabled else { return }
        if let refreshInFlight {
            needsAnotherRefresh = true
            await refreshInFlight.value
            return
        }
        let task = Task { [weak self] in
            guard let self else { return }
            repeat {
                self.needsAnotherRefresh = false
                await self.performRefresh()
            } while self.needsAnotherRefresh
            self.refreshInFlight = nil
        }
        refreshInFlight = task
        await task.value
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

    /// One pass: run by `refresh()`, never two at once.
    private func performRefresh() async {
        guard relay.isConfigured else {
            isActive = false
            return
        }
        let isAuthorized = await isAuthorized()
        if isAuthorized, !relay.isRegistered {
            do {
                try await relay.ensureRegistered(pushToStartToken: nil, alertToken: nil)
                Log.print.info("[PushAlerts] Device registered for alert pushes")
            } catch {
                Log.print.error("[PushAlerts] Device not registered: \(PushRelayError.from(error).category, privacy: .public)")
            }
        }
        if !didSyncWebhookEvents, relay.isRegistered, await hasAlertSources() {
            didSyncWebhookEvents = true
            await syncWebhookEvents()
        }
        guard isAuthorized else {
            await turnOff()
            return
        }
        // Registration failed: tried again on the next refresh.
        guard relay.isRegistered else {
            isActive = false
            return
        }
        isActive = true
        // Once per launch: a token the relay lost is forgotten, so the one
        // below (or APNs' callback) is sent again.
        await relay.reconcileSentTokens()
        remoteRegistrar.registerForRemoteNotifications()
        // Already known this launch (the device registered later): APNs
        // may not call back again.
        if let deviceToken {
            await forward(deviceToken)
        }
    }

    /// A repository (code host alerts), an App Store Connect app, an app
    /// with "Revenue alerts" or a Google Play account with them turned on:
    /// the hooks whose events are synced once per launch.
    private func hasAlertSources() async -> Bool {
        if !(await subscriptions.subscriptions().isEmpty) { return true }
        if await appStoreHooks.entries().contains(where: \.isEnabled) { return true }
        if !(await revenueHooks.entries().isEmpty) { return true }
        return !(await playRevenueHooks.entries().isEmpty)
    }

    /// Allowed now. Never asks: never answered (`.notDetermined`) is not
    /// allowed until a permission step grants it.
    private func isAuthorized() async -> Bool {
        let status = await authorizationCenter.authorizationStatus()
        guard status != .notDetermined else { return false }
        return NotificationPermissionService.isEnabled(status)
    }

    /// Sends `hex` unless the relay already has it (or it is being sent).
    private func forward(_ hex: String) async {
        guard hex != relay.lastAlertToken, hex != alertTokenInFlight else { return }
        alertTokenInFlight = hex
        defer { alertTokenInFlight = nil }
        do {
            try await relay.updateAlertToken(hex)
        } catch {
            Log.print.error("[PushAlerts] Alert token not sent: \(PushRelayError.from(error).category, privacy: .public)")
        }
    }

    /// Notifications not allowed: the relay forgets the alert token.
    private func turnOff() async {
        isActive = false
        guard relay.isRegistered, relay.lastAlertToken != nil else { return }
        Log.print.info("[PushAlerts] Notifications not allowed: clearing the alert token")
        do {
            try await relay.updateAlertToken(nil)
        } catch {
            Log.print.error("[PushAlerts] Alert token not cleared: \(PushRelayError.from(error).category, privacy: .public)")
        }
    }
}
