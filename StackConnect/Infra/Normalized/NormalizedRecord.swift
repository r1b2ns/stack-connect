import Foundation

/// Where a normalized record came from: the key to find it again on the
/// service.
struct RecordOrigin: Codable, Hashable, Sendable {
    let accountId: String
    let provider: ProviderType
    /// The service's own id: ASC app id, Play package name, Remote Config
    /// parameter key, Firebase project id, …
    let externalId: String

    enum CodingKeys: String, CodingKey {
        case accountId
        case provider
        case externalId
    }

    /// The default record id: `"<accountId>.<externalId>"`. Record ids must be
    /// qualified by the account, so two accounts that see the same project or
    /// app keep separate rows.
    var qualifiedId: String {
        "\(accountId).\(externalId)"
    }
}

/// Every shared (category) model. Gives `NormalizedStore` what it needs to
/// key, scope and merge it.
///
/// A normalized record is a cache of the service: the service is the source of
/// truth. When `schemaVersion` changes, stored rows of the old version are
/// dropped and re-synced, never migrated. User data about a record (favorite,
/// archived, order) lives in `RecordAnnotation`, never in the record.
protocol NormalizedRecord: Codable, Identifiable, Hashable, Sendable where ID == String {
    /// The stable storage key (the `PersistedItem.typeName`), e.g.
    /// `"growth.flag"`. Never derived from the Swift type name, so renaming the
    /// type never hides its rows. Must never change once shipped.
    static var storageKey: String { get }

    /// Bump when the stored shape changes incompatibly: older rows are then
    /// treated as absent and purged.
    static var schemaVersion: Int { get }

    var origin: RecordOrigin { get }
}

/// The scope a sync applies before storing records: records it excludes never
/// reach storage, and stored ones it excludes are deleted as stale.
struct RecordScope<Record: NormalizedRecord>: Sendable {
    let includes: @Sendable (Record) -> Bool

    /// Keeps every record.
    static var all: RecordScope<Record> {
        RecordScope { _ in true }
    }

    /// Keeps the records matching `predicate`.
    static func only(where predicate: @escaping @Sendable (Record) -> Bool) -> RecordScope<Record> {
        RecordScope(includes: predicate)
    }
}

/// The registry of normalized record types, keyed by `storageKey`. Drives
/// `NormalizedStore.deleteAll(accountId:)` and the host blob bridge.
enum NormalizedRecordTypes {

    /// Every normalized record type. Add a new type here.
    static let all: [any NormalizedRecord.Type] = [
        GrowthProject.self,
        GrowthFlag.self,
        Audience.self,
        MetricSeries.self
    ] + stores

    static func type(forStorageKey key: String) -> (any NormalizedRecord.Type)? {
        all.first { $0.storageKey == key }
    }
}
