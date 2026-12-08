import Foundation

/// What the sync stored of one watched repository for Today (plan `today.md`
/// §6.2): its CI runs of the last 24 hours (every branch), its open pull /
/// merge requests with their requested reviewers and its tags with the time
/// each was first seen. Saved through `PersistentStorable` under
/// `codehost.<accountId>.<repositoryId>.snapshot`; removed by
/// `AccountCascadeDeleter` and when the repository stops being watched. Holds
/// no credentials and no logs.
struct CodeHostRepositorySnapshot: Codable, Equatable, Sendable {
    let accountId: String
    var repository: CodeRepository
    /// Newest first.
    var runs: [CodePipelineRun]
    var pullRequests: [CodePullRequest]
    var tags: [CodeTag]
    /// Tag name → when a sync first saw it; `distantPast` for the tags
    /// already there at the repository's first sync (not "new").
    var tagsFirstSeenAt: [String: Date]
    var fetchedAt: Date

    static func storageId(accountId: String, repositoryId: String) -> String {
        "codehost.\(accountId).\(repositoryId).snapshot"
    }

    var storageId: String {
        Self.storageId(accountId: accountId, repositoryId: repository.id)
    }

    /// When `tag` appeared: the host's date (GitLab), else when a sync first
    /// saw it.
    func appearedAt(_ tag: CodeTag) -> Date? {
        if let date = tag.date { return date }
        guard let seen = tagsFirstSeenAt[tag.name], seen != .distantPast else { return nil }
        return seen
    }

    /// `run` in place of the stored run with its id (the live refresher's
    /// poll). Returns whether anything changed.
    @discardableResult
    mutating func replace(_ run: CodePipelineRun) -> Bool {
        guard let index = runs.firstIndex(where: { $0.id == run.id }), runs[index] != run else { return false }
        runs[index] = run
        return true
    }
}

/// What the sync stored of one code host account for Today: who the token
/// belongs to (for "awaiting your review"), which repositories it watches
/// and when the host last asked to slow down. Saved under
/// `codehost.<accountId>.account`; removed by `AccountCascadeDeleter`.
struct CodeHostAccountSnapshot: Codable, Equatable, Sendable {
    let accountId: String
    var user: CodeHostUser?
    var userFetchedAt: Date?
    /// `CodeRepository.id`s, in watch order.
    var watchedRepositoryIds: [String]
    var syncedAt: Date?
    /// The host answered "slow down": no call before this time.
    var rateLimitedUntil: Date?

    static func storageId(accountId: String) -> String {
        "codehost.\(accountId).account"
    }
}
