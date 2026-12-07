import Foundation
@testable import StackConnect

/// In-memory stand-in for the account-scoped record rows of `SwiftDataStorable`
/// (`saveRecords` & co.). Shared by the test `PersistentStorable` doubles so
/// each one only forwards to it.
struct InMemoryRecordTable {

    private var rows: [String: [String: PersistedRecord]] = [:]

    mutating func save(_ records: [PersistedRecord], typeName: String) {
        for record in records {
            rows[typeName, default: [:]][record.identifier] = record
        }
    }

    func fetch(typeName: String, accountId: String) -> [PersistedRecord] {
        (rows[typeName] ?? [:]).values.filter { $0.accountId == accountId }
    }

    func fetch(typeName: String, id: String) -> PersistedRecord? {
        rows[typeName]?[id]
    }

    mutating func delete(typeName: String, accountId: String, exceptIds: Set<String>) {
        rows[typeName] = rows[typeName]?.filter { _, record in
            record.accountId != accountId || exceptIds.contains(record.identifier)
        }
    }

    mutating func delete(typeName: String, ids: Set<String>) {
        for id in ids {
            rows[typeName]?.removeValue(forKey: id)
        }
    }

    mutating func deleteAll(accountId: String) {
        for typeName in rows.keys {
            rows[typeName] = rows[typeName]?.filter { $0.value.accountId != accountId }
        }
    }

    /// Every row of `typeName`, whatever its account.
    func all(typeName: String) -> [PersistedRecord] {
        Array((rows[typeName] ?? [:]).values)
    }
}
