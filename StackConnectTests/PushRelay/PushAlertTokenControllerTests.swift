import XCTest
import UIKit
import UserNotifications
@testable import StackConnect

/// `PushAlertTokenController`: never prompts for notification permission;
/// as soon as notifications are allowed the device registers with the relay
/// (if it isn't yet) and the APNs alert token is forwarded, whatever is
/// turned on and with or without a subscription (the billing alerts reach
/// every device); sent only when it changed; cleared (`alertToken: null`)
/// when notifications are no longer allowed; concurrent refreshes register
/// once; the webhook events synced once per launch while something is on.
/// Fictional values only.
@MainActor
final class PushAlertTokenControllerTests: XCTestCase {

    private var relay: MockPushRelayClient!
    private var store: InMemoryCIPushSubscriptionStore!
    private var appStoreHooks: InMemoryAppStoreHookStore!
    private var revenueHooks: InMemoryAppStoreRevenueHookStore!
    private var center: StubNotificationAuthorizationCenter!
    private var registrar: MockRemoteNotificationRegistrar!
    private var syncCalls = 0

    override func setUp() {
        super.setUp()
        relay = MockPushRelayClient(identity: .fixture)
        store = InMemoryCIPushSubscriptionStore([.fixture()])
        appStoreHooks = InMemoryAppStoreHookStore()
        revenueHooks = InMemoryAppStoreRevenueHookStore()
        center = StubNotificationAuthorizationCenter(status: .authorized)
        registrar = MockRemoteNotificationRegistrar()
        syncCalls = 0
    }

    private func makeController(notificationCenter: NotificationCenter = NotificationCenter()) -> PushAlertTokenController {
        PushAlertTokenController(relay: relay, subscriptions: store, appStoreHooks: appStoreHooks, revenueHooks: revenueHooks,
                                 playRevenueHooks: InMemoryGooglePlayRevenueHookStore(), authorizationCenter: center,
                                 remoteRegistrar: registrar,
                                 syncWebhookEvents: { [weak self] in self?.syncCalls += 1 },
                                 notificationCenter: notificationCenter)
    }

    private let token = Data([0xAB, 0x01, 0xFF])

    // MARK: - Registration

    func testRegistersForRemoteNotificationsWhenAllowed() async {
        let sut = makeController()

        await sut.refresh()

        XCTAssertTrue(sut.isActive)
        XCTAssertEqual(registrar.registerCalls, 1)
        XCTAssertEqual(center.requestCalls, 0, "Already answered: no prompt")
    }

    /// Regression: turning a repository on (or launching with one on) while
    /// the permission was never answered showed the system prompt. It is
    /// asked only in the push onboarding's permission step now.
    func testNeverPromptsWhenThePermissionWasNeverAnswered() async {
        center.status = .notDetermined
        let sut = makeController()

        await sut.refresh()

        XCTAssertEqual(center.requestCalls, 0, "No prompt outside the push onboarding")
        XCTAssertEqual(center.status, .notDetermined)
        XCTAssertEqual(registrar.registerCalls, 0)
        XCTAssertTrue(relay.alertTokensSent.isEmpty)
    }

    /// Once the push onboarding granted the permission, the next refresh
    /// (the grant's own, or a setup task's) registers as before.
    func testRegistersOnTheRefreshAfterThePermissionIsGranted() async {
        center.status = .notDetermined
        let sut = makeController()
        await sut.refresh()

        center.status = .authorized
        await sut.refresh()
        await sut.didRegister(deviceToken: token)

        XCTAssertEqual(center.requestCalls, 0)
        XCTAssertEqual(registrar.registerCalls, 1)
        XCTAssertEqual(relay.alertTokensSent, ["ab01ff"])
    }

    func testDeniedNotificationsDoNotRegister() async {
        center.status = .denied
        let sut = makeController()

        await sut.refresh()

        XCTAssertEqual(registrar.registerCalls, 0)
        XCTAssertTrue(relay.alertTokensSent.isEmpty)
    }

    // MARK: - Device registration (every user who allows notifications)

