import Foundation
import StackProtocols

extension Notification.Name {
    /// A code host account's scope (`AccountModel.appsBundles`) changed: a
    /// repository was imported or stopped being imported. `object` is the
    /// account id. The repository list re-reads the account and its cache.
    static let codeRepositoryScopeDidChange = Notification.Name("StackConnect.codeRepositoryScopeDidChange")
}

// MARK: - Scope math

/// The scope of a code host account (`AccountModel.appsBundles`, sorted full
/// paths) as the wizard writes it: `nil` means every repository the token
/// reaches (those it reaches later too), so a scope that comes to hold every
/// reachable repository goes back to `nil`.
enum CodeRepositoryImportScope {

    /// The repositories `reachable` that `scope` leaves out (what "Not
    /// Imported Repositories" lists), in `reachable`'s order.
    static func notImported(_ reachable: [CodeRepository], scope: [String]?) -> [CodeRepository] {
        guard let scope, !scope.isEmpty else { return [] }
        let paths = Set(scope)
        return reachable.filter { !paths.contains($0.fullPath) }
    }

    /// `scope` with `fullPath` added; `nil` once every reachable repository
    /// is in it (like the wizard with everything ticked). A `nil` scope stays
    /// `nil` (everything is imported already).
    static func importing(_ fullPath: String, into scope: [String]?, reachable: [CodeRepository]) -> [String]? {
        guard let scope, !scope.isEmpty else { return nil }
        let paths = Set(scope).union([fullPath])
        if !reachable.isEmpty, reachable.allSatisfy({ paths.contains($0.fullPath) }) {
            return nil
        }
        return paths.sorted()
    }

    /// `scope` without `fullPath`. A `nil` scope becomes every reachable
    /// repository but this one. `nil` when nothing would be left: an empty
    /// scope means "every repository" (`AccountModel.allowsApp`), so the last
    /// imported repository can't go.
    static func removing(_ fullPath: String, from scope: [String]?, reachable: [CodeRepository]) -> [String]? {
        let base = (scope?.isEmpty == false ? scope : nil) ?? reachable.map(\.fullPath)
        let remaining = Set(base).subtracting([fullPath])
        guard !remaining.isEmpty else { return nil }
        return remaining.sorted()
    }
}

// MARK: - Errors

enum CodeRepositoryImportError: Error, Equatable {
    /// The account has no credentials (or was deleted).
    case missingAccount
    /// Only this repository is imported: an empty scope would mean all.
    case lastRepository
    /// The host refused or couldn't be reached.
    case host(CodeHostError)
    /// The account couldn't be saved.
    case storage

    /// What the screen says; `host` names the host in its errors.
    func message(host: CodeHostKind) -> String {
        switch self {
        case .missingAccount:
            return String(localized: "No credentials found for this account.")
        case .lastRepository:
            return String(localized: "codeRepositories.import.lastRepository",
                          defaultValue: "At least one repository has to stay imported. To stop following this account, remove it in Settings.",
                          comment: "Code host account: Stop Importing refused on the only imported repository.")
        case .host(let error):
            return error.message(host: host)
        case .storage:
            return String(localized: "codeRepositories.import.saveFailed",
                          defaultValue: "The change couldn't be saved. Try again.",
                          comment: "Code host account: importing or stopping importing a repository couldn't be saved.")
        }
    }
}

// MARK: - Service

/// Imports a repository into a code host account's scope, or takes one out.
@MainActor
protocol CodeRepositoryImporting: AnyObject {
    /// Every repository the account's token reaches, from the host.
    func reachableRepositories(of account: AccountModel) async throws -> [CodeRepository]
    /// Adds `repository` to the scope. - Returns: the saved account.
    func importRepository(_ repository: CodeRepository, account: AccountModel, reachable: [CodeRepository]) async throws -> AccountModel
    /// Takes `repository` out of the scope (a `nil` scope becomes every
    /// reachable repository but this one). - Returns: the saved account.
    func stopImporting(_ repository: CodeRepository, account: AccountModel) async throws -> AccountModel
}

/// Saves the scope the way account edits do (`storage.save` of the account),
/// then keeps what is keyed by repository in step:
/// - the repository list cache (`CodeRepositoryListCache`): the imported
///   repository shows at once, the other one leaves with its row extras;
/// - the stopped repository's Today / Now data (`CodeHostRepositorySnapshot`)
///   goes at once, and a follow-up sync re-reads the watched repositories;
/// - its push webhook (Settings › Push), if turned on, is removed (best
///   effort: a failure leaves it listed there to turn off by hand);
/// - `.codeRepositoryScopeDidChange` and `.accountsDidChange` are posted.
/// Favorite / hidden flags and Projects links stay: importing the repository
/// again brings them back.
@MainActor
final class CodeRepositoryImportService: CodeRepositoryImporting {

    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let providers: any CodeHostProviderMaking
    private let pushSubscriptions: (any CIPushSubscriptionManaging)?
    private let sync: (any SyncFollowUpRequesting)?
    private let notificationCenter: NotificationCenter
    private let now: () -> Date

    /// The live service, except in a unit-test host (no relay, no sync).
    static func live(
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        notificationCenter: NotificationCenter = .default
    ) -> CodeRepositoryImportService {
        let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        return CodeRepositoryImportService(
            storage: storage ?? SwiftDataStorable.shared,
            keychain: keychain,
            providers: providers,
            pushSubscriptions: isTesting ? nil : CIPushSubscriptionService.shared,
            sync: isTesting ? nil : SyncService.shared,
            notificationCenter: notificationCenter
        )
    }

