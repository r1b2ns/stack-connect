#if DEBUG
import Network
import StackProtocols
import XCTest
@testable import StackConnect

// MARK: - Start policy, analytics, feature flags

@MainActor
final class StackAuditBootstrapTests: XCTestCase {

    private final class RecordingAuditor: FeatureFlagReadAuditing, @unchecked Sendable {
        var reads: [(FeatureFlag, Bool)] = []
        let answer: Bool
        init(answer: Bool) { self.answer = answer }
        func audit(_ flag: FeatureFlag, resolved: Bool) -> Bool {
            reads.append((flag, resolved))
            return answer
        }
    }

    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() async throws {
        try await super.setUp()
        suiteName = "StackAuditBootstrapTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() async throws {
        if !StackAuditBootstrap.isRunning {
            FeatureFlags.readAuditor = nil
        }
        defaults.removePersistentDomain(forName: suiteName)
        try await super.tearDown()
    }

    func testPolicyNeverStartsInFakeDataMode() {
        XCTAssertFalse(StackAuditStartPolicy.shouldStart(isFakeDataMode: true, isUnitTestHost: false))
        XCTAssertFalse(StackAuditStartPolicy.shouldStart(isFakeDataMode: true, isUnitTestHost: true))
    }

    func testPolicyNeverStartsInAUnitTestHost() {
        XCTAssertFalse(StackAuditStartPolicy.shouldStart(isFakeDataMode: false, isUnitTestHost: true))
    }

    func testPolicyStartsOnARegularDebugLaunch() {
        XCTAssertTrue(StackAuditStartPolicy.shouldStart(isFakeDataMode: false, isUnitTestHost: false))
    }

    /// This process is a unit-test host: the app delegate's start was a no-op.
    func testNotRunningInThisUnitTestHost() throws {
        try XCTSkipIf(StackAuditBootstrap.isRunning, "The opt-in capture-chain test started StackAudit in this process.")

        StackAuditBootstrap.start(isFakeDataMode: false, isUnitTestHost: true)
        StackAuditBootstrap.start(isFakeDataMode: true, isUnitTestHost: false)

        XCTAssertFalse(StackAuditBootstrap.isRunning)
        XCTAssertNil(FeatureFlags.readAuditor)
        XCTAssertFalse(StackAuditBootstrap.show())
    }

    func testAnalyticsProviderIsSilentWhileNotRunning() throws {
        try XCTSkipIf(StackAuditBootstrap.isRunning, "The opt-in capture-chain test started StackAudit in this process.")
        let provider = StackAuditAnalyticsProvider()

        // Nothing to observe but "does not trap": StackAudit is not started.
        provider.send(AnalyticsEvent(name: "screen_view", parameters: ["screen_name": .string("home")]))
        provider.setUserProperty("2", forName: "account_count")
    }

    func testFlagReadsWithoutAnAuditorAreUnchanged() {
        let flags = FeatureFlags(defaults: defaults)
        defaults.set(true, forKey: FeatureFlag.accountCategories.rawValue)

        XCTAssertTrue(flags.isEnabled(.accountCategories))
        XCTAssertFalse(flags.isEnabled(.codeFeed))
    }

    func testAuditorSeesTheResolvedValueAndItsAnswerWins() throws {
        let flags = FeatureFlags(defaults: defaults)
        defaults.set(true, forKey: FeatureFlag.accountCategories.rawValue)
        let auditor = RecordingAuditor(answer: false)
        FeatureFlags.readAuditor = auditor

        XCTAssertFalse(flags.isEnabled(.accountCategories))

        let read = try XCTUnwrap(auditor.reads.first)
        XCTAssertEqual(read.0, .accountCategories)
        XCTAssertTrue(read.1, "The auditor gets the value resolved from the stored override")
    }

    func testSecretNamesCoverKeyMaterialAndGoogleTokenExchange() {
        for field in ["assertion", "private_key", "privateKey", "p8", "code_verifier"] {
            XCTAssertTrue(StackAuditSecretNames.fields.contains(field), field)
        }
        for header in ["X-Goog-Firebase-Installations-Auth", "X-Apple-ID-Session-Id", "scnt"] {
            XCTAssertTrue(StackAuditSecretNames.headers.contains(header), header)
        }
    }
}

// MARK: - Capture chain (opt-in)

/// StackAudit and the app's network audit on the same sessions, end to end
/// against a loopback HTTP server: each request reaches the server once, the
/// network audit records it once and the caller gets the real response.
///
/// Opt-in, because it installs both recorders for the rest of the test
/// process (global swizzles): run it alone with
/// `TEST_RUNNER_STACK_AUDIT_CHAIN=1 xcodebuild test … -only-testing:StackConnectTests/StackAuditCaptureChainTests`.
@MainActor
final class StackAuditCaptureChainTests: XCTestCase {

