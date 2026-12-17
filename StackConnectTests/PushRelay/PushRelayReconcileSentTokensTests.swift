import XCTest
@testable import StackConnect

/// `PushRelayClient.reconcileSentTokens()`: regression for the relay losing
/// a token (two concurrent `PUT /v1/devices/me` overwrote each other) while
/// the app kept it cached as sent, so it was never sent again. One
/// `GET /v1/devices/me` per launch forgets the cached tokens the relay no
/// longer holds; a failed read keeps the cache and is tried again.
@MainActor
final class PushRelayReconcileSentTokensTests: XCTestCase {

    private let base = URL(string: "https://relay.test")!

    private func makeClient(_ transport: StubCodeHostTransport) -> (PushRelayClient, InMemoryPushRelayIdentityStore) {
        let store = InMemoryPushRelayIdentityStore(identity: .fixture, lastPushToStartToken: "ci-token")
        store.lastAlertToken = "alert-token"
        store.lastReviewPushToStartToken = "review-token"
        return (PushRelayClient(baseURL: base, transport: transport, identityStore: store, environment: .sandbox), store)
    }

    private func status(pushToStart: Bool, alert: Bool, review: Bool) -> String {
        #"{"ownerId":"o","deviceId":"d","environment":"sandbox","canPush":true,"hasPushToStartToken":\#(pushToStart),"hasAlertToken":\#(alert),"hasReviewPushToStartToken":\#(review)}"#
    }

    func testForgetsOnlyTheTokensTheRelayLost() async {
        let transport = StubCodeHostTransport()
        transport.on("/v1/devices/me", method: "GET", body: status(pushToStart: true, alert: false, review: false))
        let (client, store) = makeClient(transport)

        await client.reconcileSentTokens()

        XCTAssertEqual(store.lastPushToStartToken, "ci-token", "The relay holds it: kept")
        XCTAssertNil(store.lastAlertToken)
        XCTAssertNil(store.lastReviewPushToStartToken)
    }

    func testKeepsEveryTokenTheRelayHolds() async {
        let transport = StubCodeHostTransport()
        transport.on("/v1/devices/me", method: "GET", body: status(pushToStart: true, alert: true, review: true))
        let (client, store) = makeClient(transport)

        await client.reconcileSentTokens()

        XCTAssertEqual(store.lastPushToStartToken, "ci-token")
        XCTAssertEqual(store.lastAlertToken, "alert-token")
        XCTAssertEqual(store.lastReviewPushToStartToken, "review-token")
    }

    func testReadsTheStatusOncePerLaunch() async {
        let transport = StubCodeHostTransport()
        transport.on("/v1/devices/me", method: "GET", body: status(pushToStart: true, alert: true, review: true))
        let (client, _) = makeClient(transport)

        async let first: Void = client.reconcileSentTokens()
        async let second: Void = client.reconcileSentTokens()
        _ = await (first, second)
        await client.reconcileSentTokens()

        XCTAssertEqual(transport.requests(to: "/v1/devices/me").count, 1)
    }

    func testAFailedReadKeepsTheCacheAndIsTriedAgain() async {
        let transport = StubCodeHostTransport()
        let (client, store) = makeClient(transport)

        await client.reconcileSentTokens()

        XCTAssertEqual(store.lastPushToStartToken, "ci-token")
        XCTAssertEqual(store.lastAlertToken, "alert-token")
        XCTAssertEqual(store.lastReviewPushToStartToken, "review-token")

        transport.on("/v1/devices/me", method: "GET", body: status(pushToStart: true, alert: true, review: false))
        await client.reconcileSentTokens()

        XCTAssertEqual(transport.requests(to: "/v1/devices/me").count, 2)
        XCTAssertNil(store.lastReviewPushToStartToken)
    }

    func testMissingReportsOnlyCachedTokensTheRelayLacks() {
        let status = PushRelayDeviceStatus(ownerId: "o", deviceId: "d", environment: .sandbox, canPush: true,
                                           hasPushToStartToken: false, hasAlertToken: false, hasReviewPushToStartToken: true)

        XCTAssertEqual(status.missing([.pushToStart, .reviewPushToStart]), [.pushToStart])
        XCTAssertEqual(status.missing([]), [])
    }
}
