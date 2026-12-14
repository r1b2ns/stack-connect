import Foundation
import StackProtocols

/// The outcome of "Delete All Accounts".
struct AllAccountsDeletion: Equatable {
    /// How many accounts were stored.
    let count: Int
    /// How many of them could not be deleted (they stay, with their keys).
    let failedCount: Int
}

/// Settings › "Delete All Accounts": every stored account (Google Play
/// included, whatever the flags: flags only gate adding new ones), each
/// through `AccountCascadeDeleter` with its data and Keychain credentials.
@MainActor
enum AllAccountsDeleter {

    /// - Throws: when the accounts can't be read (nothing is deleted then).
    ///   One account failing does not stop the others: it is counted in
    ///   `failedCount`.
    static func deleteAll(storage: PersistentStorable, keychain: KeyStorable) async throws -> AllAccountsDeletion {
        let allAccounts: [AccountModel] = try await storage.fetchAll(AccountModel.self)
        var failedCount = 0
        for account in allAccounts {
            do {
                try await AccountCascadeDeleter.delete(account, storage: storage, keychain: keychain)
            } catch {
                failedCount += 1
                Log.print.error("[AllAccountsDeleter] Failed to delete account \(account.name): \(error.localizedDescription)")
            }
        }
        Log.print.info("[AllAccountsDeleter] Deleted all accounts and related data (\(allAccounts.count) accounts, \(failedCount) failed)")
        return AllAccountsDeletion(count: allAccounts.count, failedCount: failedCount)
    }
}
