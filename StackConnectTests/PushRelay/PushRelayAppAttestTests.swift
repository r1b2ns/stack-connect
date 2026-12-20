import CryptoKit
import DeviceCheck
import XCTest
@testable import StackConnect

/// App Attest in `PushRelayClient`: the registration's attestation, the
/// assertion headers of write calls (exact client data), their order, and
/// the recovery rules (`attest_required`, `invalidKey`, `attest_challenge`,
/// `serverUnavailable`, `needsAttestation`).
@MainActor
final class PushRelayAppAttestTests: XCTestCase {

    // MARK: - Support

    /// Answers by the whole request; records every request and how many were
    /// in flight at once. Requests matching `slowPath` take `delay`.
    private final class ScriptedTransport: PushRelayTransport, @unchecked Sendable {
        typealias Handler = @Sendable (_ request: URLRequest, _ index: Int) -> (Int, String)

        private let lock = NSLock()
        private var _requests: [URLRequest] = []
        private var inFlight = 0
        private var _maxInFlight = 0
        private let handler: Handler
        private let slowPath: String?
        private let delay: Duration
        private let hold: AsyncGate?

        /// Requests to `slowPath` take `delay`, or wait for `hold` to open.
        init(slowPath: String? = nil, delay: Duration = .zero, hold: AsyncGate? = nil, handler: @escaping Handler) {
            self.handler = handler
            self.slowPath = slowPath
            self.delay = delay
            self.hold = hold
        }

        var requests: [URLRequest] { lock.withLock { _requests } }
        var maxInFlight: Int { lock.withLock { _maxInFlight } }

        var calls: [String] {
            requests.map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" }
        }

