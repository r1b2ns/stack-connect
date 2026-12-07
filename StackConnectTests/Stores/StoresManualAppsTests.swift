import XCTest
import StackCoreRust
@testable import StackConnect

/// Google Play apps added by package name are never stored as a `StoreApp`
/// (the store's app list doesn't return them): their per-app records must
/// survive the app sync's pruning and pass a restricted account's blob gate.
final class StoresManualAppsTests: XCTestCase {

    private typealias F = StoresFixtures

    private var storage: MockPersistentStorable!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
    }

    override func tearDown() async throws {
        storage = nil
        try await super.tearDown()
    }

    private func seedPlayAccount(bundles: [String]? = nil, manual: [String]) async throws -> AccountModel {
        let account = F.account(provider: .googlePlay, bundles: bundles, developerId: "123")
        try await storage.save(account, id: account.id)
        let items = manual.map { GooglePlayAppItem(id: $0, packageName: $0, title: nil, isManuallyAdded: true) }
        try await storage.save(items, id: GooglePlayAppItem.cacheKey(accountId: account.id))
        return account
    }

    // MARK: - Pruning

    func testManualAppReleasesSurviveTheAppsSync() async throws {
        let account = try await seedPlayAccount(manual: ["com.manual"])
        let store = NormalizedStore(storage: storage)
        try await store.replace([F.app("com.listed", identifier: "com.listed", provider: .googlePlay)], for: account.id)
        try await store.replace([
            F.release("r-manual", app: "com.manual", provider: .googlePlay),
            F.release("r-listed", app: "com.listed", provider: .googlePlay),
            F.release("r-gone", app: "com.gone", provider: .googlePlay)
        ], for: account.id)
        let sync = CoreStoresSync(account: account, connection: NoopStoresConnection(), storage: storage)

        try await sync.syncApps()

        let releases = try await store.fetchAll(StoreRelease.self, accountId: account.id)
        XCTAssertEqual(Set(releases.map(\.appExternalId)), ["com.manual", "com.listed"],
                       "A manually added app keeps its releases; an app that left loses them")
    }

    func testRemovedManualAppLosesItsRecordsOnTheNextPrune() async throws {
        let account = try await seedPlayAccount(manual: [])
        try await NormalizedStore(storage: storage).replace([F.release("r-manual", app: "com.manual", provider: .googlePlay)], for: account.id)

        try await StoresRepository(storage: storage).pruneOrphans(account: account)

        let releases = try await NormalizedStore(storage: storage).fetchAll(StoreRelease.self, accountId: account.id)
        XCTAssertTrue(releases.isEmpty)
    }

    // MARK: - Restricted scope gate

    func testRestrictedGateAdmitsTheRecordsOfAManualAppInScope() async throws {
        _ = try await seedPlayAccount(bundles: ["com.manual"], manual: ["com.manual", "com.outside"])
        let inScope = F.json(F.release("r-1", app: "com.manual", provider: .googlePlay))
        let outOfScope = F.json(F.release("r-2", app: "com.outside", provider: .googlePlay))
        let unknown = F.json(F.release("r-3", app: "com.unknown", provider: .googlePlay))

        let admitsInScope = await StoresBlobGate.admits(typeName: StoreRelease.storageKey, json: inScope, storage: storage)
        let admitsOutOfScope = await StoresBlobGate.admits(typeName: StoreRelease.storageKey, json: outOfScope, storage: storage)
        let admitsUnknown = await StoresBlobGate.admits(typeName: StoreRelease.storageKey, json: unknown, storage: storage)

        XCTAssertTrue(admitsInScope, "A manual app the scope allows gets its per-app records")
        XCTAssertFalse(admitsOutOfScope, "Never outside the account's scope")
        XCTAssertFalse(admitsUnknown, "Neither stored nor added by hand")
    }
}

/// `StoresCoreConnecting` that never calls the core (the run writes nothing).
final class NoopStoresConnection: StoresCoreConnecting, @unchecked Sendable {
    func runStoresSync(
        accountId: String,
        store: BlobStore,
        _ body: @Sendable (StackCoreRust.SyncService) async throws -> Void
    ) async throws {}
}
