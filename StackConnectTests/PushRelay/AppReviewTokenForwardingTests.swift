import XCTest
@testable import StackConnect

/// The app review Live Activity's tokens (`LiveActivityTokenObserver` with
/// `AppReviewTokenChannel`, Phase 4): its own push-to-start token
/// (`reviewPushToStartToken`), sent only while the flag is ON, an App Store
/// Connect app is on and the device is registered; activity tokens as
/// `{kind: "review", activityKey, token}`; flag OFF ends the review
/// activities and clears the review token, not the CI one.
@MainActor
final class AppReviewTokenForwardingTests: XCTestCase {

    private var source: MockLiveActivityTokenSource!
    private var relay: MockPushRelayClient!
    private var hooks: InMemoryAppStoreHookStore!

    override func setUp() {
        super.setUp()
        source = MockLiveActivityTokenSource()
        relay = MockPushRelayClient(identity: .fixture)
        hooks = InMemoryAppStoreHookStore([.fixture()])
    }

    private func makeObserver(flag: Bool = true) -> LiveActivityTokenObserver {
        LiveActivityTokenObserver(source: source, relay: relay, channel: AppReviewTokenChannel(hooks: hooks),
                                  featureFlags: .testing([.ciLiveActivity: flag]))
    }

    func testForwardsWhileAnAppIsOn() async {
        let observer = makeObserver()

        await observer.refresh()

        XCTAssertTrue(observer.isForwarding)
    }

    func testNotWithoutAnEnabledApp() async {
        hooks.items = [.fixture(isEnabled: false)]
        let observer = makeObserver()

        await observer.refresh()

        XCTAssertFalse(observer.isForwarding)
    }

    func testNotBeforeTheDeviceRegistered() async {
        relay.identity = nil
        let observer = makeObserver()

        await observer.refresh()

        XCTAssertFalse(observer.isForwarding)
    }

    func testPushToStartGoesToTheReviewTokenOnlyWhenItChanged() async {
        let observer = makeObserver()
        await observer.refresh()

        await observer.forwardPushToStartToken(Data([0xca, 0xfe]))
        await observer.forwardPushToStartToken(Data([0xca, 0xfe]))

        XCTAssertEqual(relay.reviewPushToStartTokensSent, ["cafe"])
        XCTAssertTrue(relay.pushToStartTokensSent.isEmpty, "The CI token is untouched")
    }

    // MARK: - Relay lost the token (regression)

    func testReviewTokenTheRelayLostIsSentAgain() async {
        relay.lastReviewPushToStartToken = "cafe"
        relay.lastPushToStartToken = "beef"
        relay.relayHeldTokens = [.pushToStart]
        let observer = makeObserver()
        await observer.refresh()

        await observer.forwardPushToStartToken(Data([0xca, 0xfe]))

        XCTAssertEqual(relay.reviewPushToStartTokensSent, ["cafe"])
        XCTAssertEqual(relay.lastPushToStartToken, "beef", "The CI token the relay holds stays cached")
    }

    func testReviewTokenTheRelayHoldsIsNotSentAgain() async {
        relay.lastReviewPushToStartToken = "cafe"
        relay.relayHeldTokens = [.reviewPushToStart]
        let observer = makeObserver()
        await observer.refresh()

        await observer.forwardPushToStartToken(Data([0xca, 0xfe]))

        XCTAssertTrue(relay.reviewPushToStartTokensSent.isEmpty)
    }

    func testFailedStatusReadKeepsTheCachedReviewToken() async {
        relay.lastReviewPushToStartToken = "cafe"
        relay.relayHeldTokens = []
        relay.statusError = .server(statusCode: 500)
        let observer = makeObserver()
        await observer.refresh()

        await observer.forwardPushToStartToken(Data([0xca, 0xfe]))

        XCTAssertTrue(observer.isForwarding)
        XCTAssertTrue(relay.reviewPushToStartTokensSent.isEmpty)
    }

    func testActivityTokensUseTheReviewKindOncePerToken() async {
        let observer = makeObserver()
        await observer.refresh()
        let token = LiveActivityToken(runKey: "asc-1|ver-1", token: Data([0x01, 0x02]))

        await observer.forwardActivityToken(token)
        await observer.forwardActivityToken(token)

        XCTAssertEqual(relay.reviewActivityTokensSent.map(\.activityKey), ["asc-1|ver-1"])
        XCTAssertEqual(relay.reviewActivityTokensSent.map(\.token), ["0102"])
        XCTAssertTrue(relay.activityTokensSent.isEmpty)
    }

    func testFlagOffEndsTheReviewActivitiesAndClearsOnlyTheReviewToken() async {
        source.activityCount = 1
        relay.lastReviewPushToStartToken = "cafe"
        relay.lastPushToStartToken = "beef"
        let observer = makeObserver(flag: false)

        await observer.refresh()

        XCTAssertEqual(source.endAllCalls, 1)
        XCTAssertEqual(relay.reviewClearCalls, 1)
        XCTAssertNil(relay.lastReviewPushToStartToken)
        XCTAssertEqual(relay.clearCalls, 0)
        XCTAssertEqual(relay.lastPushToStartToken, "beef")
    }

    func testTheLastAppTurnedOffStopsForwarding() async {
        let observer = makeObserver()
        await observer.refresh()

        hooks.items = []
        await observer.refresh()

        XCTAssertFalse(observer.isForwarding)
    }
}
