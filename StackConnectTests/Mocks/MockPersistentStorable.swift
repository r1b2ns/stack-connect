import Foundation
@testable import StackConnect

actor MockPersistentStorable: PersistentStorable, PersistentStoreWiping {

    /// Error thrown by operations configured through the failure-injection API.
    struct InjectedFailure: Error {}

    private var store: [String: [String: Data]] = [:]
    /// Account-scoped rows (`saveRecords` & co.).
    private var recordTable = InMemoryRecordTable()
    private(set) var fetchAllCallCount: [String: Int] = [:]
    /// Successful `save` calls per stored type name (`String(describing: T.self)`).
    private(set) var saveCallCount: [String: Int] = [:]
    private var failingFetchAllTypes: Set<String> = []
    private var failingDeletes: Set<String> = []
    private var failingSaveTypes: Set<String> = []

    // MARK: - Failure injection

    /// Makes every subsequent `fetchAll` of `type` throw `InjectedFailure`.
    func failFetchAll<T>(_ type: T.Type) {
        failingFetchAllTypes.insert(String(describing: T.self))
    }

    /// Makes every subsequent `save` of `type` throw `InjectedFailure`.
    func failSave<T>(_ type: T.Type) {
        failingSaveTypes.insert(String(describing: T.self))
    }

    /// Makes every subsequent `delete` of the `type` item stored under `id`
    /// throw `InjectedFailure` (the item stays stored).
    func failDelete<T>(_ type: T.Type, id: String) {
        failingDeletes.insert(Self.deleteKey(typeName: String(describing: T.self), id: id))
    }

    private static func deleteKey(typeName: String, id: String) -> String {
        "\(typeName)|\(id)"
    }

    // MARK: - PersistentStorable

    func save<T: Codable>(_ item: T, id: String) throws {
        let typeName = String(describing: T.self)
        if failingSaveTypes.contains(typeName) { throw InjectedFailure() }
        guard let data = try? JSONEncoder().encode(item) else {
            throw PersistentStorableError.encodingFailed
        }
        if store[typeName] == nil {
            store[typeName] = [:]
        }
        store[typeName]?[id] = data
        saveCallCount[typeName, default: 0] += 1
    }

    func fetch<T: Codable>(_ type: T.Type, id: String) throws -> T? {
        let typeName = String(describing: T.self)
        guard let data = store[typeName]?[id] else { return nil }
        return try JSONDecoder().decode(T.self, from: data)
    }

    func fetchAll<T: Codable>(_ type: T.Type) throws -> [T] {
        let typeName = String(describing: T.self)
        fetchAllCallCount[typeName, default: 0] += 1
        if failingFetchAllTypes.contains(typeName) { throw InjectedFailure() }
        guard let entries = store[typeName] else { return [] }
        return entries.values.compactMap { data in
            try? JSONDecoder().decode(T.self, from: data)
        }
    }

    func delete<T: Codable>(_ type: T.Type, id: String) throws {
        let typeName = String(describing: T.self)
        if failingDeletes.contains(Self.deleteKey(typeName: typeName, id: id)) { throw InjectedFailure() }
        store[typeName]?.removeValue(forKey: id)
    }

    func deleteAll<T: Codable>(_ type: T.Type) throws {
        let typeName = String(describing: T.self)
        store.removeValue(forKey: typeName)
    }

    // MARK: - Account-scoped records

    /// Record types (`typeName`) whose `saveRecords` throws.
    private var failingRecordSaves: Set<String> = []

    func failSaveRecords(typeName: String) {
        failingRecordSaves.insert(typeName)
    }

    func saveRecords(_ records: [PersistedRecord], typeName: String) throws {
        if failingRecordSaves.contains(typeName) { throw InjectedFailure() }
        recordTable.save(records, typeName: typeName)
    }

    func fetchRecords(typeName: String, accountId: String) throws -> [PersistedRecord] {
        recordTable.fetch(typeName: typeName, accountId: accountId)
    }

    func fetchRecord(typeName: String, id: String) throws -> PersistedRecord? {
        recordTable.fetch(typeName: typeName, id: id)
    }

    func deleteRecords(typeName: String, accountId: String, exceptIds: Set<String>) throws {
        recordTable.delete(typeName: typeName, accountId: accountId, exceptIds: exceptIds)
    }

    func deleteRecords(typeName: String, ids: Set<String>) throws {
        recordTable.delete(typeName: typeName, ids: ids)
    }

    func deleteAllRecords(accountId: String) throws {
        recordTable.deleteAll(accountId: accountId)
    }

    // MARK: - Wipe

    /// Makes `deleteEverything` throw `InjectedFailure` (nothing is deleted).
    private var failsDeleteEverything = false

    func failDeleteEverything() {
        failsDeleteEverything = true
    }

    func deleteEverything() throws {
        if failsDeleteEverything { throw InjectedFailure() }
        store = [:]
        recordTable = InMemoryRecordTable()
    }

    /// Test helper: how many rows are stored, every type and account-scoped
    /// record included.
    func totalRowCount(recordTypes: [String]) -> Int {
        store.values.reduce(0) { $0 + $1.count } + recordTypes.reduce(0) { $0 + recordTable.all(typeName: $1).count }
    }

    /// Test helper: every account-scoped row of `typeName`, whatever its account.
    func allRecords(typeName: String) -> [PersistedRecord] {
        recordTable.all(typeName: typeName)
    }
}
