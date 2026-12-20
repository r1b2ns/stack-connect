import XCTest
@testable import StackConnect

/// `BackupPushReconnector` (plan `full-backup.md` §5.1): the restored push
/// settings wait for this device's relay identity, then go through the
/// existing push services.
@MainActor
final class BackupPushReconnectorTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var identity: InMemoryPushRelayIdentityStore!
    private var relay: MockPushRelayClient!
    private var subscriptions: MockCIPushSubscriptionService!
    private var sut: BackupPushReconnector!

    private let github = AccountModel(id: "acc-gh", name: "Northwind GH", providerType: .github, authMethod: .accessToken)

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        identity = InMemoryPushRelayIdentityStore()
        relay = MockPushRelayClient()
        subscriptions = MockCIPushSubscriptionService()
        sut = BackupPushReconnector(storage: storage, identity: identity, relay: relay, subscriptions: subscriptions)
    }

    override func tearDown() async throws {
        sut = nil
        subscriptions = nil
        relay = nil
        identity = nil
        storage = nil
        try await super.tearDown()
    }

    private func watched(_ accountId: String) -> BackupWatchedRepositoryDTO {
        BackupWatchedRepositoryDTO(CIPushSubscription(
            accountId: accountId, host: .github, repositoryId: "github:northwind/app", repositoryName: "northwind/app",
            scope: .mine, hookId: "", hookURL: "", enabledAt: Date(timeIntervalSince1970: 1_797_000_000)
        ))
    }

    private func pending() async throws -> BackupPendingPush? {
        try await storage.fetch(BackupPendingPush.self, id: BackupPendingPush.storageId)
    }

    func testNothingPending() async {
        let outcome = await sut.reconnect()
        XCTAssertEqual(outcome, .nothingPending)
    }

    func testEverythingWaitsWithoutARelayIdentity() async throws {
        try await storage.save(github, id: github.id)
        await sut.save(BackupPendingPush(alertCategories: ["star": false], watchedRepositories: [watched(github.id)]))

        let outcome = await sut.reconnect()

        XCTAssertEqual(outcome, .waitingForIdentity)
        XCTAssertTrue(relay.preferenceChanges.isEmpty)
        XCTAssertTrue(subscriptions.enableCalls.isEmpty)
        let stored = try await pending()
        XCTAssertEqual(stored?.watchedRepositories.count, 1)
    }

    func testSendsTheCategoriesAndFollowsTheRepositories() async throws {
        identity.identity = .fixture
        try await storage.save(github, id: github.id)
        await sut.save(BackupPendingPush(alertCategories: ["star": false], watchedRepositories: [watched(github.id)]))

        let outcome = await sut.reconnect()

        XCTAssertEqual(outcome, .reconnected(remaining: 0))
        XCTAssertEqual(relay.preferenceChanges.last?[.star], false)
        XCTAssertEqual(subscriptions.appliedPreferences.count, 1)
        XCTAssertEqual(subscriptions.enableCalls.map(\.scope), [.mine])
        let stored = try await pending()
        XCTAssertNil(stored, "nothing left waiting")
    }

    func testAFailingRepositoryKeepsWaiting() async throws {
        identity.identity = .fixture
        try await storage.save(github, id: github.id)
        subscriptions.enableError = .missingCredentials
        await sut.save(BackupPendingPush(alertCategories: nil, watchedRepositories: [watched(github.id)]))

        let outcome = await sut.reconnect()

        XCTAssertEqual(outcome, .reconnected(remaining: 1))
        let stored = try await pending()
        XCTAssertEqual(stored?.watchedRepositories.map(\.accountId), [github.id])
    }

    func testARepositoryOfAGoneAccountIsDropped() async throws {
        identity.identity = .fixture
        await sut.save(BackupPendingPush(alertCategories: nil, watchedRepositories: [watched("acc-gone")]))

        let outcome = await sut.reconnect()

        XCTAssertEqual(outcome, .reconnected(remaining: 0))
        XCTAssertTrue(subscriptions.enableCalls.isEmpty)
    }

    func testSavesMergeWithWhatWaits() async throws {
        await sut.save(BackupPendingPush(alertCategories: ["star": true], watchedRepositories: [watched(github.id)]))
        await sut.save(BackupPendingPush(alertCategories: nil, watchedRepositories: [watched(github.id), watched("acc-other")]))

        let stored = try await pending()
        XCTAssertEqual(stored?.alertCategories, ["star": true])
        XCTAssertEqual(stored?.watchedRepositories.map(\.accountId), [github.id, "acc-other"])
    }
}
