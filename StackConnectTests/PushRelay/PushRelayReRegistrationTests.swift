import XCTest
@testable import StackConnect

/// Regression: the relay forgot the device (admin cleanup, pruning) and every
/// authenticated call answered 401 forever, since the identity in the
/// Keychain survives reinstalls. `PushRelayClient` now registers again and
/// retries the call once.
@MainActor
final class PushRelayReRegistrationTests: XCTestCase {

    /// Answers by the request (method, path, bearer); records every request.
    /// The registration can be slowed down to keep it in flight.
    private final class ScriptedRelayTransport: PushRelayTransport, @unchecked Sendable {
        typealias Handler = @Sendable (_ method: String, _ path: String, _ bearer: String?) -> (Int, String)

        private let lock = NSLock()
        private var _requests: [URLRequest] = []
        private let handler: Handler
        private let registrationDelay: UInt64

        init(registrationDelay: UInt64 = 0, handler: @escaping Handler) {
            self.handler = handler
            self.registrationDelay = registrationDelay
        }

        var requests: [URLRequest] { lock.withLock { _requests } }

        func requests(_ method: String, _ path: String) -> [URLRequest] {
            requests.filter { $0.httpMethod == method && $0.url?.path == path }
        }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            lock.withLock { _requests.append(request) }
            let method = request.httpMethod ?? "GET"
            let path = request.url?.path ?? ""
            if method == "POST", path == "/v1/devices", registrationDelay > 0 {
                try await Task.sleep(nanoseconds: registrationDelay)
            }
            let bearer = request.value(forHTTPHeaderField: "Authorization")?.replacingOccurrences(of: "Bearer ", with: "")
            let (status, body) = handler(method, path, bearer)
            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "application/json"])!
            return (Data(body.utf8), response)
        }
    }

    private static let registered = #"{"ownerId":"owner-2","deviceId":"device-2","deviceSecret":"secret-new"}"#
    private static let unauthorized = #"{"error":"unauthorized"}"#

    /// `GET /v1/hooks` accepts only the new secret; registration succeeds.
    private static let forgottenDevice: ScriptedRelayTransport.Handler = { method, path, bearer in
        switch (method, path) {
        case ("POST", "/v1/devices"): return (201, PushRelayReRegistrationTests.registered)
        case ("GET", "/v1/hooks"): return bearer == "secret-new" ? (200, "[]") : (401, PushRelayReRegistrationTests.unauthorized)
        default: return (404, "{}")
        }
    }

    private var center: NotificationCenter!
    private var reRegisteredCount = 0
    private var observerToken: NSObjectProtocol?

    override func setUp() async throws {
        try await super.setUp()
        center = NotificationCenter()
        reRegisteredCount = 0
        observerToken = center.addObserver(forName: .pushRelayDeviceReRegistered, object: nil, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.reRegisteredCount += 1 }
        }
    }

    override func tearDown() async throws {
        if let observerToken { center.removeObserver(observerToken) }
        try await super.tearDown()
    }

    private func makeClient(_ transport: ScriptedRelayTransport) -> (PushRelayClient, InMemoryPushRelayIdentityStore) {
        let store = InMemoryPushRelayIdentityStore(identity: .fixture, lastPushToStartToken: "p2s-token")
        store.lastAlertToken = "alert-token"
        store.lastReviewPushToStartToken = "review-token"
        let client = PushRelayClient(baseURL: URL(string: "https://relay.test")!, transport: transport, identityStore: store,
                                     environment: .sandbox, notificationCenter: center)
        return (client, store)
    }

    func testUnauthorizedRegistersAgainAndRetriesTheCallOnce() async throws {
        let transport = ScriptedRelayTransport(handler: Self.forgottenDevice)
        let (client, store) = makeClient(transport)

        let hooks = try await client.hooks()

        XCTAssertTrue(hooks.isEmpty)
        XCTAssertEqual(transport.requests.map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" },
                       ["GET /v1/hooks", "POST /v1/devices", "GET /v1/hooks"])
        let registration = try XCTUnwrap(transport.requests("POST", "/v1/devices").first)
        XCTAssertNil(registration.value(forHTTPHeaderField: "Authorization"), "Registration is unauthenticated")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(registration.httpBody)) as? [String: Any])
        XCTAssertEqual(body["pushToStartToken"] as? String, "p2s-token", "The last known tokens go with the registration")
        XCTAssertEqual(body["alertToken"] as? String, "alert-token")
        XCTAssertEqual(transport.requests.last?.value(forHTTPHeaderField: "Authorization"), "Bearer secret-new")
        XCTAssertEqual(store.identity, PushRelayIdentity(ownerId: "owner-2", deviceId: "device-2", deviceSecret: "secret-new", environment: .sandbox))
        XCTAssertEqual(store.lastPushToStartToken, "p2s-token")
        XCTAssertEqual(store.lastAlertToken, "alert-token")
        XCTAssertNil(store.lastReviewPushToStartToken, "Not part of a registration: forgotten, so it is sent again")
        XCTAssertEqual(reRegisteredCount, 1, "The hooks are told to be created again")
    }

    func testASecondUnauthorizedIsThrownWithoutLooping() async throws {
        let transport = ScriptedRelayTransport { method, path, _ in
            method == "POST" && path == "/v1/devices" ? (201, Self.registered) : (401, Self.unauthorized)
        }
        let (client, _) = makeClient(transport)

        do {
            _ = try await client.hooks()
            XCTFail("Expected unauthorized")
        } catch {
            XCTAssertEqual(error as? PushRelayError, .unauthorized)
        }
        XCTAssertEqual(transport.requests("POST", "/v1/devices").count, 1)
        XCTAssertEqual(transport.requests("GET", "/v1/hooks").count, 2, "Retried exactly once")
    }

    func testConcurrentUnauthorizedCallsRegisterOnce() async throws {
        let transport = ScriptedRelayTransport(registrationDelay: 100_000_000, handler: Self.forgottenDevice)
        let (client, _) = makeClient(transport)

        async let first = client.hooks()
        async let second = client.hooks()
        async let third = client.hooks()
        let results = try await [first, second, third]

        XCTAssertEqual(results.count, 3)
        XCTAssertEqual(transport.requests("POST", "/v1/devices").count, 1, "One registration shared by every caller")
        XCTAssertEqual(reRegisteredCount, 1)
    }

    func testEnsureRegisteredDuringAReRegistrationSharesIt() async throws {
        let transport = ScriptedRelayTransport(registrationDelay: 100_000_000, handler: Self.forgottenDevice)
        let (client, _) = makeClient(transport)

        async let hooks = client.hooks()
        // Let the 401 arrive and the re-registration start.
        while transport.requests("POST", "/v1/devices").isEmpty {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        let identity = try await client.ensureRegistered(pushToStartToken: nil)
        _ = try await hooks

        XCTAssertEqual(identity.deviceSecret, "secret-new")
        XCTAssertEqual(transport.requests("POST", "/v1/devices").count, 1)
    }

    func testFailedReRegistrationKeepsTheOldIdentity() async throws {
        let transport = ScriptedRelayTransport { method, path, _ in
            method == "POST" && path == "/v1/devices" ? (500, "{}") : (401, Self.unauthorized)
        }
        let (client, store) = makeClient(transport)

        do {
            _ = try await client.hooks()
            XCTFail("Expected the registration's error")
        } catch {
            XCTAssertEqual(error as? PushRelayError, .server(statusCode: 500))
        }
        XCTAssertEqual(store.identity, .fixture, "Kept, so the next call tries again")
        XCTAssertEqual(store.lastPushToStartToken, "p2s-token")
        XCTAssertEqual(store.lastAlertToken, "alert-token")
        XCTAssertEqual(store.lastReviewPushToStartToken, "review-token")
        XCTAssertEqual(reRegisteredCount, 0)
    }

    func testDeleteDeviceStillTreatsUnauthorizedAsGone() async throws {
        let transport = ScriptedRelayTransport { method, path, _ in
            method == "POST" && path == "/v1/devices" ? (201, Self.registered) : (401, Self.unauthorized)
        }
        let (client, store) = makeClient(transport)

        try await client.deleteDevice()

        XCTAssertTrue(transport.requests("POST", "/v1/devices").isEmpty, "Never registered again")
        XCTAssertNil(store.identity)
        XCTAssertFalse(client.isRegistered)
        XCTAssertEqual(reRegisteredCount, 0)
    }
}
