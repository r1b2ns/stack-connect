import Foundation

/// The only writer of normalized records (the shared category models).
///
/// For each sync it applies the scope, upserts by id and deletes the account's
/// records of that type that the service no longer returns. It never touches
/// user annotations (`AnnotationStore`): they live under their own type name.
///
/// A stored record whose `schemaVersion` differs from its type's current one
/// is treated as absent and purged on read. Records are caches, re-synced and
/// never migrated.
///
/// Stateless besides `storage`, so building one per call site is fine.
actor NormalizedStore {

    private let storage: PersistentStorable
    private let recordTypes: [any NormalizedRecord.Type]
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(
        storage: PersistentStorable,
        recordTypes: [any NormalizedRecord.Type] = NormalizedRecordTypes.all
    ) {
        self.storage = storage
        self.recordTypes = recordTypes
    }

    // MARK: - Write

    /// Replaces `accountId`'s `Record`s with `records`:
    /// 1. drops records of another account and those `scope` excludes;
    /// 2. upserts the rest by `id` (the last one wins on a duplicate id);
    /// 3. deletes `accountId`'s stored `Record`s that are not among them.
    ///
    /// One storage call (`replaceRecords`): atomic on `SwiftDataStorable`,
    /// and when the upsert fails nothing is deleted.
    ///
    /// - Returns: the records stored, in input order.
    @discardableResult
    func replace<Record: NormalizedRecord>(
        _ records: [Record],
        for accountId: String,
        scope: RecordScope<Record> = .all
    ) async throws -> [Record] {
        try await replace(records, for: accountId, scope: scope, slice: nil)
    }

    /// Replaces only a slice of `accountId`'s `Record`s (e.g. the flags of one
    /// project): `records` outside the slice are dropped, and only stored
    /// records of the slice that are not among them are deleted. Other
    /// slices are never read back nor re-written, so a concurrent replace of
    /// another slice is never undone.
    @discardableResult
    func replace<Record: NormalizedRecord>(
        _ records: [Record],
        for accountId: String,
        scope: RecordScope<Record> = .all,
        slice: (@Sendable (Record) -> Bool)?
    ) async throws -> [Record] {
        var kept: [Record] = []
        var indexById: [String: Int] = [:]
        for record in records {
            guard record.origin.accountId == accountId else {
                Log.print.error("[NormalizedStore] \(Record.storageKey, privacy: .public) '\(record.id, privacy: .public)' belongs to another account, ignored.")
                continue
            }
            guard scope.includes(record), slice?(record) ?? true else { continue }
            if let index = indexById[record.id] {
                kept[index] = record
            } else {
                indexById[record.id] = kept.count
                kept.append(record)
            }
        }

        let rows = try kept.map { try row(for: $0) }
        try await storage.replaceRecords(rows, typeName: Record.storageKey, accountId: accountId) { row in
            // A row that no longer decodes belongs to no slice: the whole-type
            // replace drops it, a slice replace leaves it to the read purge.
            guard let slice else { return true }
            guard let record = try? JSONDecoder().decode(Record.self, from: row.payload) else { return false }
            return slice(record)
        }
        return kept
    }

    /// Deletes exactly the `Record`s stored under `ids` (pruning): never
    /// re-writes the records kept, so a record written meanwhile survives.
    func remove<Record: NormalizedRecord>(_ type: Record.Type, ids: Set<String>) async throws {
        guard !ids.isEmpty else { return }
        try await storage.deleteRecords(typeName: Record.storageKey, ids: ids)
    }

    // MARK: - Read

    /// Every current `Record` of `accountId`, sorted by id. Rows of another
    /// schema version (or that no longer decode) are purged and left out.
    func fetchAll<Record: NormalizedRecord>(_ type: Record.Type, accountId: String) async throws -> [Record] {
        let rows = try await storage.fetchRecords(typeName: Record.storageKey, accountId: accountId)
        var records: [Record] = []
        var stale: Set<String> = []
        for row in rows {
            if let record = decode(Record.self, from: row) {
                records.append(record)
            } else {
                stale.insert(row.identifier)
            }
        }
        try await purge(Record.self, ids: stale)
        return records.sorted { $0.id < $1.id }
    }

    /// The current `Record` stored under `id`, or `nil`. A row of another
    /// schema version is purged and reported as absent.
    func fetch<Record: NormalizedRecord>(_ type: Record.Type, id: String) async throws -> Record? {
        guard let row = try await storage.fetchRecord(typeName: Record.storageKey, id: id) else { return nil }
        if let record = decode(Record.self, from: row) { return record }
        try await purge(Record.self, ids: [row.identifier])
        return nil
    }

    // MARK: - Delete

    /// Deletes every normalized record of `accountId`, across every registered
    /// type. Annotations are left alone (see `AnnotationStore.deleteAll`).
    func deleteAll(accountId: String) async throws {
        for type in recordTypes {
            try await storage.deleteRecords(typeName: type.storageKey, accountId: accountId, exceptIds: [])
        }
    }

    // MARK: - Host blob bridge

    /// Upserts one record handed over as a raw JSON blob by the Rust core's
    /// `BlobStore` port (`typeName` is the record's `storageKey`).
    ///
    /// The blob is ignored (returns `false`) when the type is unknown, the JSON
    /// doesn't decode, or it carries a top-level `schemaVersion` different from
    /// the type's current one. No stale deletion here: the core follows up
    /// with `removeStale(typeName:accountId:keepingIds:)` after each run.
    @discardableResult
    func ingestBlob(typeName: String, json: String) async throws -> Bool {
        guard let type = recordTypes.first(where: { $0.storageKey == typeName }) else {
            Log.print.error("[NormalizedStore] Unknown blob type '\(typeName, privacy: .public)', ignored.")
            return false
        }
        return try await ingest(type, json: Data(json.utf8))
    }

    /// Deletes `accountId`'s `typeName` records that are not in `keepingIds`:
    /// the "delete what the service no longer returns" step of a core sync.
    func removeStale(typeName: String, accountId: String, keepingIds: Set<String>) async throws {
        guard recordTypes.contains(where: { $0.storageKey == typeName }) else {
            Log.print.error("[NormalizedStore] Unknown blob type '\(typeName, privacy: .public)', nothing removed.")
            return
        }
        try await storage.deleteRecords(typeName: typeName, accountId: accountId, exceptIds: keepingIds)
    }

    private func ingest<Record: NormalizedRecord>(_ type: Record.Type, json data: Data) async throws -> Bool {
        if let probe = try? decoder.decode(SchemaVersionProbe.self, from: data),
           let version = probe.schemaVersion,
           version != Record.schemaVersion {
            Log.print.error("[NormalizedStore] \(Record.storageKey, privacy: .public) blob has schema \(version), expected \(Record.schemaVersion), ignored.")
            return false
        }
        let record: Record
        do {
            record = try decoder.decode(Record.self, from: data)
        } catch {
            Log.print.error("[NormalizedStore] \(Record.storageKey, privacy: .public) blob doesn't decode: \(error.localizedDescription, privacy: .public)")
            return false
        }
        try await storage.saveRecords([try row(for: record)], typeName: Record.storageKey)
        return true
    }

    // MARK: - Helpers

    private func row<Record: NormalizedRecord>(for record: Record) throws -> PersistedRecord {
        guard let payload = try? encoder.encode(record) else {
            throw PersistentStorableError.encodingFailed
        }
        return PersistedRecord(
            identifier: record.id,
            payload: payload,
            accountId: record.origin.accountId,
            schemaVersion: Record.schemaVersion
        )
    }

    private func decode<Record: NormalizedRecord>(_ type: Record.Type, from row: PersistedRecord) -> Record? {
        guard row.schemaVersion == Record.schemaVersion else { return nil }
        do {
            return try decoder.decode(Record.self, from: row.payload)
        } catch {
            Log.print.warning("[NormalizedStore] \(Record.storageKey, privacy: .public) '\(row.identifier, privacy: .public)' doesn't decode, purged: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private func purge<Record: NormalizedRecord>(_ type: Record.Type, ids: Set<String>) async throws {
        guard !ids.isEmpty else { return }
        Log.print.info("[NormalizedStore] Purging \(ids.count) stale \(Record.storageKey, privacy: .public) record(s).")
        try await storage.deleteRecords(typeName: Record.storageKey, ids: ids)
    }
}

/// Reads only the optional top-level `schemaVersion` of a core blob.
private struct SchemaVersionProbe: Decodable {
    let schemaVersion: Int?
}
