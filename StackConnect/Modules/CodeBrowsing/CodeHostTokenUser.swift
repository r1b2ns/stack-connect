import Foundation
import StackProtocols

/// Who a code host account's token belongs to, for "Mine" / "To Review" and
/// the pull request detail's "You": stored by the sync
/// (`CodeHostAccountSnapshot`), else asked to the host; `nil` when neither
/// answers.
enum CodeHostTokenUser {

    @MainActor
    static func load(account: AccountModel, storage: PersistentStorable, keychain: KeyStorable,
                     providers: any CodeHostProviderMaking) async -> CodeHostUser? {
        let id = CodeHostAccountSnapshot.storageId(accountId: account.id)
        if let stored = try? await storage.fetch(CodeHostAccountSnapshot.self, id: id), let user = stored.user {
            return user
        }
        guard let provider = providers.makeProvider(for: account, keychain: keychain) else { return nil }
        return try? await provider.currentUser()
    }
}
