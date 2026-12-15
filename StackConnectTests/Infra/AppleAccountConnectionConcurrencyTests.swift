import XCTest
import StackCoreRust
@testable import StackConnect

/// Regression test: `AppleAccountConnection` built its cached Rust core
/// provider with no synchronisation, so concurrent fetches (as
/// `AppDetailViewModel.sync()` fires them) could each create a provider and
/// release one while it was still in use, crashing with EXC_BAD_ACCESS. The
/// provider must be built exactly once per connection, however many calls race.
final class AppleAccountConnectionConcurrencyTests: XCTestCase {

    func testRegressionConcurrentFetchesBuildTheCoreProviderOnlyOnce() async throws {
        let factory = CountingCoreProviderFactory()
        let connection = AppleAccountConnection(
            credentials: AppleCredentials(issuerID: "issuer", privateKeyID: "kid", privateKey: "key"),
            connectivity: MockConnectivityProviding(online: true),
            coreProviders: factory
        )

        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<50 {
                group.addTask { _ = try await connection.fetchApps() }
            }
            try await group.waitForAll()
        }

        XCTAssertEqual(factory.connectCalls, 1, "concurrent calls must share one cached core provider")
    }

    func testRegressionDisconnectRebuildsTheCoreProviderOnNextCall() async throws {
        let factory = CountingCoreProviderFactory()
        let connection = AppleAccountConnection(
            credentials: AppleCredentials(issuerID: "issuer", privateKeyID: "kid", privateKey: "key"),
            connectivity: MockConnectivityProviding(online: true),
            coreProviders: factory
        )

        _ = try await connection.fetchApps()
        connection.disconnect()
        _ = try await connection.fetchApps()

        XCTAssertEqual(factory.connectCalls, 2)
    }
}

// MARK: - Doubles

/// Counts `connect` calls (thread-safe) and returns an empty App Store Connect
/// fake. `connect` sleeps briefly to widen the window in which a racing caller
/// would build a second provider without the connection's lock.
private final class CountingCoreProviderFactory: CoreProviderMaking, @unchecked Sendable {

    private let lock = NSLock()
    private var _connectCalls = 0

    var connectCalls: Int { lock.withLock { _connectCalls } }

    func connect(kind: ServiceKind, accountId: String, store: CredentialStore, debugLogger: DebugLogger?) throws -> StackCoreRust.Provider {
        lock.withLock { _connectCalls += 1 }
        Thread.sleep(forTimeInterval: 0.01)
        return FakeCoreProvider(kind: .appStoreConnect)
    }

    func connectWithAccessToken(kind: ServiceKind, accountId: String, tokenProvider: AccessTokenProvider, debugLogger: DebugLogger?) throws -> StackCoreRust.Provider {
        throw StackError.Unsupported(message: "not used")
    }

    func connectWithAppleSession(accountId: String, teamId: UInt64, sessionStore: SessionStore, debugLogger: DebugLogger?) throws -> StackCoreRust.Provider {
        throw StackError.Unsupported(message: "not used")
    }

    func makeSyncService(provider: StackCoreRust.Provider, store: BlobStore, accountId: String) -> StackCoreRust.SyncService {
        fatalError("not used")
    }
}
