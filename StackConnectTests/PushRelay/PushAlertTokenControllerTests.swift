import XCTest
import UserNotifications
@testable import StackConnect

/// `PushAlertTokenController`: never prompts for notification permission
/// (asked only in the push onboarding); the APNs alert
/// token forwarded to the relay only while a repository is on and the
/// device is registered (no feature flag); sent only when it changed;
/// cleared (`alertToken: null`) when the last repository goes;
/// the webhook events synced once per launch.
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

    private func makeController() -> PushAlertTokenController {
        PushAlertTokenController(relay: relay, subscriptions: store, appStoreHooks: appStoreHooks, revenueHooks: revenueHooks, authorizationCenter: center,
                                 remoteRegistrar: registrar,
                                 syncWebhookEvents: { [weak self] in self?.syncCalls += 1 })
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

    func testNothingBeforeTheDeviceRegistered() async {
        relay.identity = nil
        let sut = makeController()

        await sut.refresh()
        await sut.didRegister(deviceToken: token)

        XCTAssertFalse(sut.isActive)
        XCTAssertEqual(registrar.registerCalls, 0)
        XCTAssertTrue(relay.alertTokensSent.isEmpty)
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

    func testATokenKnownBeforeTheFirstRepositoryIsSentWhenItIsTurnedOn() async {
        store.items = []
        let sut = makeController()
        await sut.refresh()
        await sut.didRegister(deviceToken: token)
        XCTAssertTrue(relay.alertTokensSent.isEmpty, "No repository on yet")

        store.items = [.fixture()]
        await sut.refresh()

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


    func testLastRepositoryTurnedOffClearsTheToken() async {
        relay.lastAlertToken = "ab01ff"
        store.items = []
        let sut = makeController()

        await sut.refresh()

        XCTAssertEqual(relay.alertTokensSent, [nil])
    }

    func testNothingToClearWhenTheRelayHasNoToken() async {
        store.items = []
        let sut = makeController()

        await sut.refresh()

        XCTAssertTrue(relay.alertTokensSent.isEmpty)
    }

    /// Regression: the alert pushes are no longer behind a feature flag. A
    /// repository on and a registered device is enough.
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

    func testADisabledAppStoreConnectHookDoesNotCount() async {
        store.items = []
        appStoreHooks.items = [.fixture(isEnabled: false)]
        relay.lastAlertToken = "ab01ff"
        let controller = makeController()

        await controller.refresh()

        XCTAssertFalse(controller.isActive)
        XCTAssertEqual(relay.alertTokensSent, [nil], "Nothing on: the relay forgets the token")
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
