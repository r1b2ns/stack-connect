import Foundation

/// Which repositories of a code host account Today watches (plan `today.md`
/// §6.1, defaults §11.3): the favorites, then the most recently pushed, up
/// to `recentLimit` of them; archived ones never; at most `cap` in all. Pure.
enum CodeHostWatchedRepositories {

    static let recentLimit = 5
    static let cap = 15

    /// - Parameters:
    ///   - repositories: the account's repositories, already narrowed to its
    ///     scope.
    ///   - favoriteIds / archivedIds: `CodeRepository.id`s.
    static func resolve(
        repositories: [CodeRepository],
        favoriteIds: Set<String>,
        archivedIds: Set<String>,
        recentLimit: Int = recentLimit,
        cap: Int = cap
    ) -> [CodeRepository] {
        let candidates = repositories
            .filter { !archivedIds.contains($0.id) }
            .sorted { lhs, rhs in
                let left = lhs.lastActivityAt ?? .distantPast
                let right = rhs.lastActivityAt ?? .distantPast
                if left != right { return left > right }
                return lhs.id < rhs.id
            }
        var watched: [CodeRepository] = []
        var seen = Set<String>()
        func add(_ repository: CodeRepository) {
            guard watched.count < cap, seen.insert(repository.id).inserted else { return }
            watched.append(repository)
        }
        candidates.filter { favoriteIds.contains($0.id) }.forEach(add)
        candidates.filter { !seen.contains($0.id) }.prefix(max(0, recentLimit)).forEach(add)
        return watched
    }

    /// `resolve` with the account's favorite / archived flags read from
    /// storage. A read that fails counts as none.
    static func load(
        accountId: String,
        repositories: [CodeRepository],
        storage: PersistentStorable
    ) async -> [CodeRepository] {
        let annotations = (try? await CodeRepositoryAnnotationStore(storage: storage).annotations(accountId: accountId)) ?? [:]
        return resolve(
            repositories: repositories,
            favoriteIds: Set(annotations.filter { $0.value.isFavorite }.keys),
            archivedIds: Set(annotations.filter { $0.value.isArchived }.keys)
        )
    }
}
