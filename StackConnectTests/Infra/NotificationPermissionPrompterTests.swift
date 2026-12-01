import UserNotifications
import XCTest
@testable import StackConnect

/// Regression tests for plan item A6: the notification permission prompt is
/// no longer shown at launch to every user, only once they have ≥1 account
/// and the permission is still `.notDetermined`.
@MainActor
final class NotificationPermissionPrompterTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var authorization: StubAuthorizationCenter!
    private var permission: SpyPermissionRequester!
    private var center: NotificationCenter!
    private var sut: NotificationPermissionPrompter!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        authorization = StubAuthorizationCenter(status: .notDetermined)
        permission = SpyPermissionRequester(authorization: authorization)
        // A private center: the app-wide `.default` is never observed in tests.
        center = NotificationCenter()
        sut = NotificationPermissionPrompter(
            storage: storage,
            authorization: authorization,
            permission: permission,
            notificationCenter: center,
            delay: .zero
        )
    }

    override func tearDown() async throws {
        sut = nil
        center = nil
        permission = nil
        authorization = nil
        storage = nil
        try await super.tearDown()
    }

    private func saveAccount(_ provider: ProviderType = .apple) async throws {
        let account = AccountModel(name: "Account", providerType: provider)
        try await storage.save(account, id: account.id)
    }

    /// Posts `accountsDidChange` and waits for the evaluation it schedules
    /// (the observer hops to the main actor first).
    private func postAccountsChangeAndWait(expectedRequests: Int) async {
        AccountsChange.post(center: center)
        for _ in 0..<50 where permission.requestCount < expectedRequests {
            await Task.yield()
            await sut.pendingEvaluation?.value
        }
        await sut.pendingEvaluation?.value
    }

    // MARK: - Launch

    func testLaunchWithZeroAccountsNeverPrompts() async {
        sut.start()
        await sut.pendingEvaluation?.value

        XCTAssertEqual(permission.requestCount, 0)
    }

    func testLaunchWithExistingAccountsAndNotDeterminedPrompts() async throws {
        try await saveAccount()

        sut.start()
        await sut.pendingEvaluation?.value

        XCTAssertEqual(permission.requestCount, 1)
        XCTAssertEqual(permission.lastOptions, [.alert, .sound, .badge])
    }

    // MARK: - First account

    func testPromptsAfterFirstAccountWhenNotDetermined() async throws {
        sut.start()
        await sut.pendingEvaluation?.value
        XCTAssertEqual(permission.requestCount, 0)

        try await saveAccount(.googlePlay)
        await postAccountsChangeAndWait(expectedRequests: 1)

        XCTAssertEqual(permission.requestCount, 1)
    }

    func testAccountsChangeWithZeroAccountsDoesNotPrompt() async {
        sut.start()
        await sut.pendingEvaluation?.value

        // e.g. the last account was deleted.
        await postAccountsChangeAndWait(expectedRequests: 1)

        XCTAssertEqual(permission.requestCount, 0)
    }

    // MARK: - Already answered

    func testAlreadyAuthorizedNeverPrompts() async throws {
        authorization.status = .authorized
        try await saveAccount()

        sut.start()
        await sut.pendingEvaluation?.value
        await postAccountsChangeAndWait(expectedRequests: 1)

        XCTAssertEqual(permission.requestCount, 0)
    }

    func testAlreadyDeniedNeverPrompts() async throws {
        authorization.status = .denied
        try await saveAccount()

        sut.start()
        await sut.pendingEvaluation?.value
        await postAccountsChangeAndWait(expectedRequests: 1)

        XCTAssertEqual(permission.requestCount, 0)
    }

    // MARK: - Once

    func testPromptsOnlyOnceAcrossLaterAccountChanges() async throws {
        try await saveAccount()
        sut.start()
        await sut.pendingEvaluation?.value
        XCTAssertEqual(permission.requestCount, 1)

        try await saveAccount(.firebase)
        await postAccountsChangeAndWait(expectedRequests: 2)

        XCTAssertEqual(permission.requestCount, 1)
    }

    func testPromptsOnlyOnceEvenIfStatusStaysNotDetermined() async throws {
        // The user hasn't answered the alert yet when the next change arrives.
        permission.answersPrompt = false
        try await saveAccount()

        let first = await sut.evaluate()
        let second = await sut.evaluate()

        XCTAssertTrue(first)
        XCTAssertFalse(second)
        XCTAssertEqual(permission.requestCount, 1)
    }

    func testUnreadableAccountsDoNotPrompt() async {
        await storage.failFetchAll(AccountModel.self)

        let requested = await sut.evaluate()

        XCTAssertFalse(requested)
        XCTAssertEqual(permission.requestCount, 0)
    }
}

// MARK: - Test doubles

/// `@unchecked Sendable`: state is guarded by `lock`.
private final class StubAuthorizationCenter: NotificationAuthorizationCenter, @unchecked Sendable {
    private let lock = NSLock()
    private var _status: UNAuthorizationStatus

    var status: UNAuthorizationStatus {
        get { lock.withLock { _status } }
        set { lock.withLock { _status = newValue } }
    }

    init(status: UNAuthorizationStatus) {
        self._status = status
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        status
    }

    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool {
        status = .authorized
        return true
    }
}

/// Records each prompt; by default answers it ("Allow"), moving the stub
/// center out of `.notDetermined` as the real service would.
@MainActor
private final class SpyPermissionRequester: NotificationPermissionRequesting {
    private let authorization: StubAuthorizationCenter
    private(set) var requestCount = 0
    private(set) var lastOptions: UNAuthorizationOptions?
    var answersPrompt = true

    init(authorization: StubAuthorizationCenter) {
        self.authorization = authorization
    }

    func requestAuthorization(options: UNAuthorizationOptions) async -> Bool {
        requestCount += 1
        lastOptions = options
        if answersPrompt { authorization.status = .authorized }
        return answersPrompt
    }
}
