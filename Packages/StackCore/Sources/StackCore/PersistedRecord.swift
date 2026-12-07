import Foundation

/// A raw, already-encoded row of an account-scoped type (normalized records,
/// record annotations), read or written through the record methods of
/// `PersistentStorable`.
///
/// The type name is passed next to it (a stable storage key such as
/// `"growth.flag"`), never derived from a Swift type name, so renaming a Swift
/// type never hides its rows.
public struct PersistedRecord: Sendable, Equatable {
    public let identifier: String
    public let payload: Data
    public let accountId: String?
    public let schemaVersion: Int?

    public init(identifier: String, payload: Data, accountId: String?, schemaVersion: Int?) {
        self.identifier = identifier
        self.payload = payload
        self.accountId = accountId
        self.schemaVersion = schemaVersion
    }
}
