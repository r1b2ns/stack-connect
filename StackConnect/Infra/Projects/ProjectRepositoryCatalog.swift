import Foundation

/// A repository link of a project with what storage knows about it (plan
/// `projects.md` §9, phase 5b): its account and the repository as the
/// account's last synced list (`CodeRepositoryListCache`) has it.
struct ProjectRepositoryEntry: Hashable, Sendable {
    let accountId: String
    let host: CodeHostKind
    let path: String
    /// `nil` when the account was removed.
    let account: AccountModel?
    /// `nil` when the account's list no longer has it (deleted, renamed,
    /// out of the account's scope) or was never synced.
    let repository: CodeRepository?
    /// The repository list's row extras (latest run, open pull requests).
    let summary: CodeRepositorySummary?

    var item: LinkedItemRef { .repository(accountId: accountId, host: host, path: path) }

    /// The last path component, shown while the repository is unknown.
    var fallbackName: String {
        String(path.split(separator: "/").last ?? Substring(path))
    }
}

/// Reads the repositories of code host accounts from storage only (the
/// lists `CodeRepositoryListCache` holds). Never talks to a host.
enum ProjectRepositoryCatalog {

    /// The repository links among `items`, by host (`CodeHostKind` order),
    /// then path, then account: a stable order for the widgets and timeline.
    static func repositoryRefs<Items: Sequence>(in items: Items) -> [(accountId: String, host: CodeHostKind, path: String)]
    where Items.Element == LinkedItemRef {
        let refs = items.compactMap { item -> (accountId: String, host: CodeHostKind, path: String)? in
            if case .repository(let accountId, let host, let path) = item { return (accountId, host, path) }
            return nil
        }
        let hostOrder = Dictionary(uniqueKeysWithValues: CodeHostKind.allCases.enumerated().map { ($1, $0) })
        return refs.sorted { lhs, rhs in
            if lhs.host != rhs.host { return (hostOrder[lhs.host] ?? 0) < (hostOrder[rhs.host] ?? 0) }
            if lhs.path != rhs.path { return lhs.path.localizedCaseInsensitiveCompare(rhs.path) == .orderedAscending }
            return lhs.accountId < rhs.accountId
        }
    }

    /// One entry per repository link of `items` (in `repositoryRefs` order).
    /// `accounts`: the stored accounts by id, when the caller already read them.
    static func entries<Items: Sequence>(
        for items: Items,
        storage: PersistentStorable,
        accounts knownAccounts: [String: AccountModel]? = nil
    ) async -> [ProjectRepositoryEntry] where Items.Element == LinkedItemRef {
        let refs = repositoryRefs(in: items)
        guard !refs.isEmpty else { return [] }
        let accounts: [String: AccountModel]
        if let knownAccounts {
            accounts = knownAccounts
        } else {
            accounts = await HomeWidgetDataLoader.loadAccounts(storage: storage)
        }
        var caches: [String: CodeRepositoryListCache] = [:]
        for accountId in Set(refs.map(\.accountId)) where accounts[accountId]?.providerType.codeHost != nil {
            caches[accountId] = await cache(accountId: accountId, storage: storage)
        }
        return refs.map { ref in
            let account = accounts[ref.accountId]
            let cache = caches[ref.accountId]
            let repository = cache?.repositories.first { $0.host == ref.host && $0.fullPath == ref.path }
            return ProjectRepositoryEntry(
                accountId: ref.accountId,
                host: ref.host,
                path: ref.path,
                account: account,
                repository: repository,
                summary: repository.flatMap { cache?.summaries[$0.id] }
            )
        }
    }

    /// The stored repository list of one code host account.
    static func cache(accountId: String, storage: PersistentStorable) async -> CodeRepositoryListCache? {
        try? await storage.fetch(CodeRepositoryListCache.self, id: CodeRepositoryListCache.storageId(accountId: accountId))
    }

    /// The repositories `account` shows (its stored list narrowed to the
    /// account's scope), by name.
    ///
    /// - Parameter excludingArchived: leaves out the repositories the user
    ///   archived (`CodeRepositoryAnnotationStore`), as the linking step and
    ///   the suggestions leave out archived apps.
    static func repositories(
        of account: AccountModel,
        storage: PersistentStorable,
        excludingArchived: Bool = false
    ) async -> [CodeRepository] {
        guard account.providerType.codeHost != nil else { return [] }
        let list = await cache(accountId: account.id, storage: storage)?.repositories ?? []
        let archived = excludingArchived
            ? await CodeRepositoryAnnotationStore(storage: storage).archivedIds(accountId: account.id)
            : []
        return list
            .filter { account.allowsRepository($0) && !archived.contains($0.id) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
