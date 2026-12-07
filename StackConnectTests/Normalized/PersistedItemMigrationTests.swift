import XCTest
import SwiftData
@testable import StackConnect

/// The `accountId` / `schemaVersion` columns were added to `PersistedItem`
/// without a `VersionedSchema`: an on-disk store written by the previous
/// release (old shape) must open with the new model, keep its rows readable
/// and accept the new record writes.
final class PersistedItemMigrationTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("PersistedItemMigration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        directory = nil
        try super.tearDownWithError()
    }

    func testAStoreWrittenWithTheOldShapeOpensAndReadsWithTheNewModel() async throws {
        let url = directory.appendingPathComponent("default.store")
        let account = AccountModel(name: "Legacy", providerType: .apple)
        let payload = try JSONEncoder().encode(account)

        // The previous release: rows without `accountId` / `schemaVersion`.
        do {
            let schema = Schema(versionedSchema: PersistedItemSchemaV1.self)
            let old = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
            let context = ModelContext(old)
            context.insert(PersistedItemSchemaV1.PersistedItem(typeName: "AccountModel", identifier: account.id, payload: payload))
            context.insert(PersistedItemSchemaV1.PersistedItem(typeName: "SyncMetadata", identifier: "sync.x", payload: Data("{}".utf8)))
            try context.save()
        }

        // This release opens the same file with the new model.
        let container = try ModelContainer(for: PersistedItem.self, configurations: ModelConfiguration(url: url))
        let storage = SwiftDataStorable(modelContainer: container)

        let read = try await storage.fetch(AccountModel.self, id: account.id)
        XCTAssertEqual(read?.id, account.id, "Existing rows stay readable")
        XCTAssertEqual(read?.name, "Legacy")
        let accounts = try await storage.fetchAll(AccountModel.self)
        XCTAssertEqual(accounts.count, 1)

        // Old rows have no account column: never touched by the record calls.
        try await storage.deleteAllRecords(accountId: account.id)
        let stillThere = try await storage.fetch(AccountModel.self, id: account.id)
        XCTAssertNotNil(stillThere)

        // And the new columns work on the migrated store.
        try await storage.saveRecords(
            [PersistedRecord(identifier: "r1", payload: Data("{}".utf8), accountId: account.id, schemaVersion: 1)],
            typeName: "stores.app"
        )
        let rows = try await storage.fetchRecords(typeName: "stores.app", accountId: account.id)
        XCTAssertEqual(rows.map(\.identifier), ["r1"])
        XCTAssertEqual(rows.first?.schemaVersion, 1)
    }
}

/// `PersistedItem` as the previous release shipped it (no `accountId`, no
/// `schemaVersion`). Test-only: the app's container has no `VersionedSchema`.
enum PersistedItemSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] { [PersistedItem.self] }

    @Model
    final class PersistedItem {
        var typeName: String
        var identifier: String
        var payload: Data
        var createdAt: Date
        var updatedAt: Date

        init(typeName: String, identifier: String, payload: Data, createdAt: Date = .now, updatedAt: Date = .now) {
            self.typeName = typeName
            self.identifier = identifier
            self.payload = payload
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }
    }
}