    /// Regression (device test): a subscriber with nothing turned on (or
    /// whose webhooks were removed after a lapse) never sent the alert token,
    /// so the billing alerts never arrived. Allowed is enough now.
    func testAuthorizedWithNothingOnRegistersTheDeviceAndSendsTheToken() async {
        relay.identity = nil
        store.items = []
        let sut = makeController()

        await sut.refresh()
        await sut.didRegister(deviceToken: token)

        XCTAssertEqual(relay.registerCalls, 1)
        XCTAssertTrue(sut.isActive)
        XCTAssertEqual(registrar.registerCalls, 1)
        XCTAssertEqual(relay.alertTokensSent, ["ab01ff"])
        XCTAssertEqual(center.requestCalls, 0)
    }

    func testAnAlreadyRegisteredDeviceIsNotRegisteredAgain() async {
        let sut = makeController()

        await sut.refresh()
        await sut.refresh()

        XCTAssertEqual(relay.registerCalls, 0)
    }

    func testProvisionalAuthorizationRegistersTheDevice() async {
        relay.identity = nil
        center.status = .provisional
        let sut = makeController()

        await sut.refresh()

        XCTAssertEqual(relay.registerCalls, 1)
        XCTAssertTrue(sut.isActive)
    }

    func testNeverAnsweredDoesNotRegisterTheDevice() async {
        relay.identity = nil
        center.status = .notDetermined
        let sut = makeController()

        await sut.refresh()
        await sut.didRegister(deviceToken: token)

        XCTAssertEqual(relay.registerCalls, 0)
        XCTAssertEqual(center.requestCalls, 0)
        XCTAssertEqual(registrar.registerCalls, 0)
        XCTAssertTrue(relay.alertTokensSent.isEmpty)
    }

    func testDeniedDoesNotRegisterTheDevice() async {
        relay.identity = nil
        center.status = .denied
        let sut = makeController()

        await sut.refresh()

        XCTAssertEqual(relay.registerCalls, 0)
        XCTAssertFalse(sut.isActive)
    }

    func testNothingWithoutARelayAddress() async {
        relay.identity = nil
        relay.isConfigured = false
        let sut = makeController()

        await sut.refresh()
        await sut.didRegister(deviceToken: token)

        XCTAssertEqual(relay.registerCalls, 0)
        XCTAssertEqual(registrar.registerCalls, 0)
        XCTAssertFalse(sut.isActive)
        XCTAssertTrue(relay.alertTokensSent.isEmpty)
    }

    func testAFailedRegistrationIsRetriedOnTheNextRefresh() async {
        relay.identity = nil
        relay.registerError = .network
        let sut = makeController()

        await sut.refresh()
        await sut.didRegister(deviceToken: token)
        XCTAssertFalse(sut.isActive)
        XCTAssertEqual(registrar.registerCalls, 0)
        XCTAssertTrue(relay.alertTokensSent.isEmpty)

        relay.registerError = nil
        await sut.refresh()

        XCTAssertEqual(relay.registerCalls, 2)
        XCTAssertTrue(sut.isActive)
        XCTAssertEqual(relay.alertTokensSent, ["ab01ff"], "The token APNs gave before is sent now")
    }

    /// The onboarding's grant, the app becoming active and a toggle refresh
    /// at once: one `POST /v1/devices`.
    func testConcurrentRefreshesRegisterOnce() async {
        relay.identity = nil
        relay.beforeRegister = {
            for _ in 0..<20 { await Task.yield() }
        }
        let sut = makeController()

        async let first: Void = sut.refresh()
        async let second: Void = sut.refresh()
        async let third: Void = sut.refresh()
        _ = await (first, second, third)

        XCTAssertEqual(relay.registerCalls, 1)
        XCTAssertTrue(sut.isActive)
    }

    // MARK: - Any permission grant, the app becoming active

    func testAGrantPostedFromAnyScreenRegistersTheDevice() async {
        relay.identity = nil
        center.status = .notDetermined
        let notificationCenter = NotificationCenter()
        let sut = makeController(notificationCenter: notificationCenter)
        sut.start()
        await sut.refresh()

        center.status = .authorized
        notificationCenter.post(name: .notificationPermissionGranted, object: nil)
        await waitUntil { self.relay.registerCalls == 1 && sut.isActive }

        XCTAssertEqual(relay.registerCalls, 1)
        XCTAssertEqual(registrar.registerCalls, 1)
    }

