import XCTest
@testable import StackConnect

/// Deleting an account drops every row tagged with it (also record types the
/// registry doesn't know), and a sync that outlives its account leaves no
/// orphan row.
@MainActor
final class DeletedAccountTests: XCTestCase {

    private typealias S = StoresFixtures

    private var storage: MockPersistentStorable!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
    }

    override func tearDown() async throws {
        storage = nil
        try await super.tearDown()
    }

    func testCascadeDeleteDropsRecordTypesMissingFromTheRegistry() async throws {
        let account = AccountModel(name: "Deleted", providerType: .apple)
        let kept = AccountModel(name: "Kept", providerType: .apple)
        try await storage.save(account, id: account.id)
        try await storage.save(kept, id: kept.id)
        for owner in [account.id, kept.id] {
            try await storage.saveRecords(
                [PersistedRecord(identifier: "\(owner).x", payload: Data("{}".utf8), accountId: owner, schemaVersion: 1)],
                typeName: "stores.future_type"
            )
        }

        try await AccountCascadeDeleter.delete(account, storage: storage, keychain: MockKeyStorable())

        let rows = await storage.allRecords(typeName: "stores.future_type")
        XCTAssertEqual(rows.map(\.accountId), [kept.id])
    }

    func testStoresBlobsOfADeletedAccountAreDropped() async throws {
        let app = S.app("1")
        let admits = await StoresBlobGate.admits(typeName: StoreApp.storageKey, json: S.json(app), storage: storage)
        XCTAssertFalse(admits, "No AccountModel: the account was deleted mid-sync")

        try await storage.save(S.account(), id: S.accountId)
        let admitsLive = await StoresBlobGate.admits(typeName: StoreApp.storageKey, json: S.json(app), storage: storage)
        XCTAssertTrue(admitsLive)
    }

    func testStoresSyncOfAnAccountDeletedMidRunLeavesNoRow() async throws {
        // The core writes a record, then the account is deleted before the
        // run ends (the record was written before the cascade ran).
        let account = S.account()
        try await NormalizedStore(storage: storage).replace([S.app("1")], for: account.id)
        let sync = CoreStoresSync(account: account, connection: NoopStoresConnection(), storage: storage)

        try await sync.syncApps()

        let apps = try await NormalizedStore(storage: storage).fetchAll(StoreApp.self, accountId: account.id)
        XCTAssertTrue(apps.isEmpty)
    }

    func testGrowthSyncOfADeletedAccountWritesNothing() async throws {
        let adapter = MockGrowthAdapter()
        let project = GrowthFixtures.project("alpha")
        adapter.projectsResult = .success([project])
        adapter.documents = [project.id: .success(GrowthFixtures.document(project: project))]
        let account = GrowthFixtures.account()

        _ = await GrowthAccountSync(account: account, adapter: adapter, options: GrowthSyncOptions(), storage: storage, mode: .full).run()

        let projects = try await NormalizedStore(storage: storage).fetchAll(GrowthProject.self, accountId: account.id)
        let flags = try await NormalizedStore(storage: storage).fetchAll(GrowthFlag.self, accountId: account.id)
        XCTAssertTrue(projects.isEmpty)
        XCTAssertTrue(flags.isEmpty)
    }
}
