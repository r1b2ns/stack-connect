import XCTest
import SwiftData
@testable import StackConnect

/// The `accountId` / `schemaVersion` columns of `PersistedItem` and the record
/// methods of `SwiftDataStorable`, on a real in-memory SwiftData container.
final class PersistedRecordStorageTests: XCTestCase {

    private var container: ModelContainer!
    private var sut: SwiftDataStorable!

    override func setUp() async throws {
        try await super.setUp()
        container = try ModelContainer(for: PersistedItem.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        sut = SwiftDataStorable(modelContainer: container)
    }

    override func tearDown() async throws {
        sut = nil
        container = nil
        try await super.tearDown()
    }

    private func row(_ id: String, account: String?, version: Int? = 1, payload: String = "{}") -> PersistedRecord {
        PersistedRecord(identifier: id, payload: Data(payload.utf8), accountId: account, schemaVersion: version)
    }

    @MainActor
    private func allItems() throws -> [PersistedItem] {
        try container.mainContext.fetch(FetchDescriptor<PersistedItem>())
    }

    // MARK: - Columns

    func testNewColumnsDefaultToNil() {
        let item = PersistedItem(typeName: "AccountModel", identifier: "1", payload: Data())
        XCTAssertNil(item.accountId)
        XCTAssertNil(item.schemaVersion)
    }

    @MainActor
    func testLegacySaveLeavesTheColumnsEmpty() async throws {
        let account = AccountModel(name: "Legacy", providerType: .apple)
        try await sut.save(account, id: account.id)

        let items = try allItems()
        XCTAssertEqual(items.count, 1)
        XCTAssertNil(items.first?.accountId)
        XCTAssertNil(items.first?.schemaVersion)
    }

    @MainActor
    func testSaveRecordsWritesAndUpdatesTheColumns() async throws {
        try await sut.saveRecords([row("x.1", account: "x", version: 1, payload: "{\"v\":1}")], typeName: "growth.flag")
        try await sut.saveRecords([row("x.1", account: "x", version: 2, payload: "{\"v\":2}")], typeName: "growth.flag")

        let items = try allItems()
        XCTAssertEqual(items.count, 1, "Upsert by type name + identifier")
        XCTAssertEqual(items.first?.accountId, "x")
        XCTAssertEqual(items.first?.schemaVersion, 2)
        let fetched = try await sut.fetchRecord(typeName: "growth.flag", id: "x.1")
        XCTAssertEqual(fetched, row("x.1", account: "x", version: 2, payload: "{\"v\":2}"))
    }

    // MARK: - Predicates

    func testFetchRecordsFiltersByTypeAndAccount() async throws {
        try await sut.saveRecords([row("x.1", account: "x"), row("x.2", account: "x"), row("y.1", account: "y")], typeName: "growth.flag")
        try await sut.saveRecords([row("x.p", account: "x")], typeName: "growth.project")

        let rows = try await sut.fetchRecords(typeName: "growth.flag", accountId: "x")
        XCTAssertEqual(Set(rows.map(\.identifier)), ["x.1", "x.2"])
    }

    func testDeleteRecordsExceptKeepsTheGivenIdsAndOtherAccounts() async throws {
        try await sut.saveRecords([row("x.1", account: "x"), row("x.2", account: "x"), row("y.1", account: "y")], typeName: "growth.flag")

        try await sut.deleteRecords(typeName: "growth.flag", accountId: "x", exceptIds: ["x.2"])

        let x = try await sut.fetchRecords(typeName: "growth.flag", accountId: "x")
        let y = try await sut.fetchRecords(typeName: "growth.flag", accountId: "y")
        XCTAssertEqual(x.map(\.identifier), ["x.2"])
        XCTAssertEqual(y.map(\.identifier), ["y.1"])
    }

    func testDeleteRecordsByIds() async throws {
        try await sut.saveRecords([row("x.1", account: "x"), row("x.2", account: "x")], typeName: "growth.flag")

        try await sut.deleteRecords(typeName: "growth.flag", ids: ["x.1"])

        let rows = try await sut.fetchRecords(typeName: "growth.flag", accountId: "x")
        XCTAssertEqual(rows.map(\.identifier), ["x.2"])
    }

    @MainActor
    func testDeleteAllRecordsOfAnAccountLeavesLegacyRowsAndOtherAccounts() async throws {
        let account = AccountModel(name: "Legacy", providerType: .apple)
        try await sut.save(account, id: account.id)
        try await sut.saveRecords([row("x.1", account: "x"), row("y.1", account: "y")], typeName: "growth.flag")
        try await sut.saveRecords([row("growth.flag|x.1", account: "x", version: nil)], typeName: RecordAnnotation.storageTypeName)

        try await sut.deleteAllRecords(accountId: "x")

        let remaining = try allItems().map(\.identifier).sorted()
        XCTAssertEqual(remaining, [account.id, "y.1"].sorted())
    }

    // MARK: - NormalizedStore on SwiftData

    func testNormalizedStoreRoundTripAndPurgeOnSwiftData() async throws {
        let store = NormalizedStore(storage: sut)
        let flag = NormalizedFixtures.flag(account: "x", key: "one")
        try await store.replace([flag, NormalizedFixtures.flag(account: "x", key: "two")], for: "x")
        try await store.replace([flag], for: "x")

        let flags = try await store.fetchAll(GrowthFlag.self, accountId: "x")
        XCTAssertEqual(flags, [flag])

        try await sut.saveRecords(
            [PersistedRecord(identifier: flag.id, payload: try JSONEncoder().encode(flag), accountId: "x", schemaVersion: 99)],
            typeName: GrowthFlag.storageKey
        )
        let afterSchemaChange = try await store.fetchAll(GrowthFlag.self, accountId: "x")
        XCTAssertTrue(afterSchemaChange.isEmpty)
        let row = try await sut.fetchRecord(typeName: GrowthFlag.storageKey, id: flag.id)
        XCTAssertNil(row, "The stale row is purged")
    }
}
