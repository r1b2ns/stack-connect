import Combine
import XCTest
@testable import StackConnect

/// `LiveActivityTokenObserver`: forwards the ActivityKit push tokens to the
/// relay only while the flag is ON, a repository is turned on and the
/// device is registered; sends each token once; ends every CI activity and
/// clears the push-to-start token when the flag turns OFF.
@MainActor
final class LiveActivityTokenObserverTests: XCTestCase {

    private var source: MockLiveActivityTokenSource!
    private var relay: MockPushRelayClient!
    private var store: InMemoryCIPushSubscriptionStore!

    override func setUp() {
        super.setUp()
        source = MockLiveActivityTokenSource()
        relay = MockPushRelayClient(identity: .fixture)
        store = InMemoryCIPushSubscriptionStore([.fixture()])
    }

    private func makeObserver(flag: Bool = true) -> LiveActivityTokenObserver {
        LiveActivityTokenObserver(source: source, relay: relay, subscriptions: store,
                                  featureFlags: .testing([.ciLiveActivity: flag]))
    }

    private func waitUntil(timeout: TimeInterval = 2, _ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(condition(), "Timed out", file: file, line: line)
    }

    // MARK: - When it forwards

    func testForwardsWhileFlagOnWithASubscriptionAndARegisteredDevice() async {
        let observer = makeObserver()

        await observer.refresh()

        XCTAssertTrue(observer.isForwarding)
    }

    func testDoesNotForwardWithoutASubscription() async {
        store.items = []
        let observer = makeObserver()

        await observer.refresh()

        XCTAssertFalse(observer.isForwarding)
    }

    func testDoesNotForwardBeforeTheDeviceRegistered() async {
        relay.identity = nil
        let observer = makeObserver()

        await observer.refresh()

        XCTAssertFalse(observer.isForwarding)
    }

    func testStopsWhenTheLastRepositoryIsTurnedOff() async {
        let observer = makeObserver()
        await observer.refresh()

        store.items = []
        await observer.refresh()

        XCTAssertFalse(observer.isForwarding)
    }

    // MARK: - Push-to-start token

    func testPushToStartTokenIsSentAsHexOnlyWhenItChanged() async {
        let observer = makeObserver()
        await observer.refresh()

        await observer.forwardPushToStartToken(Data([0xde, 0xad, 0xbe, 0xef]))
        await observer.forwardPushToStartToken(Data([0xde, 0xad, 0xbe, 0xef]))
        await observer.forwardPushToStartToken(Data([0x01, 0x02]))

        XCTAssertEqual(relay.pushToStartTokensSent, ["deadbeef", "0102"])
    }

    func testPushToStartTokenAlreadyOnTheRelayIsNotSentAgain() async {
        relay.lastPushToStartToken = "deadbeef"
        let observer = makeObserver()
        await observer.refresh()

        await observer.forwardPushToStartToken(Data([0xde, 0xad, 0xbe, 0xef]))

        XCTAssertTrue(relay.pushToStartTokensSent.isEmpty)
    }

    func testFailedPushToStartTokenIsSentAgainNextTime() async {
        relay.updateTokenError = .server(statusCode: 500)
        let observer = makeObserver()
        await observer.refresh()
        await observer.forwardPushToStartToken(Data([0xaa]))

        relay.updateTokenError = nil
        await observer.forwardPushToStartToken(Data([0xaa]))

        XCTAssertEqual(relay.pushToStartTokensSent, ["aa"])
    }

    // MARK: - Relay lost the token (regression)

    func testPushToStartTokenTheRelayLostIsSentAgain() async {
        relay.lastPushToStartToken = "deadbeef"
        relay.relayHeldTokens = []
        let observer = makeObserver()
        await observer.refresh()

        source.emitPushToStart(Data([0xde, 0xad, 0xbe, 0xef]))

        await waitUntil { relay.pushToStartTokensSent == ["deadbeef"] }
        XCTAssertEqual(relay.reconcileCalls, 1)
    }

    func testPushToStartTokenTheRelayHoldsIsNotSentAgain() async {
        relay.lastPushToStartToken = "deadbeef"
        relay.relayHeldTokens = [.pushToStart]
        let observer = makeObserver()
        await observer.refresh()

        await observer.forwardPushToStartToken(Data([0xde, 0xad, 0xbe, 0xef]))

        XCTAssertEqual(relay.reconcileCalls, 1)
        XCTAssertTrue(relay.pushToStartTokensSent.isEmpty)
    }