    func testBecomingActiveWithNotificationsTurnedOnInSettingsRegistersTheDevice() async {
        relay.identity = nil
        center.status = .denied
        let notificationCenter = NotificationCenter()
        let sut = makeController(notificationCenter: notificationCenter)
        sut.start()
        await sut.refresh()
        XCTAssertEqual(relay.registerCalls, 0)

        center.status = .authorized
        notificationCenter.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        await waitUntil { self.relay.registerCalls == 1 && sut.isActive }

        XCTAssertEqual(relay.registerCalls, 1)
    }

    func testBecomingActiveWithNotificationsTurnedOffClearsTheToken() async {
        relay.lastAlertToken = "ab01ff"
        let notificationCenter = NotificationCenter()
        let sut = makeController(notificationCenter: notificationCenter)
        sut.start()
        await sut.refresh()
        XCTAssertTrue(sut.isActive)

        center.status = .denied
        notificationCenter.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        await waitUntil { self.relay.alertTokensSent == [nil] }

        XCTAssertEqual(relay.alertTokensSent, [nil])
        XCTAssertFalse(sut.isActive)
    }

    /// Polls the main actor (the observers' tasks) until `condition` holds,
    /// at most about a second.
    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    // MARK: - Forwarding

    func testForwardsTheHexDeviceToken() async {
        let sut = makeController()
        await sut.refresh()

        await sut.didRegister(deviceToken: token)

        XCTAssertEqual(relay.alertTokensSent, ["ab01ff"])
    }

    func testDoesNotResendAnUnchangedToken() async {
        relay.lastAlertToken = "ab01ff"
        let sut = makeController()
        await sut.refresh()

        await sut.didRegister(deviceToken: token)
        await sut.didRegister(deviceToken: token)

        XCTAssertTrue(relay.alertTokensSent.isEmpty)
    }

    func testSendsANewToken() async {
        relay.lastAlertToken = "0000"
        let sut = makeController()
        await sut.refresh()

        await sut.didRegister(deviceToken: token)

        XCTAssertEqual(relay.alertTokensSent, ["ab01ff"])
    }

    // MARK: - Relay lost the token (regression)

    func testAnAlertTokenTheRelayLostIsSentAgain() async {
        relay.lastAlertToken = "ab01ff"
        relay.relayHeldTokens = []
        let sut = makeController()
        await sut.refresh()

        await sut.didRegister(deviceToken: token)

        XCTAssertEqual(relay.alertTokensSent, ["ab01ff"])
    }

    func testAnAlertTokenKnownThisLaunchIsResentOnceTheRelayIsFoundToHaveLostIt() async {
        relay.lastAlertToken = "ab01ff"
        let sut = makeController()
        await sut.didRegister(deviceToken: token)
        relay.relayHeldTokens = []

        await sut.refresh()

        XCTAssertEqual(relay.alertTokensSent, ["ab01ff"])
    }

    func testAnAlertTokenTheRelayHoldsIsNotSentAgain() async {
        relay.lastAlertToken = "ab01ff"
        relay.relayHeldTokens = [.alert]
        let sut = makeController()
        await sut.refresh()

        await sut.didRegister(deviceToken: token)

        XCTAssertEqual(relay.reconcileCalls, 1)
        XCTAssertTrue(relay.alertTokensSent.isEmpty)
    }

    func testAFailedStatusReadKeepsTheCachedAlertToken() async {
        relay.lastAlertToken = "ab01ff"
        relay.relayHeldTokens = []
        relay.statusError = .network
        let sut = makeController()
        await sut.refresh()

        await sut.didRegister(deviceToken: token)

        XCTAssertTrue(sut.isActive)
        XCTAssertEqual(registrar.registerCalls, 1)
        XCTAssertTrue(relay.alertTokensSent.isEmpty)
    }

    func testDoesNotResendTheSameTokenOnLaterRefreshes() async {
        let sut = makeController()
        await sut.refresh()
        await sut.didRegister(deviceToken: token)

        await sut.refresh()
        await sut.refresh()

        XCTAssertEqual(relay.alertTokensSent, ["ab01ff"])
    }

