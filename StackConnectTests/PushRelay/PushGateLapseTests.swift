import XCTest
@testable import StackConnect

/// Regression (device test): after the StackConnect Push subscription
/// lapsed, tapping Push only showed the subscription flow, so the one-time
/// lapse prompt of the push settings (Remove Webhooks / Keep for 30 Days)
/// could never be answered. Without a subscription but with an unanswered
/// lapse, both push settings gates now open the destination instead.
@MainActor
final class PushGateLapseTests: XCTestCase {

    // MARK: - HomeCoordinator

    private func makeHome(subscribed: Bool, lapse: Bool) -> (HomeCoordinator, StubPushFeatureGate, LapseRouteRecorder) {
        let gate = StubPushFeatureGate(isSubscribed: subscribed, unansweredLapse: lapse)
        let sut = HomeCoordinator(pushGate: gate)
        let recorder = LapseRouteRecorder()
        sut.routeHandler = { recorder.routes.append($0) }
        return (sut, gate, recorder)
    }

    func testHomeNoSubscriptionWithUnansweredLapseOpensTheDestination() async {
        let (sut, gate, recorder) = makeHome(subscribed: false, lapse: true)

        await sut.openPushDestination(.pushSettings).value

        XCTAssertEqual(recorder.routes, [.pushSettings])
        XCTAssertNil(sut.pushSubscriptionFlow)
        XCTAssertNil(sut.pendingPushDestination)
        XCTAssertEqual(gate.lapseReads, 1)
    }

    func testHomeNoSubscriptionWithoutLapsePresentsTheFlow() async {
        let (sut, gate, recorder) = makeHome(subscribed: false, lapse: false)

        await sut.openPushDestination(.pushSettings).value

        XCTAssertTrue(recorder.routes.isEmpty)
        XCTAssertEqual(sut.pendingPushDestination, .pushSettings)
        XCTAssertEqual(sut.pushSubscriptionFlow?.startStep, .first)
        XCTAssertEqual(gate.lapseReads, 1)
    }

    func testHomeSubscribedOpensTheDestinationWithoutReadingTheLapse() async {
        let (sut, gate, recorder) = makeHome(subscribed: true, lapse: true)

        await sut.openPushDestination(.pushSettingsAppStoreConnect).value

        XCTAssertEqual(recorder.routes, [.pushSettingsAppStoreConnect])
        XCTAssertNil(sut.pushSubscriptionFlow)
        XCTAssertEqual(gate.lapseReads, 0)
    }

    // MARK: - PushDestinationGate

    func testDestinationGateNoSubscriptionWithUnansweredLapseRunsTheAction() async {
        let stub = StubPushFeatureGate(isSubscribed: false, unansweredLapse: true)
        let sut = PushDestinationGate(gate: stub)
        var opened = 0

        await sut.open { opened += 1 }.value

        XCTAssertEqual(opened, 1)
        XCTAssertNil(sut.flow)
        XCTAssertEqual(stub.lapseReads, 1)
    }

    func testDestinationGateNoSubscriptionWithoutLapsePresentsTheFlow() async {
        let stub = StubPushFeatureGate(isSubscribed: false, unansweredLapse: false)
        let sut = PushDestinationGate(gate: stub)
        var opened = 0

        await sut.open { opened += 1 }.value

        XCTAssertEqual(opened, 0)
        XCTAssertEqual(sut.flow?.context.origin, .pushSettings)
        XCTAssertEqual(sut.flow?.startStep, .first)
    }

    func testDestinationGateSubscribedRunsTheAction() async {
        let stub = StubPushFeatureGate(isSubscribed: true, unansweredLapse: false)
        let sut = PushDestinationGate(gate: stub)
        var opened = 0

        await sut.open { opened += 1 }.value

        XCTAssertEqual(opened, 1)
        XCTAssertNil(sut.flow)
        XCTAssertEqual(stub.lapseReads, 0)
    }

    // MARK: - PushSubscriptionGate.hasUnansweredLapse

    private let lapsedAt = Date(timeIntervalSince1970: 1_790_000_000)

    private func makeGate(entitlement: PushRelayEntitlement?, canPush: Bool = false,
                          statusError: PushRelayError? = nil,
                          registered: Bool = true) -> (PushSubscriptionGate, InMemoryPushLapsePromptStore, MockPushRelayClient) {
        let relay = MockPushRelayClient(identity: registered ? .fixture : nil)
        relay.status = PushRelayDeviceStatus(ownerId: "owner-1", deviceId: "device-1", environment: .sandbox,
                                             canPush: canPush, hasPushToStartToken: false, entitlement: entitlement)
        relay.statusError = statusError
        let prompts = InMemoryPushLapsePromptStore()
        let sut = PushSubscriptionGate(entitlement: FakePushSubscriptionPurchasing(entitlement: nil), storage: MockPersistentStorable(),
                                       relay: relay, lapsePrompts: prompts, isGated: true)
        return (sut, prompts, relay)
    }

    private var expired: PushRelayEntitlement {
        PushRelayEntitlement(status: "expired", productId: "com.example.app.push.monthly", lapsedAt: lapsedAt)
    }

    func testUnseenLapseIsUnanswered() async {
        let (sut, prompts, _) = makeGate(entitlement: expired)

        let result = await sut.hasUnansweredLapse()

        XCTAssertTrue(result)
        XCTAssertTrue(prompts.shown.isEmpty, "The gate never marks the prompt shown: the settings screen does")
    }

    func testLapseAlreadyShownIsNotUnanswered() async {
        let (sut, prompts, _) = makeGate(entitlement: expired)
        prompts.markShown(for: lapsedAt)

        let result = await sut.hasUnansweredLapse()

        XCTAssertFalse(result)
    }

    func testNoLapseOrStillEntitledIsNotUnanswered() async {
        let cases: [(String, PushRelayEntitlement?, Bool)] = [
            ("no entitlement", nil, false),
            ("expired without lapsedAt", PushRelayEntitlement(status: "expired"), false),
            ("active", PushRelayEntitlement(status: "active", lapsedAt: lapsedAt), false),
            ("grace", PushRelayEntitlement(status: "grace", lapsedAt: lapsedAt), false),
            ("can push", PushRelayEntitlement(status: "expired", lapsedAt: lapsedAt), true)
        ]
        for (name, entitlement, canPush) in cases {
            let (sut, _, _) = makeGate(entitlement: entitlement, canPush: canPush)

            let result = await sut.hasUnansweredLapse()

            XCTAssertFalse(result, name)
        }
    }

    func testRelayErrorIsNotUnanswered() async {
        let (sut, _, _) = makeGate(entitlement: expired, statusError: .notRegistered)

        let result = await sut.hasUnansweredLapse()

        XCTAssertFalse(result)
    }

    func testUnregisteredDeviceIsNotUnanswered() async {
        let (sut, _, _) = makeGate(entitlement: expired, registered: false)

        let result = await sut.hasUnansweredLapse()

        XCTAssertFalse(result)
    }

    func testWithoutARelayNoLapseIsReported() async {
        let sut = PushSubscriptionGate(entitlement: FakePushSubscriptionPurchasing(entitlement: nil), storage: MockPersistentStorable(),
                                       isGated: true)

        let result = await sut.hasUnansweredLapse()

        XCTAssertFalse(result)
    }
}

@MainActor
private final class LapseRouteRecorder {
    var routes: [HomeRoute] = []
}