    func testFailedStatusReadKeepsTheCachedPushToStartToken() async {
        relay.lastPushToStartToken = "deadbeef"
        relay.relayHeldTokens = []
        relay.statusError = .network
        let observer = makeObserver()
        await observer.refresh()

        await observer.forwardPushToStartToken(Data([0xde, 0xad, 0xbe, 0xef]))
        await observer.forwardPushToStartToken(Data([0x01]))

        XCTAssertTrue(observer.isForwarding, "Forwarding goes on")
        XCTAssertEqual(relay.pushToStartTokensSent, ["01"])
    }

    func testStatusIsReadOnlyWhenForwardingStarts() async {
        let observer = makeObserver()
        await observer.refresh()
        await observer.refresh()

        XCTAssertEqual(relay.reconcileCalls, 1)
    }

    func testNothingIsSentWhileNotForwarding() async {
        store.items = []
        let observer = makeObserver()
        await observer.refresh()

        await observer.forwardPushToStartToken(Data([0xaa]))
        await observer.forwardActivityToken(LiveActivityToken(runKey: "k", token: Data([0xbb])))

        XCTAssertTrue(relay.pushToStartTokensSent.isEmpty)
        XCTAssertTrue(relay.activityTokensSent.isEmpty)
    }

    // MARK: - Activity tokens

    func testActivityTokenIsSentOncePerToken() async {
        let observer = makeObserver()
        await observer.refresh()
        let token = LiveActivityToken(runKey: "acc|github:octo/hello|42", token: Data([0x0a, 0xff]))

        await observer.forwardActivityToken(token)
        await observer.forwardActivityToken(token)
        await observer.forwardActivityToken(LiveActivityToken(runKey: "acc|github:octo/hello|42", token: Data([0x0b])))

        XCTAssertEqual(relay.activityTokensSent.map(\.runKey), ["acc|github:octo/hello|42", "acc|github:octo/hello|42"])
        XCTAssertEqual(relay.activityTokensSent.map(\.token), ["0aff", "0b"])
    }

    func testFailedActivityTokenIsSentAgain() async {
        relay.activityTokenError = .network
        let observer = makeObserver()
        await observer.refresh()
        let token = LiveActivityToken(runKey: "k", token: Data([0x01]))
        await observer.forwardActivityToken(token)

        relay.activityTokenError = nil
        await observer.forwardActivityToken(token)

        XCTAssertEqual(relay.activityTokensSent.map(\.token), ["01"])
    }

    func testStreamsFromActivityKitReachTheRelay() async {
        let observer = makeObserver()
        await observer.refresh()

        source.emitPushToStart(Data([0x12, 0x34]))
        source.emitActivity(LiveActivityToken(runKey: "k", token: Data([0x56])))

        await waitUntil { relay.pushToStartTokensSent == ["1234"] && relay.activityTokensSent.map(\.token) == ["56"] }
    }

    func testWithoutPushToStartOnlyActivityTokensAreForwarded() async {
        source.supportsPushToStart = false
        let observer = makeObserver()
        await observer.refresh()

        source.emitActivity(LiveActivityToken(runKey: "k", token: Data([0x56])))

        await waitUntil { relay.activityTokensSent.count == 1 }
        XCTAssertTrue(relay.pushToStartTokensSent.isEmpty)
    }

    // MARK: - Flag OFF

    func testFlagOffEndsEveryActivityAndClearsThePushToStartToken() async {
        source.activityCount = 2
        relay.lastPushToStartToken = "deadbeef"
        let observer = makeObserver(flag: false)

        await observer.refresh()

        XCTAssertEqual(source.endAllCalls, 1)
        XCTAssertEqual(relay.clearCalls, 1)
        XCTAssertNil(relay.lastPushToStartToken)
        XCTAssertFalse(observer.isForwarding)
    }

    func testFlagOffWithoutATokenOnTheRelayDoesNotCallIt() async {
        let observer = makeObserver(flag: false)

        await observer.refresh()

        XCTAssertEqual(relay.clearCalls, 0)
    }

    func testFlagTurnedOffLiveStopsForwarding() async {
        let flags = FeatureFlags.testing([.ciLiveActivity: true])
        let changes = PassthroughSubject<Void, Never>()
        let observer = LiveActivityTokenObserver(source: source, relay: relay, subscriptions: store, featureFlags: flags)
        observer.start(flagChanges: changes.eraseToAnyPublisher())
        await waitUntil { observer.isForwarding }

        flags.setEnabled(false, for: .ciLiveActivity)
        changes.send()

        await waitUntil { !observer.isForwarding && source.endAllCalls == 1 }
    }

    func testDisabledHostDoesNothing() async {
        let observer = LiveActivityTokenObserver(source: source, relay: relay, subscriptions: store,
                                                 featureFlags: .testing([.ciLiveActivity: false]), isHostEnabled: false)

        await observer.refresh()

        XCTAssertEqual(source.endAllCalls, 0)
        XCTAssertFalse(observer.isForwarding)
    }
}
