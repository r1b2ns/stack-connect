import Foundation
import SwiftData

@Model
public final class PersistedItem {

    // MARK: - Stored Properties

    public var typeName: String
    public var identifier: String
    public var payload: Data
    /// The account the row belongs to. Set for every normalized record (and
    /// record annotation) so "everything of account X" is a predicate instead
    /// of `fetchAll` + an in-memory filter. `nil` for every legacy row.
    ///
    /// Optional on purpose: adding an optional attribute is a lightweight
    /// SwiftData migration, and the container has no `VersionedSchema`.
    public var accountId: String?
    /// The `NormalizedRecord.schemaVersion` the payload was written with. A
    /// row whose version differs from the type's current one is a stale cache:
    /// it is dropped and re-synced, never migrated. `nil` for legacy rows.
    public var schemaVersion: Int?
    public var createdAt: Date
    public var updatedAt: Date

    // MARK: - Init

    public init(
        typeName: String,
        identifier: String,
        payload: Data,
        accountId: String? = nil,
        schemaVersion: Int? = nil,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.typeName = typeName
        self.identifier = identifier
        self.payload = payload
        self.accountId = accountId
        self.schemaVersion = schemaVersion
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