    private final class CollectingSink: NetworkAuditExchangeSink, @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [NetworkAuditExchange] = []
        func record(_ exchange: NetworkAuditExchange) {
            lock.lock(); stored.append(exchange); lock.unlock()
        }
        var exchanges: [NetworkAuditExchange] {
            lock.lock(); defer { lock.unlock() }; return stored
        }
    }

    private static let sink = CollectingSink()
    private var server: LoopbackHTTPServer!

    override func setUp() async throws {
        try await super.setUp()
        guard ProcessInfo.processInfo.environment["STACK_AUDIT_CHAIN"] == "1" else {
            throw XCTSkip("Set TEST_RUNNER_STACK_AUDIT_CHAIN=1 and run this class alone.")
        }
        // Same order as a real launch: network audit (StackConnectApp.init),
        // then StackAudit (both in StackConnectApp.init).
        NetworkAuditSessionInstaller.install(sink: Self.sink)
        StackAuditBootstrap.startCapture()
        server = try await LoopbackHTTPServer.start()
    }

    override func tearDown() async throws {
        server?.stop()
        try await super.tearDown()
    }

    func testDefaultConfigurationPutsStackAuditFirstThenTheNetworkAudit() {
        let names = (URLSessionConfiguration.default.protocolClasses ?? []).map { NSStringFromClass($0) }

        XCTAssertTrue(names.first?.hasSuffix("StackAuditURLProtocol") == true, "\(names)")
        XCTAssertTrue(names.dropFirst().first?.hasSuffix("NetworkAuditURLProtocol") == true, "\(names)")
        XCTAssertEqual(names.filter { $0.hasSuffix("StackAuditURLProtocol") }.count, 1)
        XCTAssertEqual(names.filter { $0.hasSuffix("NetworkAuditURLProtocol") }.count, 1)

        let ephemeral = (URLSessionConfiguration.ephemeral.protocolClasses ?? []).map { NSStringFromClass($0) }
        XCTAssertTrue(ephemeral.first?.hasSuffix("StackAuditURLProtocol") == true, "\(ephemeral)")
    }

    func testSessionFromDefaultConfigurationSendsOnceAndIsRecordedOnce() async throws {
        let session = URLSession(configuration: .default)
        try await assertSentOnceAndRecordedOnce(session: session, path: "/default")
    }

    func testSharedSessionSendsOnceAndIsRecordedOnce() async throws {
        try await assertSentOnceAndRecordedOnce(session: .shared, path: "/shared")
    }

    func testPostBodyReachesTheServerOnce() async throws {
        var request = URLRequest(url: server.url(path: "/post"))
        request.httpMethod = "POST"
        request.httpBody = Data("hello=world".utf8)
        let before = Self.sink.exchanges.count

        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)

        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "ok /post")
        XCTAssertEqual(server.requests(forPath: "/post").count, 1)
        XCTAssertTrue(server.requests(forPath: "/post").first?.contains("hello=world") == true)
        try await waitForExchanges(count: before + 1)
        XCTAssertEqual(Self.sink.exchanges.count, before + 1)
        XCTAssertEqual(Self.sink.exchanges.last?.requestBody, Data("hello=world".utf8))
    }

    // MARK: - Helpers

    private func assertSentOnceAndRecordedOnce(session: URLSession, path: String) async throws {
        let before = Self.sink.exchanges.count

        let (data, response) = try await session.data(from: server.url(path: path))

        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "ok \(path)")
        XCTAssertEqual(server.requests(forPath: path).count, 1, "sent once")
        try await waitForExchanges(count: before + 1)
        // Give a duplicate a chance to show up before checking there is none.
        try await Task.sleep(nanoseconds: 300_000_000)
        let recorded = Self.sink.exchanges.dropFirst(before)
        XCTAssertEqual(recorded.count, 1, "recorded once by the network audit")
        XCTAssertEqual(recorded.first?.url.path, path)
        XCTAssertEqual(recorded.first?.statusCode, 200)
    }

    private func waitForExchanges(count: Int) async throws {
        for _ in 0..<50 where Self.sink.exchanges.count < count {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }
}

// MARK: - Loopback server

/// A one-shot-per-connection HTTP/1.1 server on 127.0.0.1 (no internet).
/// Answers every request with `200 "ok <path>"` and keeps the raw requests.
private final class LoopbackHTTPServer: @unchecked Sendable {

    private let listener: NWListener
    private let queue = DispatchQueue(label: "StackAuditCaptureChainTests.server")
    private let lock = NSLock()
    private var received: [String] = []
    private(set) var port: UInt16 = 0

    private init(listener: NWListener) {
        self.listener = listener
    }

    static func start() async throws -> LoopbackHTTPServer {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let server = LoopbackHTTPServer(listener: try NWListener(using: parameters))
        try await server.run()
        return server
    }

    func url(path: String) -> URL {
        URL(string: "http://127.0.0.1:\(port)\(path)")!
    }

    func requests(forPath path: String) -> [String] {
        lock.lock(); defer { lock.unlock() }
        return received.filter { $0.hasPrefix("GET \(path) ") || $0.hasPrefix("POST \(path) ") }
    }

    func stop() {
        listener.cancel()
    }

    private func run() async throws {
        listener.newConnectionHandler = { [weak self] connection in
            self?.serve(connection)
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            // State updates arrive on the serial `queue`: no lock needed.
            final class Once: @unchecked Sendable { var done = false }
            let once = Once()
            listener.stateUpdateHandler = { [weak self] state in
                guard !once.done else { return }
                switch state {
                case .ready:
                    once.done = true
                    self?.port = self?.listener.port?.rawValue ?? 0
                    continuation.resume()
                case .failed(let error):
                    once.done = true
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(on: connection, buffer: Data())
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let request = Self.completeRequest(buffer) {
                self.lock.lock(); self.received.append(request); self.lock.unlock()
                let path = request.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
                let body = "ok \(path)"
                let response = "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
            } else if isComplete || error != nil {
                connection.cancel()
            } else {
                self.receive(on: connection, buffer: buffer)
            }
        }
    }

    /// The raw request once its headers and `Content-Length` body are in.
    private static func completeRequest(_ buffer: Data) -> String? {
        let text = String(decoding: buffer, as: UTF8.self)
        guard let headerEnd = text.range(of: "\r\n\r\n") else { return nil }
        let headers = text[..<headerEnd.lowerBound].lowercased()
        let length = headers.split(separator: "\r\n")
            .first { $0.hasPrefix("content-length:") }
            .flatMap { Int($0.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) } ?? 0
        let bodyBytes = buffer.count - text[..<headerEnd.upperBound].utf8.count
        return bodyBytes >= length ? text : nil
    }
}
#endif
