import XCTest
import UserNotifications
@testable import StackConnect

/// Every user who allows notifications registers the device with the relay,
/// with or without a StackConnect Push subscription, wherever the permission
/// was granted (so they can be reached later). A device registered that way
/// changes nothing else: no lapse prompt, the gate still shows the
/// subscription flow, and the push settings say a subscription is needed.
/// Fictional values only.
@MainActor
final class PushRegistrationWithoutSubscriptionTests: XCTestCase {

    private var relay: MockPushRelayClient!
    private var center: StubNotificationAuthorizationCenter!
    private var registrar: MockRemoteNotificationRegistrar!
    private var notificationCenter: NotificationCenter!
    private var prompts: InMemoryPushLapsePromptStore!
    private var storage: MockPersistentStorable!

    override func setUp() async throws {
        try await super.setUp()
        relay = MockPushRelayClient()
        // Never subscribed: the relay can't push to this owner, no entitlement.
        relay.status = .fixture(canPush: false)
        center = StubNotificationAuthorizationCenter(status: .notDetermined)
        registrar = MockRemoteNotificationRegistrar()
        notificationCenter = NotificationCenter()
        prompts = InMemoryPushLapsePromptStore()
        storage = MockPersistentStorable()
    }

    override func tearDown() async throws {
        relay = nil
        center = nil
        registrar = nil
        notificationCenter = nil
        prompts = nil
        storage = nil
        try await super.tearDown()
    }

    private func makeController() -> PushAlertTokenController {
        PushAlertTokenController(relay: relay, subscriptions: InMemoryCIPushSubscriptionStore([]),
                                 appStoreHooks: InMemoryAppStoreHookStore(), revenueHooks: InMemoryAppStoreRevenueHookStore(),
                                 playRevenueHooks: InMemoryGooglePlayRevenueHookStore(), authorizationCenter: center,
                                 remoteRegistrar: registrar, syncWebhookEvents: {}, notificationCenter: notificationCenter)
    }

    private func makeResolver() -> PushAccessResolver {
        PushAccessResolver(entitlement: FakePushSubscriptionPurchasing(entitlement: nil), sync: MockPushEntitlementSync(),
                           lapsePrompts: prompts, webhooks: MockPushWebhooksRemover(),
                           gate: StubPushFeatureGate(isSubscribed: false))
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    // MARK: - Registration

    /// The permission asked outside the push onboarding (any screen going
    /// through `NotificationPermissionService`), by a user with no
    /// subscription and nothing turned on.
    func testANonSubscriberWhoAllowsNotificationsInANonPushFlowIsRegisteredAndTheTokenSent() async {
        let controller = makeController()
        controller.start()
        await controller.refresh()
        XCTAssertEqual(relay.registerCalls, 0, "Never answered: nothing yet")
        let analytics = MockAnalyticsTracker()
        let permission = NotificationPermissionService(center: center, analytics: analytics, userProperties: analytics,
                                                       notificationCenter: notificationCenter)

        let granted = await permission.requestAuthorization(options: [.alert, .sound])
        await waitUntil { self.relay.registerCalls == 1 && controller.isActive }
        await controller.didRegister(deviceToken: Data([0x0A, 0xBC]))

        XCTAssertTrue(granted)
        XCTAssertEqual(center.requestCalls, 1, "Only the screen's own prompt")
        XCTAssertEqual(relay.registerCalls, 1)
        XCTAssertEqual(registrar.registerCalls, 1)
        XCTAssertEqual(relay.alertTokensSent, ["0abc"])
    }

    /// The push onboarding's permission step (`LivePushNotificationPermission`)
    /// registers right away too, once.
    func testThePushOnboardingGrantRegistersTheDeviceOnce() async {
        let controller = makeController()
        controller.start()
        await controller.refresh()
        let analytics = MockAnalyticsTracker()
        let service = NotificationPermissionService(center: center, analytics: analytics, userProperties: analytics,
                                                    notificationCenter: notificationCenter)
        let permission = LivePushNotificationPermission(service: service, alerts: controller)

        let allowed = await permission.requestAuthorization()
        await controller.didRegister(deviceToken: Data([0x0A, 0xBC]))
        await waitUntil { self.relay.alertTokensSent == ["0abc"] }

        XCTAssertTrue(allowed)
        XCTAssertTrue(controller.isActive)
        XCTAssertEqual(relay.registerCalls, 1)
        XCTAssertEqual(relay.alertTokensSent, ["0abc"])
    }

    func testADeniedPromptRegistersNothing() async {
        center.grants = false
        let controller = makeController()
        controller.start()
        await controller.refresh()
        let analytics = MockAnalyticsTracker()
        let permission = NotificationPermissionService(center: center, analytics: analytics, userProperties: analytics,
                                                       notificationCenter: notificationCenter)

        _ = await permission.requestAuthorization(options: [.alert])
        await controller.refresh()

        XCTAssertEqual(relay.registerCalls, 0)
        XCTAssertFalse(controller.isActive)
    }

    // MARK: - Nothing else changes for a registered device without a subscription

    func testTheGateStillShowsTheSubscriptionFlowWithoutALapse() async {
        relay.identity = .fixture
        let gate = PushSubscriptionGate(entitlement: FakePushSubscriptionPurchasing(entitlement: nil), storage: storage,
                                        relay: relay, lapsePrompts: prompts, isGated: true)

        let hasSubscription = await gate.hasSubscription()
        let hasUnansweredLapse = await gate.hasUnansweredLapse()

        XCTAssertFalse(hasSubscription)
        XCTAssertFalse(hasUnansweredLapse, "Never subscribed: no lapse")
    }

    func testTheProviderSettingsShowThePlansWithoutALapsePrompt() async throws {
        relay.identity = .fixture
        let service = MockCIPushSubscriptionService()
        service.relay = relay
        let sut = PushSettingsViewModel(storage: storage, keychain: MockKeyStorable(), service: service, relay: relay,
                                        access: makeResolver(),
                                        providers: MockCodeHostProviderFactory(provider: MockCodeHostProvider(host: .github)),
                                        analytics: MockAnalyticsTracker(), areActivitiesEnabled: { true },
                                        notificationAuthorization: StubNotificationAuthorizationCenter(status: .authorized),
                                        showsOwnerId: false, accountScope: nil)

        await sut.load()

        XCTAssertEqual(sut.uiState.status, .subscriptionRequired(ownerId: "owner-1"))
        XCTAssertNil(sut.uiState.lapsePrompt)
        XCTAssertTrue(prompts.shown.isEmpty)
    }

    func testTheHubShowsNoLapsePrompt() async {
        relay.identity = .fixture
        let sut = PushSettingsHubViewModel(storage: storage, service: MockCIPushSubscriptionService(),
                                           appStorePush: MockAppStorePushService(),
                                           revenueHooks: InMemoryAppStoreRevenueHookStore(), relay: relay,
                                           analytics: MockAnalyticsTracker(),
                                           notificationAuthorization: StubNotificationAuthorizationCenter(status: .authorized),
                                           permission: FakePushNotificationPermission(),
                                           access: makeResolver(), analyticsScreen: .pushSettings)

        await sut.load()

        XCTAssertNil(sut.uiState.lapsePrompt)
        XCTAssertTrue(prompts.shown.isEmpty)
    }
}