    /// APNs' callback and a refresh forwarding the same token at once: one
    /// `PUT`.
    func testTheSameTokenForwardedTwiceAtOnceIsSentOnce() async {
        let sut = makeController()
        await sut.didRegister(deviceToken: token)
        relay.lastAlertToken = nil

        async let refresh: Void = sut.refresh()
        async let callback: Void = sut.didRegister(deviceToken: token)
        _ = await (refresh, callback)

        XCTAssertEqual(relay.alertTokensSent, ["ab01ff"])
    }

    func testAFailedSendIsRetriedWithTheNextToken() async {
        relay.alertTokenError = .server(statusCode: 503)
        let sut = makeController()
        await sut.refresh()
        await sut.didRegister(deviceToken: token)
        XCTAssertNil(relay.lastAlertToken)

        relay.alertTokenError = nil
        await sut.didRegister(deviceToken: token)

        XCTAssertEqual(relay.alertTokensSent, ["ab01ff"])
    }

    // MARK: - Clearing

    /// Nothing turned on no longer clears the token: the billing alerts
    /// (and later pushes) still reach the device.
    func testNothingTurnedOnKeepsTheToken() async {
        relay.lastAlertToken = "ab01ff"
        store.items = []
        let sut = makeController()

        await sut.refresh()
        await sut.didRegister(deviceToken: token)

        XCTAssertTrue(sut.isActive)
        XCTAssertTrue(relay.alertTokensSent.isEmpty)
    }

    func testNotificationsTurnedOffClearTheSentToken() async {
        relay.lastAlertToken = "ab01ff"
        center.status = .denied
        let sut = makeController()

        await sut.refresh()

        XCTAssertEqual(relay.alertTokensSent, [nil])
        XCTAssertFalse(sut.isActive)
    }

    func testNothingToClearWhenTheRelayHasNoToken() async {
        center.status = .denied
        let sut = makeController()

        await sut.refresh()

        XCTAssertTrue(relay.alertTokensSent.isEmpty)
    }

    /// Regression: the alert pushes are no longer behind a feature flag.
    func testARepositoryOnActivatesTheAlertTokenWithNoFlag() async {
        let sut = makeController()

        await sut.refresh()
        await sut.didRegister(deviceToken: token)

        XCTAssertTrue(sut.isActive)
        XCTAssertEqual(registrar.registerCalls, 1)
        XCTAssertEqual(relay.alertTokensSent, ["ab01ff"])
    }

    // MARK: - Webhook events

    func testWebhookEventsAreSyncedOncePerLaunchWhileOn() async {
        let sut = makeController()

        await sut.refresh()
        await sut.refresh()

        XCTAssertEqual(syncCalls, 1)
    }

    func testWebhookEventsAreNotSyncedWithNothingTurnedOn() async {
        store.items = []
        let sut = makeController()

        await sut.refresh()

        XCTAssertEqual(syncCalls, 0)
    }

    // MARK: - App Store Connect (Phase 4)

    /// An App Store Connect app turned on also wants alert pushes, with no
    /// repository on.
    func testAnEnabledAppStoreConnectAppKeepsTheTokenWithoutRepositories() async {
        store.items = []
        appStoreHooks.items = [.fixture()]
        let controller = makeController()

        await controller.refresh()
        await controller.didRegister(deviceToken: token)

        XCTAssertTrue(controller.isActive)
        XCTAssertEqual(relay.alertTokensSent, ["ab01ff"])
    }

    func testADisabledAppStoreConnectHookDoesNotSyncWebhookEvents() async {
        store.items = []
        appStoreHooks.items = [.fixture(isEnabled: false)]
        let controller = makeController()

        await controller.refresh()

        XCTAssertEqual(syncCalls, 0)
        XCTAssertTrue(controller.isActive, "Notifications allowed: the token stays wanted")
    }

    /// An app with "Revenue alerts" on (no webhook, no repository) also
    /// wants alert pushes.
    func testAnAppWithRevenueAlertsKeepsTheTokenWithoutRepositoriesOrWebhooks() async {
        store.items = []
        revenueHooks.items = [.fixture(accountId: "acc-1")]
        let controller = makeController()

        await controller.refresh()
        await controller.didRegister(deviceToken: token)

        XCTAssertTrue(controller.isActive)
        XCTAssertEqual(relay.alertTokensSent, ["ab01ff"])
    }
}
