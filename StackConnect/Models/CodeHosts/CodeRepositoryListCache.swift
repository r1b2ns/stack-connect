import Foundation

/// The repositories of one code host account, as last synced (offline-first:
/// the account screen shows them before the network answers). Saved through
/// `PersistentStorable` under `coderepos.{accountId}`; removed by
/// `AccountCascadeDeleter`. Holds no credentials.
struct CodeRepositoryListCache: Codable, Equatable, Sendable {
    let accountId: String
    var repositories: [CodeRepository]
    /// What the list loaded lazily per repository (latest run on the default
    /// branch, open pull request count), keyed by `CodeRepository.id`.
    var summaries: [String: CodeRepositorySummary]
    var fetchedAt: Date

    init(accountId: String, repositories: [CodeRepository], summaries: [String: CodeRepositorySummary] = [:], fetchedAt: Date) {
        self.accountId = accountId
        self.repositories = repositories
        self.summaries = summaries
        self.fetchedAt = fetchedAt
    }

    static func storageId(accountId: String) -> String {
        "coderepos.\(accountId)"
    }

    /// The stored repository list of one code host account.
    static func stored(accountId: String, storage: PersistentStorable) async -> CodeRepositoryListCache? {
        try? await storage.fetch(CodeRepositoryListCache.self, id: storageId(accountId: accountId))
    }
}

/// The row extras of a repository, loaded after the list.
struct CodeRepositorySummary: Codable, Equatable, Hashable, Sendable {
    /// The latest run on the default branch; `nil` when the repository has
    /// none (or CI isn't readable with the token).
    var latestRun: CodePipelineRun?
    var openPullRequestCount: Int?
    var loadedAt: Date
    /// `openPullRequestCount` is "at least" ("100+"): one page was read.
    /// `nil` in caches written before it existed (exact then).
    var openPullRequestCountIsLowerBound: Bool? = nil

    /// "12" / "100+"; `nil` while unknown.
    var openPullRequestCountText: String? {
        openPullRequestCount.map { CodePullRequestCount.text($0, isLowerBound: openPullRequestCountIsLowerBound ?? false) }
    }
}

// MARK: - Scope

extension AccountModel {

    /// Whether the code host account shows `repository`: the repositories
    /// picked in the wizard (`appsBundles` holds their full paths; nil /
    /// empty ⇒ every repository, also those the token reaches later).
    func allowsRepository(_ repository: CodeRepository) -> Bool {
        allowsApp(bundleId: repository.fullPath)
    }
}
