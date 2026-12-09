import Foundation

/// What the sync stored of one watched repository for Today (plan `today.md`
/// §6.2): its CI runs of the last 24 hours (every branch), its open pull /
/// merge requests with their requested reviewers, its tags with the time
/// each was first seen and (phase 3) its recent pull request comments and
/// activity events. Saved through `PersistentStorable` under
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
    /// Comments on pull / merge requests (phase 3), newest first, at most
    /// `CodeHostAccountSync.activityCap`. `nil` in snapshots written before
    /// phase 3 (they still decode) and until the part first succeeds.
    var comments: [CodeComment]? = nil
    /// When the comments were last read (the next sync asks from there).
    var commentsFetchedAt: Date? = nil
    /// Pushes, merges, opened pull requests, tags and releases (phase 3),
    /// newest first, at most `CodeHostAccountSync.activityCap`.
    var events: [CodeActivityEvent]? = nil
    var eventsFetchedAt: Date? = nil
    /// The stages (or jobs) of the runs still queued or running, by run id
    /// (Today's live run card): read by the sync for at most
    /// `CodeHostAccountSync.runProgressCap` live runs of the account, kept
    /// while the run is live and dropped once it ended. `nil` in snapshots
    /// written before it existed (they still decode).
    var runProgress: [String: CodePipelineRunProgress]? = nil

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

    /// The title of pull / merge request `number`: the stored open ones,
    /// else an event that named it (a merged one left the open list).
    func pullRequestTitle(_ number: Int) -> String? {
        if let pull = pullRequests.first(where: { $0.number == number }) { return pull.title }
        return events?.first { $0.number == number && !($0.title ?? "").isEmpty }?.title
    }

    /// The stored stages of `run` while it is live; `nil` once it ended or
    /// when the sync could not read them.
    func progress(of run: CodePipelineRun) -> CodePipelineRunProgress? {
        guard run.isLive else { return nil }
        return runProgress?[run.id]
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