        func requests(_ method: String, _ path: String) -> [URLRequest] {
            requests.filter { $0.httpMethod == method && $0.url?.path == path }
        }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let index: Int = lock.withLock {
                _requests.append(request)
                inFlight += 1
                _maxInFlight = max(_maxInFlight, inFlight)
                return _requests.count - 1
            }
            defer { lock.withLock { inFlight -= 1 } }
            if let slowPath, request.url?.path == slowPath {
                if let hold {
                    await hold.wait()
                } else {
                    try await Task.sleep(for: delay)
                }
            }
            let (status, body) = handler(request, index)
            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "application/json"])!
            return (Data(body.utf8), response)
        }
    }

    private final class SleepRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private var _delays: [Duration] = []
        var delays: [Duration] { lock.withLock { _delays } }
        func record(_ delay: Duration) { lock.withLock { _delays.append(delay) } }
    }

    private static let fixedNow = Date(timeIntervalSince1970: 1_700_000_000)
    private static let registered = #"{"ownerId":"owner-2","deviceId":"device-2","deviceSecret":"secret-new"}"#
    private static let challengeBody = #"{"challenge":"c0ffee01","expiresIn":300}"#
    private static let prefs = #"{"categories":{}}"#
    nonisolated private static func error(_ code: String) -> String { #"{"error":"\#(code)"}"# }
    /// SHA-256 of no bytes.
    private static let emptyBodyHash = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"

    /// Challenges are `c0ffee01`, `c0ffee02`, ... in order.
    nonisolated private static func challenge(_ number: Int) -> String {
        #"{"challenge":"c0ffee0\#(number)","expiresIn":300}"#
    }

    private var attest: MockAppAttestService!
    private var keyStore: InMemoryAppAttestKeyStore!
    private var identityStore: InMemoryPushRelayIdentityStore!
    private var sleeps: SleepRecorder!

    override func setUp() async throws {
        try await super.setUp()
        attest = MockAppAttestService()
        keyStore = InMemoryAppAttestKeyStore()
        identityStore = InMemoryPushRelayIdentityStore()
        sleeps = SleepRecorder()
    }

    private func makeClient(_ transport: ScriptedTransport, environment: PushRelayEnvironment = .production) -> PushRelayClient {
        let sleeps = sleeps!
        return PushRelayClient(baseURL: URL(string: "https://relay.test")!, transport: transport, identityStore: identityStore,
                               environment: environment, notificationCenter: NotificationCenter(), appAttest: attest,
                               attestKeyStore: keyStore, now: { Self.fixedNow }, sleep: { sleeps.record($0) })
    }

    private func json(_ request: URLRequest?) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request?.httpBody)) as? [String: Any])
    }

    private func sha256(_ string: String) -> Data {
        Data(SHA256.hash(data: Data(string.utf8)))
    }

    private func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Counts the challenges issued so far, so each gets its own value.
    nonisolated private static func challengeCounter() -> @Sendable (URLRequest) -> String? {
        let count = LockedCount()
        return { request in
            guard request.httpMethod == "POST", request.url?.path == "/v1/attest/challenge" else { return nil }
            return challenge(count.increment())
        }
    }

    private final class LockedCount: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func increment() -> Int { lock.withLock { value += 1; return value } }
    }

    // MARK: - Registration

    func testFirstRegistrationCarriesTheAttestationOfANewKey() async throws {
        let transport = ScriptedTransport { request, _ in
            switch (request.httpMethod, request.url?.path) {
            case ("POST", "/v1/attest/challenge"): return (201, Self.challengeBody)
            case ("POST", "/v1/devices"): return (201, Self.registered)
            default: return (404, "{}")
            }
        }
        let client = makeClient(transport)

        try await client.ensureRegistered(pushToStartToken: nil, alertToken: nil)

        XCTAssertEqual(transport.calls, ["POST /v1/attest/challenge", "POST /v1/devices"])
        let challengeRequest = try XCTUnwrap(transport.requests.first)
        XCTAssertNil(challengeRequest.value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(challengeRequest.httpBody, "The challenge call has an empty body")
        XCTAssertEqual(attest.attestCalls.map(\.keyId), ["key-1"])
        XCTAssertEqual(attest.attestCalls.first?.clientDataHash, sha256("c0ffee01"), "clientDataHash = SHA256(challenge)")
        let body = try json(transport.requests("POST", "/v1/devices").first)
        let attestation = try XCTUnwrap(body["attestation"] as? [String: String])
        XCTAssertEqual(attestation, ["keyId": "key-1",
                                     "attestation": MockAppAttestService.attestation(of: "key-1").base64EncodedString(),
                                     "challenge": "c0ffee01"])
        XCTAssertNil(transport.requests("POST", "/v1/devices").first?.value(forHTTPHeaderField: PushRelayAssertion.assertionHeader))
        XCTAssertEqual(keyStore.keyId, "key-1", "Stored once the relay accepted it")
        XCTAssertNotNil(identityStore.identity)
    }

    func testAttestChallengeAtRegistrationRetriesOnceWithANewChallengeAndKey() async throws {
        let challenges = Self.challengeCounter()
        let transport = ScriptedTransport { request, _ in
            if let challenge = challenges(request) { return (201, challenge) }
            guard request.httpMethod == "POST", request.url?.path == "/v1/devices" else { return (404, "{}") }
            let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any]
            let challenge = (body?["attestation"] as? [String: String])?["challenge"]
            return challenge == "c0ffee01" ? (401, Self.error("attest_challenge")) : (201, Self.registered)
        }
        let client = makeClient(transport)

        try await client.ensureRegistered(pushToStartToken: nil, alertToken: nil)

        XCTAssertEqual(transport.calls, ["POST /v1/attest/challenge", "POST /v1/devices", "POST /v1/attest/challenge", "POST /v1/devices"])
        XCTAssertEqual(attest.generatedKeys, ["key-1", "key-2"], "A key is attested only once: a new one for the retry")
        XCTAssertEqual(keyStore.keyId, "key-2")
    }

    func testASecondAttestChallengeAtRegistrationFailsWithARetryableError() async throws {
        let challenges = Self.challengeCounter()
        let transport = ScriptedTransport { request, _ in
            if let challenge = challenges(request) { return (201, challenge) }
            return (401, Self.error("attest_challenge"))
        }
        let client = makeClient(transport)

        do {
            try await client.ensureRegistered(pushToStartToken: nil, alertToken: nil)
            XCTFail("Expected attestationFailed")
        } catch {
            XCTAssertEqual(error as? PushRelayError, .attestationFailed)
            XCTAssertTrue(PushRelayError.attestationFailed.isRetryable)
        }
        XCTAssertEqual(transport.requests("POST", "/v1/devices").count, 2, "Retried exactly once")
        XCTAssertNil(identityStore.identity)
        XCTAssertNil(keyStore.keyId)
    }

    func testUnsupportedDeviceNeverAttestsNorSigns() async throws {
        attest.isSupported = false
        let transport = ScriptedTransport { request, _ in
            switch (request.httpMethod, request.url?.path) {
            case ("POST", "/v1/devices"): return (201, Self.registered)
            case ("PUT", "/v1/alert-prefs"): return (200, Self.prefs)
            case ("POST", "/v1/asc-hooks"): return (201, #"{"hookId":"hook-1","url":"https://relay.test/asc/hook-1","secret":"whsec"}"#)
            default: return (404, "{}")
            }
        }
        let client = makeClient(transport, environment: .sandbox)

        try await client.ensureRegistered(pushToStartToken: nil, alertToken: nil)
        _ = try await client.updateAlertPreferences([.prMerged: false])
        _ = try await client.createAppStoreHook()

        XCTAssertEqual(transport.calls, ["POST /v1/devices", "PUT /v1/alert-prefs", "POST /v1/asc-hooks"])
        XCTAssertNil(try json(transport.requests.first)["attestation"], "No attestation in the registration")
        for request in transport.requests {
            XCTAssertNil(request.value(forHTTPHeaderField: PushRelayAssertion.timestampHeader))
            XCTAssertNil(request.value(forHTTPHeaderField: PushRelayAssertion.assertionHeader))
        }
        XCTAssertTrue(attest.generatedKeys.isEmpty)
        XCTAssertTrue(attest.assertionCalls.isEmpty)
        XCTAssertNil(keyStore.keyId)
    }

    func testSandboxDeviceRegistersWithoutAttestationWhenAppAttestFails() async throws {
        attest.attestErrors = [.failed]
        let transport = ScriptedTransport { request, _ in
            switch (request.httpMethod, request.url?.path) {
            case ("POST", "/v1/attest/challenge"): return (201, Self.challengeBody)
            case ("POST", "/v1/devices"): return (201, Self.registered)
            default: return (404, "{}")
            }
        }
        let client = makeClient(transport, environment: .sandbox)

        try await client.ensureRegistered(pushToStartToken: nil, alertToken: nil)

        XCTAssertNil(try json(transport.requests("POST", "/v1/devices").first)["attestation"])
        XCTAssertNil(keyStore.keyId)
    }

    func testUnauthorizedReRegistersWithANewAttestedKey() async throws {
        identityStore.identity = .fixture
        keyStore.keyId = "old-key"
        let transport = ScriptedTransport { request, _ in
            let bearer = request.value(forHTTPHeaderField: "Authorization")
            switch (request.httpMethod, request.url?.path) {
            case ("POST", "/v1/attest/challenge"): return (201, Self.challengeBody)
            case ("POST", "/v1/devices"): return (201, Self.registered)
            case ("PUT", "/v1/alert-prefs"): return bearer == "Bearer secret-new" ? (200, Self.prefs) : (401, Self.error("unauthorized"))
            default: return (404, "{}")
            }
        }
        let client = makeClient(transport)

        _ = try await client.updateAlertPreferences([.prMerged: true])

        XCTAssertEqual(transport.calls, ["PUT /v1/alert-prefs", "POST /v1/attest/challenge", "POST /v1/devices", "PUT /v1/alert-prefs"])
        XCTAssertNotNil(try json(transport.requests("POST", "/v1/devices").first)["attestation"])
        XCTAssertEqual(keyStore.keyId, "key-1")
        XCTAssertEqual(attest.assertionCalls.map(\.keyId), ["old-key", "key-1"], "The retry signs with the new key")
    }

    // MARK: - Signed writes

    func testWriteCallsCarryTheAssertionOverTheExactClientData() async throws {
        identityStore.identity = .fixture
        keyStore.keyId = "key-9"
        let transport = ScriptedTransport { request, _ in
            switch (request.httpMethod, request.url?.path) {
            case ("PUT", "/v1/alert-prefs"): return (200, Self.prefs)
            case ("GET", "/v1/alert-prefs"): return (200, Self.prefs)
            case ("DELETE", "/v1/hooks/hook-7"): return (200, #"{"ok":true}"#)
            default: return (404, "{}")
            }
        }
        let client = makeClient(transport)

        _ = try await client.updateAlertPreferences([.prMerged: false])
        try await client.deleteHook(id: "hook-7")
        _ = try await client.alertPreferences()

        let put = try XCTUnwrap(transport.requests("PUT", "/v1/alert-prefs").first)
        XCTAssertEqual(put.value(forHTTPHeaderField: "X-Attest-Timestamp"), "1700000000")
        XCTAssertEqual(put.value(forHTTPHeaderField: "X-Attest-Assertion"), Data("assertion-1".utf8).base64EncodedString())
        let putBody = try XCTUnwrap(put.httpBody)
        let putClientData = "PUT\n/v1/alert-prefs\n\(sha256Hex(putBody))\n1700000000"
        XCTAssertEqual(attest.assertionCalls.first?.keyId, "key-9")
        XCTAssertEqual(attest.assertionCalls.first?.clientDataHash, sha256(putClientData))

        let delete = try XCTUnwrap(transport.requests("DELETE", "/v1/hooks/hook-7").first)
        XCTAssertEqual(delete.value(forHTTPHeaderField: "X-Attest-Assertion"), Data("assertion-2".utf8).base64EncodedString())
        XCTAssertEqual(attest.assertionCalls.last?.clientDataHash,
                       sha256("DELETE\n/v1/hooks/hook-7\n\(Self.emptyBodyHash)\n1700000000"),
                       "Path only, and the empty body hashes as SHA256 of no bytes")

        let get = try XCTUnwrap(transport.requests("GET", "/v1/alert-prefs").first)
        XCTAssertNil(get.value(forHTTPHeaderField: "X-Attest-Assertion"), "GET is never signed")
        XCTAssertEqual(attest.assertionCalls.count, 2)
    }

    func testClientDataFormat() {
        let clientData = PushRelayAssertion.clientData(method: "post", path: "/v1/hooks", body: Data("{}".utf8), timestamp: "42")
        XCTAssertEqual(String(decoding: clientData, as: UTF8.self),
                       "POST\n/v1/hooks\n44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a\n42")
        XCTAssertEqual(String(decoding: PushRelayAssertion.clientData(method: "DELETE", path: "/v1/hooks", body: nil, timestamp: "7"),
                              as: UTF8.self),
                       "DELETE\n/v1/hooks\n\(Self.emptyBodyHash)\n7")
    }

    func testLeavingAndAttestingAreNeverSigned() {
        XCTAssertFalse(PushRelayAssertion.isSigned(method: "DELETE", path: "/v1/devices/me"))
        XCTAssertFalse(PushRelayAssertion.isSigned(method: "POST", path: "/v1/devices/me/attest"))
        XCTAssertFalse(PushRelayAssertion.isSigned(method: "GET", path: "/v1/hooks"))
        XCTAssertTrue(PushRelayAssertion.isSigned(method: "PUT", path: "/v1/devices/me"))
        XCTAssertTrue(PushRelayAssertion.isSigned(method: "PATCH", path: "/v1/revenue-hooks/hook-1"))
        XCTAssertTrue(PushRelayAssertion.isSigned(method: "DELETE", path: "/v1/hooks"))
    }

    func testDeleteDeviceIsNotSignedAndForgetsTheKey() async throws {
        identityStore.identity = .fixture
        keyStore.keyId = "key-9"
        let transport = ScriptedTransport { _, _ in (200, #"{"ok":true}"#) }
        let client = makeClient(transport)

        try await client.deleteDevice()

        XCTAssertNil(transport.requests.first?.value(forHTTPHeaderField: "X-Attest-Assertion"))
        XCTAssertTrue(attest.assertionCalls.isEmpty)
        XCTAssertNil(keyStore.keyId)
    }

    func testSignedWritesReachTheRelayOneAtATimeInSigningOrder() async throws {
        identityStore.identity = .fixture
        keyStore.keyId = "key-9"
        let transport = ScriptedTransport(slowPath: "/v1/alert-prefs", delay: .milliseconds(50)) { _, _ in (200, Self.prefs) }
        let client = makeClient(transport)

        async let first = client.updateAlertPreferences([.prMerged: true])
        async let second = client.updateAlertPreferences([.prMerged: false])
        async let third = client.updateAlertPreferences([.prMerged: true])
        _ = try await [first, second, third]

        XCTAssertEqual(transport.maxInFlight, 1, "Never two signed writes in flight")
        let assertions = transport.requests.compactMap { $0.value(forHTTPHeaderField: "X-Attest-Assertion") }
        XCTAssertEqual(assertions, (1...3).map { Data("assertion-\($0)".utf8).base64EncodedString() },
                       "The relay receives the counters in the order they were signed")
    }

    func testReadsAreNotHeldBehindASignedWrite() async throws {
        identityStore.identity = .fixture
        keyStore.keyId = "key-9"
        let hold = AsyncGate()
        let transport = ScriptedTransport(slowPath: "/v1/alert-prefs", hold: hold) { request, _ in
            request.httpMethod == "GET" ? (200, "[]") : (200, Self.prefs)
        }
        let client = makeClient(transport)

        let write = Task { try await client.updateAlertPreferences([.prMerged: true]) }
        await hold.waitForArrivals(1)
        let readDone = LockedFlag()
        let read = Task {
            _ = try await client.hooks()
            readDone.set(true)
        }
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(10))
        while !readDone.value, clock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }

        XCTAssertTrue(readDone.value, "The read finished while the signed write was still in flight")
        await hold.open()
        _ = try await write.value
        try await read.value
        XCTAssertEqual(transport.maxInFlight, 2)
    }

    // MARK: - Recovery

    func testAttestRequiredIsRetriedOnceWithAFreshAssertion() async throws {
        identityStore.identity = .fixture
        keyStore.keyId = "key-9"
        let transport = ScriptedTransport { _, index in
            index == 0 ? (401, Self.error("attest_required")) : (200, Self.prefs)
        }
        let client = makeClient(transport)

        _ = try await client.updateAlertPreferences([.prMerged: true])

        XCTAssertEqual(transport.calls, ["PUT /v1/alert-prefs", "PUT /v1/alert-prefs"])
        let assertions = transport.requests.map { $0.value(forHTTPHeaderField: "X-Attest-Assertion") }
        XCTAssertEqual(assertions, [Data("assertion-1".utf8).base64EncodedString(), Data("assertion-2".utf8).base64EncodedString()])
        XCTAssertEqual(keyStore.keyId, "key-9")
    }

    func testASecondAttestRequiredAttestsANewKeyThenRetries() async throws {
        identityStore.identity = .fixture
        keyStore.keyId = "key-9"
        let transport = ScriptedTransport { request, _ in
            switch (request.httpMethod, request.url?.path) {
            case ("POST", "/v1/attest/challenge"): return (201, Self.challengeBody)
            case ("POST", "/v1/devices/me/attest"): return (200, #"{"ok":true,"environment":"production"}"#)
            case ("PUT", "/v1/alert-prefs"):
                let signedWithNewKey = request.value(forHTTPHeaderField: "X-Attest-Assertion")
                    == Data("assertion-3".utf8).base64EncodedString()
                return signedWithNewKey ? (200, Self.prefs) : (401, Self.error("attest_required"))
            default: return (404, "{}")
            }
        }
        let client = makeClient(transport)

        _ = try await client.updateAlertPreferences([.prMerged: true])

        XCTAssertEqual(transport.calls, ["PUT /v1/alert-prefs", "PUT /v1/alert-prefs", "POST /v1/attest/challenge",
                                         "POST /v1/devices/me/attest", "PUT /v1/alert-prefs"])
        let attestRequest = try XCTUnwrap(transport.requests("POST", "/v1/devices/me/attest").first)
        XCTAssertEqual(attestRequest.value(forHTTPHeaderField: "Authorization"), "Bearer secret-abc")
        XCTAssertNil(attestRequest.value(forHTTPHeaderField: "X-Attest-Assertion"), "Attesting is not signed")
        XCTAssertEqual(try json(attestRequest) as? [String: String],
                       ["keyId": "key-1", "attestation": MockAppAttestService.attestation(of: "key-1").base64EncodedString(),
                        "challenge": "c0ffee01"])
        XCTAssertEqual(keyStore.keyId, "key-1")
        XCTAssertEqual(attest.assertionCalls.map(\.keyId), ["key-9", "key-9", "key-1"])
    }

    func testAttestRequiredAfterANewKeyFailsWithARetryableError() async throws {
        identityStore.identity = .fixture
        keyStore.keyId = "key-9"
        let transport = ScriptedTransport { request, _ in
            switch (request.httpMethod, request.url?.path) {
            case ("POST", "/v1/attest/challenge"): return (201, Self.challengeBody)
            case ("POST", "/v1/devices/me/attest"): return (200, #"{"ok":true,"environment":"production"}"#)
            default: return (401, Self.error("attest_required"))
            }
        }
        let client = makeClient(transport)

        do {
            _ = try await client.updateAlertPreferences([.prMerged: true])
            XCTFail("Expected attestationFailed")
        } catch {
            XCTAssertEqual(error as? PushRelayError, .attestationFailed)
        }
        XCTAssertEqual(transport.requests("PUT", "/v1/alert-prefs").count, 3, "Fresh assertion once, new key once: no loop")
        XCTAssertEqual(transport.requests("POST", "/v1/devices/me/attest").count, 1)
    }

    func testInvalidKeyAttestsANewKeyThenSendsTheCall() async throws {
        identityStore.identity = .fixture
        keyStore.keyId = "lost-key"
        attest.invalidKeys = ["lost-key"]
        let transport = ScriptedTransport { request, _ in
            switch (request.httpMethod, request.url?.path) {
            case ("POST", "/v1/attest/challenge"): return (201, Self.challengeBody)
            case ("POST", "/v1/devices/me/attest"): return (200, #"{"ok":true,"environment":"production"}"#)
            case ("PUT", "/v1/alert-prefs"): return (200, Self.prefs)
            default: return (404, "{}")
            }
        }
        let client = makeClient(transport)

        _ = try await client.updateAlertPreferences([.prMerged: true])

        XCTAssertEqual(transport.calls, ["POST /v1/attest/challenge", "POST /v1/devices/me/attest", "PUT /v1/alert-prefs"],
                       "The call never went out with the lost key")
        XCTAssertEqual(keyStore.keyId, "key-1")
        XCTAssertEqual(transport.requests.last?.value(forHTTPHeaderField: "X-Attest-Assertion"),
                       Data("assertion-1".utf8).base64EncodedString())
    }

    /// Regression: a reinstall leaves the old key id in the Keychain and iOS
    /// refuses its assertion with `DCError.invalidInput`. The device attests
    /// a new key and the call goes out once, signed with it.
    func testInvalidInputAssertionAttestsANewKeyThenSendsTheCall() async throws {
        identityStore.identity = .fixture
        keyStore.keyId = "lost-key"
        attest.assertionErrors = [AppAttestError(DCError(.invalidInput))]
        let transport = ScriptedTransport { request, _ in
            switch (request.httpMethod, request.url?.path) {
            case ("POST", "/v1/attest/challenge"): return (201, Self.challengeBody)
            case ("POST", "/v1/devices/me/attest"): return (200, #"{"ok":true,"environment":"production"}"#)
            case ("PUT", "/v1/alert-prefs"): return (200, Self.prefs)
            default: return (404, "{}")
            }
        }
        let client = makeClient(transport)

        _ = try await client.updateAlertPreferences([.prMerged: true])

        XCTAssertEqual(transport.calls, ["POST /v1/attest/challenge", "POST /v1/devices/me/attest", "PUT /v1/alert-prefs"],
                       "The call never went out with the lost key")
        XCTAssertEqual(attest.assertionCalls.map(\.keyId), ["lost-key", "key-1"])
        XCTAssertEqual(attest.generatedKeys, ["key-1"], "One new key, no loop")
        XCTAssertEqual(keyStore.keyId, "key-1")
        XCTAssertEqual(transport.requests.last?.value(forHTTPHeaderField: "X-Attest-Assertion"),
                       Data("assertion-1".utf8).base64EncodedString())
    }

    func testAttestRequiredWithoutAKeyAttestsOne() async throws {
        identityStore.identity = .fixture
        let transport = ScriptedTransport { request, _ in
            switch (request.httpMethod, request.url?.path) {
            case ("POST", "/v1/attest/challenge"): return (201, Self.challengeBody)
            case ("POST", "/v1/devices/me/attest"): return (200, #"{"ok":true,"environment":"production"}"#)
            case ("PUT", "/v1/alert-prefs"):
                return request.value(forHTTPHeaderField: "X-Attest-Assertion") == nil
                    ? (401, Self.error("attest_required")) : (200, Self.prefs)
            default: return (404, "{}")
            }
        }
        let client = makeClient(transport)

        _ = try await client.updateAlertPreferences([.prMerged: true])

        XCTAssertEqual(transport.calls, ["PUT /v1/alert-prefs", "POST /v1/attest/challenge", "POST /v1/devices/me/attest",
                                         "PUT /v1/alert-prefs"])
        XCTAssertEqual(keyStore.keyId, "key-1")
    }

    func testAttestChallengeWhenAttestingRetriesOnce() async throws {
        identityStore.identity = .fixture
        attest.invalidKeys = ["lost-key"]
        keyStore.keyId = "lost-key"
        let challenges = Self.challengeCounter()
        let transport = ScriptedTransport { request, _ in
            if let challenge = challenges(request) { return (201, challenge) }
            switch (request.httpMethod, request.url?.path) {
            case ("POST", "/v1/devices/me/attest"):
                let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: String]
                return body?["challenge"] == "c0ffee01" ? (401, Self.error("attest_challenge")) : (200, #"{"ok":true}"#)
            case ("PUT", "/v1/alert-prefs"): return (200, Self.prefs)
            default: return (404, "{}")
            }
        }
        let client = makeClient(transport)

        _ = try await client.updateAlertPreferences([.prMerged: true])

        XCTAssertEqual(transport.requests("POST", "/v1/devices/me/attest").count, 2)
        XCTAssertEqual(keyStore.keyId, "key-2")
    }

    func testServerUnavailableIsRetriedWithBackoff() async throws {
        identityStore.identity = .fixture
        keyStore.keyId = "key-9"
        attest.assertionErrors = [.serverUnavailable]
        let transport = ScriptedTransport { _, _ in (200, Self.prefs) }
        let client = makeClient(transport)

        _ = try await client.updateAlertPreferences([.prMerged: true])

        XCTAssertEqual(sleeps.delays, [PushRelayClient.attestRetryDelays[0]])
        XCTAssertEqual(transport.requests.count, 1)
        XCTAssertNotNil(transport.requests.first?.value(forHTTPHeaderField: "X-Attest-Assertion"))
    }

    func testServerUnavailableThatPersistsSurfacesARetryableError() async throws {
        identityStore.identity = .fixture
        keyStore.keyId = "key-9"
        attest.assertionErrors = Array(repeating: .serverUnavailable, count: PushRelayClient.attestRetryDelays.count + 1)
        let transport = ScriptedTransport { _, _ in (200, Self.prefs) }
        let client = makeClient(transport)

        do {
            _ = try await client.updateAlertPreferences([.prMerged: true])
            XCTFail("Expected attestationFailed")
        } catch {
            let relayError = try XCTUnwrap(error as? PushRelayError)
            XCTAssertEqual(relayError, .attestationFailed)
            XCTAssertTrue(relayError.isRetryable, "The user can try again")
        }
        XCTAssertEqual(sleeps.delays, PushRelayClient.attestRetryDelays)
        XCTAssertTrue(transport.requests.isEmpty, "Nothing unsigned went out")
        XCTAssertEqual(keyStore.keyId, "key-9", "A server outage is not a lost key")
    }

    // MARK: - Device status

    func testNeedsAttestationInTheStatusAttestsTheDevice() async throws {
        identityStore.identity = .fixture
        let status = #"""
        {"ownerId":"owner-1","deviceId":"device-1","environment":"production","canPush":true,"hasPushToStartToken":false,
         "attested":false,"needsAttestation":true,
         "entitlement":{"status":"grace","productId":"com.example.app.push.monthly","expiresAt":1700000000,
                        "graceUntil":1700086400,"autoRenew":true,"lapsedAt":null}}
        """#
        let transport = ScriptedTransport { request, _ in
            switch (request.httpMethod, request.url?.path) {
            case ("GET", "/v1/devices/me"): return (200, status)
            case ("POST", "/v1/attest/challenge"): return (201, Self.challengeBody)
            case ("POST", "/v1/devices/me/attest"): return (200, #"{"ok":true,"environment":"production"}"#)
            default: return (404, "{}")
            }
        }
        let client = makeClient(transport)

        let result = try await client.deviceStatus()

        XCTAssertTrue(result.needsAttestation)
        XCTAssertFalse(result.attested)
        XCTAssertEqual(result.entitlement, PushRelayEntitlement(status: "grace", productId: "com.example.app.push.monthly",
                                                                expiresAt: Date(timeIntervalSince1970: 1_700_000_000),
                                                                graceUntil: Date(timeIntervalSince1970: 1_700_086_400),
                                                                autoRenew: true, lapsedAt: nil))
        XCTAssertEqual(transport.calls, ["GET /v1/devices/me", "POST /v1/attest/challenge", "POST /v1/devices/me/attest"])
        XCTAssertEqual(keyStore.keyId, "key-1")
    }

    func testNeedsAttestationOnAnUnsupportedDeviceDoesNothing() async throws {
        attest.isSupported = false
        identityStore.identity = .fixture
        let transport = ScriptedTransport { _, _ in
            (200, #"{"ownerId":"owner-1","deviceId":"device-1","environment":"sandbox","canPush":true,"hasPushToStartToken":false,"needsAttestation":true}"#)
        }
        let client = makeClient(transport, environment: .sandbox)

        _ = try await client.deviceStatus()

        XCTAssertEqual(transport.calls, ["GET /v1/devices/me"])
        XCTAssertNil(keyStore.keyId)
    }

    func testStatusFromAnOlderRelayDecodesWithoutTheNewFields() throws {
        let json = #"{"ownerId":"owner-1","deviceId":"device-1","environment":"sandbox","canPush":true,"hasPushToStartToken":true}"#
        let status = try JSONDecoder().decode(PushRelayDeviceStatus.self, from: Data(json.utf8))

        XCTAssertFalse(status.attested)
        XCTAssertFalse(status.needsAttestation)
        XCTAssertNil(status.entitlement)
    }

    func testStatusWithANullEntitlementDecodes() throws {
        let json = #"{"ownerId":"owner-1","deviceId":"device-1","environment":"production","canPush":false,"hasPushToStartToken":false,"attested":true,"needsAttestation":false,"entitlement":null}"#
        let status = try JSONDecoder().decode(PushRelayDeviceStatus.self, from: Data(json.utf8))

        XCTAssertTrue(status.attested)
        XCTAssertNil(status.entitlement)
    }

    // MARK: - Service and key store

    func testDeviceCheckErrorsMapToTheRecoveryCases() {
        XCTAssertEqual(AppAttestError(DCError(.invalidKey)), .invalidKey)
        XCTAssertEqual(AppAttestError(DCError(.serverUnavailable)), .serverUnavailable)
        XCTAssertEqual(AppAttestError(DCError(.featureUnsupported)), .unsupported)
        XCTAssertEqual(AppAttestError(DCError(.unknownSystemFailure)), .failed)
        XCTAssertEqual(AppAttestError(URLError(.timedOut)), .failed)
    }

    /// Regression: after a reinstall iOS reports the lost key id as
    /// `DCError.invalidInput` (not `.invalidKey`); it must still recover.
    func testInvalidInputMapsToInvalidKey() {
        XCTAssertEqual(AppAttestError(DCError(.invalidInput)), .invalidKey)
        XCTAssertEqual(AppAttestError(DCError(.invalidInput)).category, "invalid_key")
    }

    func testKeyStoreKeepsTheKeyIdInTheKeychainAndSurvivesTheAppReset() {
        let keychain = MockKeyStorable()
        let store = AppAttestKeyStore(keychain: keychain)

        store.saveKeyId("key-1")
        XCTAssertEqual(keychain.string(forKey: AppAttestKeyStore.keyIdKey), "key-1")
        XCTAssertEqual(AppAttestKeyStore(keychain: keychain).keyId, "key-1")
        store.saveKeyId(nil)
        XCTAssertNil(store.keyId)
        XCTAssertTrue(AppDataResetter.keptKeychainKeys.contains(AppAttestKeyStore.keyIdKey),
                      "Kept with the device identity it belongs to")
    }
}
