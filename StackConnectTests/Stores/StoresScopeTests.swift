import XCTest
@testable import StackConnect

/// The account's per-app scope on the Stores records: what the core's blobs
/// may store, what the screens read, and the cleanup of per-app records whose
/// app left.
final class StoresScopeTests: XCTestCase {

    private typealias F = StoresFixtures

    private func blobStore(_ storage: MockPersistentStorable) -> SwiftDataBlobStore {
        SwiftDataBlobStore(storage: storage)
    }

    /// `SwiftDataBlobStore` blocks its caller (the core's thread): never call
    /// it from the main thread in tests.
    @discardableResult
    private func onBackground<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { (continuation: CheckedContinuation<T, Never>) in
            DispatchQueue.global().async {
                continuation.resume(returning: body())
            }
        }
    }

    // MARK: - Blob gate

    func testScopedAccountNeverStoresAnExcludedApp() async throws {
        let storage = MockPersistentStorable()
        try await storage.save(F.account(bundles: ["com.acme.kept"]), id: F.accountId)
        let store = blobStore(storage)
        let kept = F.json(F.app("1", identifier: "com.acme.kept"))
        let excluded = F.json(F.app("2", identifier: "com.acme.other"))

        await onBackground {
            store.save(typeName: StoreApp.storageKey, id: "\(F.accountId).1", json: kept)
            store.save(typeName: StoreApp.storageKey, id: "\(F.accountId).2", json: excluded)
        }

        let apps = try await NormalizedStore(storage: storage).fetchAll(StoreApp.self, accountId: F.accountId)
        XCTAssertEqual(apps.map(\.origin.externalId), ["1"])
    }

    func testPerAppRecordsOfAnExcludedAppAreDropped() async throws {
        let storage = MockPersistentStorable()
        try await storage.save(F.account(bundles: ["com.acme.1"]), id: F.accountId)
        try await NormalizedStore(storage: storage).replace([F.app("1")], for: F.accountId)
        let store = blobStore(storage)
        let keptRelease = F.json(F.release("v1", app: "1"))
        let droppedRelease = F.json(F.release("v2", app: "2"))

        await onBackground {
            store.save(typeName: StoreRelease.storageKey, id: "\(F.accountId).v1", json: keptRelease)
            store.save(typeName: StoreRelease.storageKey, id: "\(F.accountId).v2", json: droppedRelease)
        }

        let releases = try await NormalizedStore(storage: storage).fetchAll(StoreRelease.self, accountId: F.accountId)
        XCTAssertEqual(releases.map(\.appExternalId), ["1"])
    }

    func testUnrestrictedAccountStoresEverything() async throws {
        let storage = MockPersistentStorable()
        try await storage.save(F.account(), id: F.accountId)
        let excludedNowhere = F.json(F.release("v2", app: "unknown-app"))

        let admitted = await StoresBlobGate.admits(typeName: StoreRelease.storageKey, json: excludedNowhere, storage: storage)

        XCTAssertTrue(admitted)
    }

    func testARowStoredBeforeTheScopeTightenedIsDeletedOnTheNextBlob() async throws {
        let storage = MockPersistentStorable()
        let app = F.app("2", identifier: "com.acme.other")
        try await NormalizedStore(storage: storage).replace([app], for: F.accountId)
        try await storage.save(F.account(bundles: ["com.acme.kept"]), id: F.accountId)
        let store = blobStore(storage)
        let json = F.json(app)

        await onBackground { store.save(typeName: StoreApp.storageKey, id: app.id, json: json) }

        let apps = try await NormalizedStore(storage: storage).fetchAll(StoreApp.self, accountId: F.accountId)
        XCTAssertTrue(apps.isEmpty)
    }

    func testTeamMembersAreNeverScoped() async throws {
        let storage = MockPersistentStorable()
        try await storage.save(F.account(bundles: ["com.acme.kept"]), id: F.accountId)

        let admitted = await StoresBlobGate.admits(typeName: TeamMember.storageKey, json: F.json(F.member("dev")), storage: storage)

        XCTAssertTrue(admitted)
    }

    // MARK: - Core pruning port

    func testFetchAllAndDeleteServeTheCorePruning() async throws {
        let storage = MockPersistentStorable()
        let other = "OTHER-ACCOUNT"
        try await storage.save(F.account(), id: F.accountId)
        try await storage.save(F.account(id: other), id: other)
        try await NormalizedStore(storage: storage).replace([F.app("1")], for: F.accountId)
        try await NormalizedStore(storage: storage).replace([F.app("9", accountId: other)], for: other)
        let store = blobStore(storage)

        let blobs = await onBackground { store.fetchAll(typeName: StoreApp.storageKey) }
        XCTAssertEqual(blobs.count, 2, "Every account's blobs: the core filters by origin.accountId")

        await onBackground { store.delete(typeName: StoreApp.storageKey, id: "\(F.accountId).1") }
        let fetched = await onBackground { store.fetch(typeName: StoreApp.storageKey, id: "\(other).9") }

        let remaining = try await NormalizedStore(storage: storage).fetchAll(StoreApp.self, accountId: F.accountId)
        XCTAssertTrue(remaining.isEmpty)
        XCTAssertNotNil(fetched)
    }

    // MARK: - Repository

    func testRepositoryAppsApplyTheScope() async throws {
        let storage = MockPersistentStorable()
        try await NormalizedStore(storage: storage).replace([F.app("1", identifier: "com.a"), F.app("2", identifier: "com.b")], for: F.accountId)

        let apps = try await StoresRepository(storage: storage).apps(account: F.account(bundles: ["com.b"]))

        XCTAssertEqual(apps.map(\.identifier), ["com.b"])
    }

    func testPruneOrphansDropsPerAppRecordsOfAppsThatLeft() async throws {
        let storage = MockPersistentStorable()
        let store = NormalizedStore(storage: storage)
        try await store.replace([F.app("1", identifier: "com.a"), F.app("2", identifier: "com.b")], for: F.accountId)
        try await store.replace([F.release("v1", app: "1"), F.release("v2", app: "2"), F.release("v3", app: "gone")], for: F.accountId)

        try await StoresRepository(storage: storage).pruneOrphans(account: F.account(bundles: ["com.a"]))

        let apps = try await store.fetchAll(StoreApp.self, accountId: F.accountId)
        XCTAssertEqual(apps.map(\.origin.externalId), ["1"])
        let releases = try await store.fetchAll(StoreRelease.self, accountId: F.accountId)
        XCTAssertEqual(releases.map(\.appExternalId), ["1"])
    }

    func testScopeRules() {
        let scope = StoresScope(account: F.account(bundles: ["com.a"]))
        XCTAssertTrue(scope.allows(F.app("1", identifier: "com.a")))
        XCTAssertFalse(scope.allows(F.app("2", identifier: "com.b")))
        XCTAssertFalse(scope.allows(F.app("1", identifier: "com.a", accountId: "other")), "Another account's app")
        XCTAssertFalse(StoresScope(account: F.account(bundles: [])).isRestricted, "Empty scope: every app")
    }
}
