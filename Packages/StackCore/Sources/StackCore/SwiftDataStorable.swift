import Foundation
import SwiftData

@ModelActor
public final actor SwiftDataStorable: PersistentStorable, PersistentStoreWiping {

    // MARK: - Helpers

    private func typeName<T>(for type: T.Type) -> String {
        String(describing: type)
    }

    private func descriptor(
        typeName name: String,
        identifier: String? = nil
    ) -> FetchDescriptor<PersistedItem> {
        if let identifier {
            let predicate = #Predicate<PersistedItem> {
                $0.typeName == name && $0.identifier == identifier
            }
            return FetchDescriptor(predicate: predicate)
        } else {
            let predicate = #Predicate<PersistedItem> {
                $0.typeName == name
            }
            return FetchDescriptor(predicate: predicate)
        }
    }

    // MARK: - Create / Update

    public func save<T: Codable>(_ item: T, id: String) throws {
        let name = typeName(for: T.self)

        guard let payload = try? JSONEncoder().encode(item) else {
            throw PersistentStorableError.encodingFailed
        }

        let fetchDescriptor = descriptor(typeName: name, identifier: id)

        if let existing = try modelContext.fetch(fetchDescriptor).first {
            existing.payload = payload
            existing.updatedAt = .now
        } else {
            let newItem = PersistedItem(
                typeName: name,
                identifier: id,
                payload: payload
            )
            modelContext.insert(newItem)
        }

        try modelContext.save()
    }

    // MARK: - Read

    public func fetch<T: Codable>(_ type: T.Type, id: String) throws -> T? {
        try fetch(type, id: id, typeName: typeName(for: type))
    }

    public func fetch<T: Codable>(_ type: T.Type, id: String, typeName name: String) throws -> T? {
        let fetchDescriptor = descriptor(typeName: name, identifier: id)

        guard let item = try modelContext.fetch(fetchDescriptor).first else {
            return nil
        }

        guard let decoded = try? JSONDecoder().decode(T.self, from: item.payload) else {
            throw PersistentStorableError.decodingFailed
        }

        return decoded
    }

    public func fetchAll<T: Codable>(_ type: T.Type) throws -> [T] {
        try fetchAll(type, typeName: typeName(for: type))
    }

    public func fetchAll<T: Codable>(_ type: T.Type, typeName name: String) throws -> [T] {
        let fetchDescriptor = descriptor(typeName: name)

        let items = try modelContext.fetch(fetchDescriptor)

        return items.compactMap { item in
            do {
                return try JSONDecoder().decode(T.self, from: item.payload)
            } catch {
                Log.print.warning("Failed to decode PersistedItem (\(item.identifier)): \(error.localizedDescription)")
                return nil
            }
        }
    }

    // MARK: - Delete

    public func delete<T: Codable>(_ type: T.Type, id: String) throws {
        let name = typeName(for: type)
        let fetchDescriptor = descriptor(typeName: name, identifier: id)

        if let item = try modelContext.fetch(fetchDescriptor).first {
            modelContext.delete(item)
            try modelContext.save()
        }
    }

    public func deleteAll<T: Codable>(_ type: T.Type) throws {
        let name = typeName(for: type)
        let fetchDescriptor = descriptor(typeName: name)

        let items = try modelContext.fetch(fetchDescriptor)
        for item in items {
            modelContext.delete(item)
        }

        try modelContext.save()
    }

    // MARK: - Account-scoped records

    public func saveRecords(_ records: [PersistedRecord], typeName name: String) throws {
        guard !records.isEmpty else { return }
        let ids = records.map(\.identifier)
        let predicate = #Predicate<PersistedItem> {
            $0.typeName == name && ids.contains($0.identifier)
        }
        let existing = try modelContext.fetch(FetchDescriptor(predicate: predicate))
        var existingById: [String: PersistedItem] = [:]
        for item in existing {
            existingById[item.identifier] = item
        }

        let now = Date.now
        for record in records {
            if let item = existingById[record.identifier] {
                item.payload = record.payload
                item.accountId = record.accountId
                item.schemaVersion = record.schemaVersion
                item.updatedAt = now
            } else {
                let item = PersistedItem(
                    typeName: name,
                    identifier: record.identifier,
                    payload: record.payload,
                    accountId: record.accountId,
                    schemaVersion: record.schemaVersion,
                    createdAt: now,
                    updatedAt: now
                )
                modelContext.insert(item)
                existingById[record.identifier] = item
            }
        }

        try modelContext.save()
    }

    public func fetchRecords(typeName name: String, accountId: String) throws -> [PersistedRecord] {
        let account: String? = accountId
        let predicate = #Predicate<PersistedItem> {
            $0.typeName == name && $0.accountId == account
        }
        return try modelContext.fetch(FetchDescriptor(predicate: predicate)).map(Self.record(from:))
    }

    public func fetchRecord(typeName name: String, id: String) throws -> PersistedRecord? {
        try modelContext.fetch(descriptor(typeName: name, identifier: id)).first.map(Self.record(from:))
    }

    public func deleteRecords(typeName name: String, accountId: String, exceptIds: Set<String>) throws {
        let account: String? = accountId
        let kept = Array(exceptIds)
        let predicate = #Predicate<PersistedItem> {
            $0.typeName == name && $0.accountId == account && !kept.contains($0.identifier)
        }
        try deleteItems(matching: predicate)
    }

    public func deleteRecords(typeName name: String, ids: Set<String>) throws {
        guard !ids.isEmpty else { return }
        let removed = Array(ids)
        let predicate = #Predicate<PersistedItem> {
            $0.typeName == name && removed.contains($0.identifier)
        }
        try deleteItems(matching: predicate)
    }

    public func replaceRecords(
        _ records: [PersistedRecord],
        typeName name: String,
        accountId: String,
        isInSlice: @Sendable (PersistedRecord) -> Bool
    ) throws {
        // No `await` in here: the whole read-modify-write runs in one turn of
        // this actor, so no other record call interleaves with it.
        let account: String? = accountId
        let predicate = #Predicate<PersistedItem> {
            $0.typeName == name && $0.accountId == account
        }
        let stored = try modelContext.fetch(FetchDescriptor(predicate: predicate))
        var byId: [String: PersistedItem] = [:]
        for item in stored {
            byId[item.identifier] = item
        }
        // A row of another account under the same id is upserted in place.
        let foreignIds = records.map(\.identifier).filter { byId[$0] == nil }
        if !foreignIds.isEmpty {
            let foreign = #Predicate<PersistedItem> {
                $0.typeName == name && foreignIds.contains($0.identifier)
            }
            for item in try modelContext.fetch(FetchDescriptor(predicate: foreign)) {
                byId[item.identifier] = item
            }
        }

        let now = Date.now
        var kept = Set<String>()
        for record in records {
            kept.insert(record.identifier)
            if let item = byId[record.identifier] {
                item.payload = record.payload
                item.accountId = record.accountId
                item.schemaVersion = record.schemaVersion
                item.updatedAt = now
            } else {
                let item = PersistedItem(
                    typeName: name,
                    identifier: record.identifier,
                    payload: record.payload,
                    accountId: record.accountId,
                    schemaVersion: record.schemaVersion,
                    createdAt: now,
                    updatedAt: now
                )
                modelContext.insert(item)
                byId[record.identifier] = item
            }
        }
        for item in stored where !kept.contains(item.identifier) && isInSlice(Self.record(from: item)) {
            modelContext.delete(item)
        }
        try modelContext.save()
    }

    public func deleteAllRecords(accountId: String) throws {
        let account: String? = accountId
        let predicate = #Predicate<PersistedItem> {
            $0.accountId == account
        }
        try deleteItems(matching: predicate)
    }

    // MARK: - Wipe

    /// Every `PersistedItem` goes, in one save: the store is then empty, as
    /// on a fresh install. Fetch-and-delete (not a batch delete) so objects
    /// already loaded in this context go too.
    public func deleteEverything() throws {
        let items = try modelContext.fetch(FetchDescriptor<PersistedItem>())
        for item in items {
            modelContext.delete(item)
        }
        try modelContext.save()
    }

    private func deleteItems(matching predicate: Predicate<PersistedItem>) throws {
        let items = try modelContext.fetch(FetchDescriptor(predicate: predicate))
        guard !items.isEmpty else { return }
        for item in items {
            modelContext.delete(item)
        }
        try modelContext.save()
    }

    private static func record(from item: PersistedItem) -> PersistedRecord {
        PersistedRecord(
            identifier: item.identifier,
            payload: item.payload,
            accountId: item.accountId,
            schemaVersion: item.schemaVersion
        )
    }
}

// MARK: - Shared Instance

public extension SwiftDataStorable {
    @MainActor static var shared: SwiftDataStorable!

    /// Factory that creates an instance from a configured `ModelContainer`.
    /// Provided because `@ModelActor` may synthesize a non-public initializer.
    static func make(modelContainer: ModelContainer) -> SwiftDataStorable {
        SwiftDataStorable(modelContainer: modelContainer)
    }
}
