import Foundation

public enum PersistentStorableError: Error, Equatable {
    case encodingFailed
    case decodingFailed
}

public protocol PersistentStorable: Sendable {

    // MARK: - Create / Update

    func save<T: Codable>(_ item: T, id: String) async throws

    // MARK: - Read

    func fetch<T: Codable>(_ type: T.Type, id: String) async throws -> T?
    func fetchAll<T: Codable>(_ type: T.Type) async throws -> [T]

    // MARK: - Delete

    func delete<T: Codable>(_ type: T.Type, id: String) async throws
    func deleteAll<T: Codable>(_ type: T.Type) async throws

    // MARK: - Account-scoped records
    //
    // Raw rows keyed by an explicit, stable `typeName` and tagged with the
    // `accountId` / `schemaVersion` columns. Used by `NormalizedStore` and
    // `AnnotationStore`; feature code never calls these directly.

    /// Upserts `records` under `typeName` (keyed by `identifier`), writing
    /// their `accountId` and `schemaVersion` columns. One save for the batch.
    func saveRecords(_ records: [PersistedRecord], typeName: String) async throws

    /// Every `typeName` row of `accountId`.
    func fetchRecords(typeName: String, accountId: String) async throws -> [PersistedRecord]

    /// The `typeName` row stored under `id`, whatever its account.
    func fetchRecord(typeName: String, id: String) async throws -> PersistedRecord?

    /// Deletes every `typeName` row of `accountId` whose identifier is not in
    /// `exceptIds` (an empty set deletes them all).
    func deleteRecords(typeName: String, accountId: String, exceptIds: Set<String>) async throws

    /// Deletes the `typeName` rows stored under `ids`.
    func deleteRecords(typeName: String, ids: Set<String>) async throws

    /// Replaces a slice of `accountId`'s `typeName` rows in ONE step: upserts
    /// `records`, then deletes every stored row of the slice (the rows
    /// `isInSlice` accepts) whose identifier is not among `records`. Rows
    /// outside the slice are never touched.
    ///
    /// Atomic on `SwiftDataStorable` (one actor turn, one save), so two
    /// concurrent replaces of different slices never re-upsert or delete each
    /// other's rows.
    func replaceRecords(
        _ records: [PersistedRecord],
        typeName: String,
        accountId: String,
        isInSlice: @Sendable (PersistedRecord) -> Bool
    ) async throws

    /// Deletes every row whose `accountId` column is `accountId`, whatever its
    /// type (normalized caches and record annotations alike). Legacy rows have
    /// no `accountId` column and are never touched.
    func deleteAllRecords(accountId: String) async throws
}

/// A store that can drop every row it holds, whatever its type or account:
/// Settings › "Delete All Accounts" (a factory reset) leaves the store as a
/// fresh install has it. Kept out of `PersistentStorable` so test doubles
/// that never need it stay small.
public protocol PersistentStoreWiping: Sendable {
    /// Deletes every stored row (legacy items and account-scoped records).
    func deleteEverything() async throws
}

// NOTE: The explicit-`typeName` reads (used by the widget extension to decode
// the app's payloads into focused DTOs) are intentionally NOT protocol
// requirements. They live as concrete methods on `SwiftDataStorable`. Declaring
// them on the protocol with a default implementation caused calls on the
// concrete type to mis-dispatch to the default (which derives the type name from
// `T`), silently returning nothing — e.g. the widget failing to read phased
// releases. Keeping them concrete-only makes dispatch unambiguous.

public extension PersistentStorable {

    /// Non-atomic fallback for test doubles: reads, upserts, deletes the
    /// stale rows of the slice. `SwiftDataStorable` does it in one actor turn.
    func replaceRecords(
        _ records: [PersistedRecord],
        typeName: String,
        accountId: String,
        isInSlice: @Sendable (PersistedRecord) -> Bool
    ) async throws {
        let kept = Set(records.map(\.identifier))
        let stale = try await fetchRecords(typeName: typeName, accountId: accountId)
            .filter { isInSlice($0) && !kept.contains($0.identifier) }
            .map(\.identifier)
        try await saveRecords(records, typeName: typeName)
        try await deleteRecords(typeName: typeName, ids: Set(stale))
    }
}
