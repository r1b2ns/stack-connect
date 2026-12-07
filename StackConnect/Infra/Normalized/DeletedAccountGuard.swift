import Foundation

/// Keeps a sync that outlives its account from leaving orphan rows: an
/// account deleted mid-sync loses every record the sync wrote after the
/// cascade delete ran.
///
/// The Stores blob path already refuses blobs of a missing account
/// (`StoresBlobGate`); the syncs call this before and after they write, so a
/// write that slipped in between the check and the deletion is purged too.
enum DeletedAccountGuard {

    /// Whether the `AccountModel` of `accountId` is still stored. A storage
    /// error reads as "exists": never purge on a failed read.
    static func exists(accountId: String, storage: PersistentStorable) async -> Bool {
        do {
            return try await storage.fetch(AccountModel.self, id: accountId) != nil
        } catch {
            return true
        }
    }

    /// When the account no longer exists, deletes every row tagged with it
    /// and returns `true`.
    @discardableResult
    static func purgeIfDeleted(accountId: String, storage: PersistentStorable) async -> Bool {
        guard !(await exists(accountId: accountId, storage: storage)) else { return false }
        do {
            try await storage.deleteAllRecords(accountId: accountId)
            Log.print.info("[Sync] Account \(accountId, privacy: .public) deleted mid-sync; its records were dropped")
        } catch {
            Log.print.error("[Sync] Records of deleted account \(accountId, privacy: .public) not dropped: \(error.localizedDescription, privacy: .public)")
        }
        return true
    }
}