    init(
        storage: PersistentStorable,
        keychain: KeyStorable = KeychainStorable.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        pushSubscriptions: (any CIPushSubscriptionManaging)?,
        sync: (any SyncFollowUpRequesting)?,
        notificationCenter: NotificationCenter = .default,
        now: @escaping () -> Date = Date.init
    ) {
        self.storage = storage
        self.keychain = keychain
        self.providers = providers ?? BackendEnvironment.codeHostProviders
        self.pushSubscriptions = pushSubscriptions
        self.sync = sync
        self.notificationCenter = notificationCenter
        self.now = now
    }

    func reachableRepositories(of account: AccountModel) async throws -> [CodeRepository] {
        guard let provider = providers.makeProvider(for: account, keychain: keychain) else {
            throw CodeRepositoryImportError.missingAccount
        }
        do {
            return try await provider.repositories()
        } catch {
            throw CodeRepositoryImportError.host(CodeHostError.from(error))
        }
    }

    func importRepository(_ repository: CodeRepository, account: AccountModel, reachable: [CodeRepository]) async throws -> AccountModel {
        var stored = try await storedAccount(account)
        stored.appsBundles = CodeRepositoryImportScope.importing(repository.fullPath, into: stored.appsBundles, reachable: reachable)
        try await save(stored)

        var cache = await CodeRepositoryListCache.stored(accountId: stored.id, storage: storage)
            ?? CodeRepositoryListCache(accountId: stored.id, repositories: [], fetchedAt: now())
        if !cache.repositories.contains(where: { CodeRepository.isSameId($0.id, repository.id) }) {
            cache.repositories.append(repository)
            try? await storage.save(cache, id: CodeRepositoryListCache.storageId(accountId: stored.id))
        }
        Log.print.info("[CodeRepositoryImport] Imported a repository (scope \(stored.appsBundles == nil ? "all" : "narrowed", privacy: .public))")
        didChange(stored)
        return stored
    }

    func stopImporting(_ repository: CodeRepository, account: AccountModel) async throws -> AccountModel {
        var stored = try await storedAccount(account)
        var reachable: [CodeRepository] = []
        if stored.appsBundles?.isEmpty != false {
            reachable = try await reachableForEverything(stored)
        }
        guard let scope = CodeRepositoryImportScope.removing(repository.fullPath, from: stored.appsBundles, reachable: reachable) else {
            throw CodeRepositoryImportError.lastRepository
        }
        stored.appsBundles = scope
        try await save(stored)

        if var cache = await CodeRepositoryListCache.stored(accountId: stored.id, storage: storage) {
            cache.repositories.removeAll { CodeRepository.isSameId($0.id, repository.id) }
            cache.summaries[repository.id] = nil
            try? await storage.save(cache, id: CodeRepositoryListCache.storageId(accountId: stored.id))
        }
        try? await storage.delete(CodeHostRepositorySnapshot.self,
                                  id: CodeHostRepositorySnapshot.storageId(accountId: stored.id, repositoryId: repository.id))
        await removePushSubscription(of: repository, account: stored)
        Log.print.info("[CodeRepositoryImport] Stopped importing a repository")
        didChange(stored)
        return stored
    }

    // MARK: - Helpers

    /// The account as stored now (another screen may have changed it).
    private func storedAccount(_ account: AccountModel) async throws -> AccountModel {
        guard let stored = try? await storage.fetch(AccountModel.self, id: account.id) else {
            throw CodeRepositoryImportError.missingAccount
        }
        return stored
    }

    /// A `nil` scope's repositories: the host's, else (offline) the stored
    /// list, which for a `nil` scope is every repository as last synced.
    private func reachableForEverything(_ account: AccountModel) async throws -> [CodeRepository] {
        do {
            return try await reachableRepositories(of: account)
        } catch {
            if let cached = await CodeRepositoryListCache.stored(accountId: account.id, storage: storage), !cached.repositories.isEmpty {
                Log.print.notice("[CodeRepositoryImport] Host unreachable: the stored list stands for every repository")
                return cached.repositories
            }
            throw error
        }
    }

    private func save(_ account: AccountModel) async throws {
        do {
            try await storage.save(account, id: account.id)
        } catch {
            Log.print.error("[CodeRepositoryImport] Saving the account failed: \(error.localizedDescription, privacy: .public)")
            throw CodeRepositoryImportError.storage
        }
    }

    private func removePushSubscription(of repository: CodeRepository, account: AccountModel) async {
        guard let pushSubscriptions else { return }
        let subscriptions = await pushSubscriptions.subscriptions()
        guard let subscription = subscriptions.first(where: {
            $0.accountId == account.id && CodeRepository.isSameId($0.repositoryId, repository.id)
        }) else { return }
        do {
            try await pushSubscriptions.disable(subscription, account: account)
        } catch {
            Log.print.error("[CodeRepositoryImport] The repository's push webhook wasn't removed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func didChange(_ account: AccountModel) {
        notificationCenter.post(name: .codeRepositoryScopeDidChange, object: account.id)
        AccountsChange.post(center: notificationCenter)
        sync?.requestFollowUpSync(mode: .full, trigger: .foreground, screen: nil)
    }
}
