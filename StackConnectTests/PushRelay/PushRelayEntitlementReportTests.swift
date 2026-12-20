import XCTest
@testable import StackConnect

/// `PushRelayClient.reportEntitlements` (`POST /v1/entitlements`, plan
/// `push-billing.md` A2) and the registration notification, against a stub
/// transport. Fictional ids and JWS only.
@MainActor
final class PushRelayEntitlementReportTests: XCTestCase {

    private let base = URL(string: "https://relay.test")!
    private var center: NotificationCenter!

    override func setUp() async throws {
        try await super.setUp()
        center = NotificationCenter()
    }

    private func makeClient(_ transport: StubCodeHostTransport,
                            identity: PushRelayIdentity? = .fixture) -> (PushRelayClient, InMemoryPushRelayIdentityStore) {
        let store = InMemoryPushRelayIdentityStore(identity: identity)
        return (PushRelayClient(baseURL: base, transport: transport, identityStore: store, environment: .sandbox,
                                notificationCenter: center), store)
    }

    private func count(_ name: Notification.Name) -> () -> Int {
        var posted = 0
        let token = center.addObserver(forName: name, object: nil, queue: nil) { _ in posted += 1 }
        addTeardownBlock { [center] in center?.removeObserver(token) }
        return { posted }
    }

    func testReportPostsTheTransactionsWithTheDeviceSecret() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/entitlements", method: "POST",
                     body: #"{"ownerId":"owner-1","canPush":true,"entitlement":{"status":"active","productId":"p","expiresAt":1900000000,"autoRenew":true}}"#)
        let (client, store) = makeClient(transport)
        let moved = count(.pushRelayDeviceReRegistered)

        let report = try await client.reportEntitlements(["jws.one", "jws.two"])

        XCTAssertTrue(report.canPush)
        XCTAssertFalse(report.ownerChanged)
        XCTAssertEqual(report.entitlement?.status, "active")
        XCTAssertEqual(report.entitlement?.expiresAt, Date(timeIntervalSince1970: 1_900_000_000))
        XCTAssertEqual(store.identity, .fixture)
        XCTAssertEqual(moved(), 0)
        let request = try XCTUnwrap(transport.requests(to: "/v1/entitlements").first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer secret-abc")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(body["transactions"] as? [String], ["jws.one", "jws.two"])
    }

    func testAnEmptyListIsSentAndANullEntitlementDecodes() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/entitlements", method: "POST", body: #"{"ownerId":"owner-1","canPush":false,"entitlement":null}"#)
        let (client, _) = makeClient(transport)

        let report = try await client.reportEntitlements([])

        XCTAssertFalse(report.canPush)
        XCTAssertNil(report.entitlement)
        let request = try XCTUnwrap(transport.requests(to: "/v1/entitlements").first)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(body["transactions"] as? [String], [])
    }

    func testAtMostTenTransactionsAreSent() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/entitlements", method: "POST", body: #"{"ownerId":"owner-1","canPush":true}"#)
        let (client, _) = makeClient(transport)

        try await client.reportEntitlements((1...12).map { "jws.\($0)" })

        let request = try XCTUnwrap(transport.requests(to: "/v1/entitlements").first)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual((body["transactions"] as? [String])?.count, PushRelayEntitlementReport.maxTransactions)
    }

    /// The relay moved the device to the owner holding the subscription
    /// (reinstall, second device): same device and secret, new owner, hooks
    /// recreated.
    func testAnotherOwnerUpdatesTheIdentityAndRecreatesTheHooks() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/entitlements", method: "POST", body: #"{"ownerId":"owner-2","canPush":true}"#)
        let (client, store) = makeClient(transport)
        let moved = count(.pushRelayDeviceReRegistered)

        let report = try await client.reportEntitlements(["jws.one"])

        XCTAssertTrue(report.ownerChanged)
        XCTAssertEqual(store.identity, PushRelayIdentity(ownerId: "owner-2", deviceId: "device-1", deviceSecret: "secret-abc",
                                                         environment: .sandbox))
        XCTAssertEqual(client.ownerId, "owner-2")
        XCTAssertEqual(moved(), 1)
    }

    func testAppStoreUnavailableThrowsARetryableError() async {
        let transport = StubCodeHostTransport()
        transport.on("/v1/entitlements", method: "POST", status: 502, body: #"{"error":"app store unavailable"}"#)
        let (client, store) = makeClient(transport)

        do {
            try await client.reportEntitlements(["jws.one"])
            XCTFail("Expected a server error")
        } catch {
            XCTAssertEqual(error as? PushRelayError, .server(statusCode: 502))
            XCTAssertTrue(PushRelayError.server(statusCode: 502).isRetryable)
        }
        XCTAssertEqual(store.identity, .fixture)
    }

    func testABadTransactionIsRejected() async {
        let transport = StubCodeHostTransport()
        transport.on("/v1/entitlements", method: "POST", status: 422, body: #"{"error":"transaction: product"}"#)
        let (client, _) = makeClient(transport)

        do {
            try await client.reportEntitlements(["jws.one"])
            XCTFail("Expected a rejection")
        } catch {
            XCTAssertEqual(error as? PushRelayError, .rejected(statusCode: 422))
        }
    }

    func testEveryRegistrationIsAnnounced() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/devices", method: "POST", status: 201,
                     body: #"{"ownerId":"owner-1","deviceId":"device-1","deviceSecret":"secret-abc"}"#)
        let (client, _) = makeClient(transport, identity: nil)
        let registered = count(.pushRelayDeviceRegistered)

        try await client.ensureRegistered(pushToStartToken: nil)
        try await client.ensureRegistered(pushToStartToken: nil)

        XCTAssertEqual(registered(), 1, "A stored identity registers nothing")
    }

    func testLapseNeedsALapseDateAndAStateWithoutAccess() {
        XCTAssertTrue(PushRelayEntitlement(status: "expired", lapsedAt: Date(timeIntervalSince1970: 1)).hasLapsed)
        XCTAssertTrue(PushRelayEntitlement(status: "revoked", lapsedAt: Date(timeIntervalSince1970: 1)).hasLapsed)
        XCTAssertFalse(PushRelayEntitlement(status: "expired").hasLapsed)
        XCTAssertFalse(PushRelayEntitlement(status: "grace", lapsedAt: Date(timeIntervalSince1970: 1)).hasLapsed)
        XCTAssertFalse(PushRelayEntitlement(status: "active", lapsedAt: Date(timeIntervalSince1970: 1)).hasLapsed)
    }
}
