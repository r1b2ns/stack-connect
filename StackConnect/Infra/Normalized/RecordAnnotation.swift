import Foundation

/// The user's own data about a normalized record: favorite, archived, order.
///
/// Kept apart from the caches (own type name `"annotation.record"`), so sync
/// never writes it and a cache purge (schema change, stale deletion) leaves it
/// intact. Keyed by the record's `storageKey` + record id.
struct RecordAnnotation: Codable, Hashable, Sendable, Identifiable {
    /// The `PersistedItem.typeName` of every annotation row.
    static let storageTypeName = "annotation.record"

    /// `NormalizedRecord.storageKey` of the annotated record's type.
    let storageKey: String
    let recordId: String
    let accountId: String
    var isFavorite: Bool
    var isArchived: Bool
    var sortIndex: Int?
    /// The user's order of the record's menu (e.g. a Growth project's
    /// sections, by `GrowthCapability` raw value). `nil` keeps the default.
    var menuOrder: [String]?
    var updatedAt: Date

    init(
        storageKey: String,
        recordId: String,
        accountId: String,
        isFavorite: Bool = false,
        isArchived: Bool = false,
        sortIndex: Int? = nil,
        menuOrder: [String]? = nil,
        updatedAt: Date = .now
    ) {
        self.storageKey = storageKey
        self.recordId = recordId
        self.accountId = accountId
        self.isFavorite = isFavorite
        self.isArchived = isArchived
        self.sortIndex = sortIndex
        self.menuOrder = menuOrder
        self.updatedAt = updatedAt
    }

    var id: String {
        Self.id(storageKey: storageKey, recordId: recordId)
    }

    static func id(storageKey: String, recordId: String) -> String {
        "\(storageKey)|\(recordId)"
    }
}

/// Reads and writes `RecordAnnotation`s. The only writer of annotations;
/// `NormalizedStore` never touches them.
actor AnnotationStore {

    private let storage: PersistentStorable
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(storage: PersistentStorable) {
        self.storage = storage
    }

    // MARK: - Read

    /// The annotation of the `Record` stored under `recordId`, or `nil`.
    func annotation<Record: NormalizedRecord>(for type: Record.Type, recordId: String) async throws -> RecordAnnotation? {
        try await annotation(storageKey: Record.storageKey, recordId: recordId)
    }

    /// The annotations of `accountId`'s `Record`s, keyed by record id.
    func annotations<Record: NormalizedRecord>(for type: Record.Type, accountId: String) async throws -> [String: RecordAnnotation] {
        try await annotations(storageKey: Record.storageKey, accountId: accountId)
    }

    /// The annotation stored under `storageKey` + `recordId`, or `nil`. For
    /// records that aren't `NormalizedRecord`s (code repositories, kept in a
    /// per-account list cache).
    func annotation(storageKey: String, recordId: String) async throws -> RecordAnnotation? {
        let id = RecordAnnotation.id(storageKey: storageKey, recordId: recordId)
        guard let row = try await storage.fetchRecord(typeName: RecordAnnotation.storageTypeName, id: id) else {
            return nil
        }
        return decode(row)
    }

    /// The annotations of `accountId` under `storageKey`, keyed by record id.
    func annotations(storageKey: String, accountId: String) async throws -> [String: RecordAnnotation] {
        let rows = try await storage.fetchRecords(typeName: RecordAnnotation.storageTypeName, accountId: accountId)
        var result: [String: RecordAnnotation] = [:]
        for annotation in rows.compactMap(decode) where annotation.storageKey == storageKey {
            result[annotation.recordId] = annotation
        }
        return result
    }

    // MARK: - Write

    /// Saves `annotation` stamped with the current date, and returns it.
    @discardableResult
    func save(_ annotation: RecordAnnotation) async throws -> RecordAnnotation {
        var stamped = annotation
        stamped.updatedAt = .now
        guard let payload = try? encoder.encode(stamped) else {
            throw PersistentStorableError.encodingFailed
        }
        let row = PersistedRecord(
            identifier: stamped.id,
            payload: payload,
            accountId: stamped.accountId,
            schemaVersion: nil
        )
        try await storage.saveRecords([row], typeName: RecordAnnotation.storageTypeName)
        return stamped
    }

    /// Saves `annotations` in one storage write (one save), each stamped with
    /// the current date, and returns them.
    @discardableResult
    func save(_ annotations: [RecordAnnotation]) async throws -> [RecordAnnotation] {
        guard !annotations.isEmpty else { return [] }
        let now = Date.now
        var stamped: [RecordAnnotation] = []
        var rows: [PersistedRecord] = []
        for annotation in annotations {
            var copy = annotation
            copy.updatedAt = now
            guard let payload = try? encoder.encode(copy) else {
                throw PersistentStorableError.encodingFailed
            }
            rows.append(PersistedRecord(identifier: copy.id, payload: payload, accountId: copy.accountId, schemaVersion: nil))
            stamped.append(copy)
        }
        try await storage.saveRecords(rows, typeName: RecordAnnotation.storageTypeName)
        return stamped
    }

    /// Applies `change` to `record`'s annotation (a blank one when it has
    /// none yet) and saves it.
    @discardableResult
    func update<Record: NormalizedRecord>(
        _ record: Record,
        _ change: @Sendable (inout RecordAnnotation) -> Void
    ) async throws -> RecordAnnotation {
        try await update(storageKey: Record.storageKey, recordId: record.id, accountId: record.origin.accountId, change)
    }

    /// Applies `change` to the annotation stored under `storageKey` +
    /// `recordId` (a blank one of `accountId` when it has none yet) and
    /// saves it.
    @discardableResult
    func update(
        storageKey: String,
        recordId: String,
        accountId: String,
        _ change: @Sendable (inout RecordAnnotation) -> Void
    ) async throws -> RecordAnnotation {
        var current = try await annotation(storageKey: storageKey, recordId: recordId)
            ?? RecordAnnotation(storageKey: storageKey, recordId: recordId, accountId: accountId)
        change(&current)
        return try await save(current)
    }

    // MARK: - Delete

    func delete<Record: NormalizedRecord>(for type: Record.Type, recordId: String) async throws {
        let id = RecordAnnotation.id(storageKey: Record.storageKey, recordId: recordId)
        try await storage.deleteRecords(typeName: RecordAnnotation.storageTypeName, ids: [id])
    }

    /// Deletes every annotation of `accountId` (account deletion).
    func deleteAll(accountId: String) async throws {
        try await storage.deleteRecords(typeName: RecordAnnotation.storageTypeName, accountId: accountId, exceptIds: [])
    }

    // MARK: - Helpers

    private func decode(_ row: PersistedRecord) -> RecordAnnotation? {
        do {
            return try decoder.decode(RecordAnnotation.self, from: row.payload)
        } catch {
            Log.print.warning("[AnnotationStore] '\(row.identifier, privacy: .public)' doesn't decode: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}
