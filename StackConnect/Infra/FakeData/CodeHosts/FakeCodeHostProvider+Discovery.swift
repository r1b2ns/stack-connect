#if DEBUG
import Foundation

/// Discovery, issues and the feed in the fake data mode (plan
/// `code-repositories-and-feed.md`): answers from `FakeCodeDiscoveryCatalog`,
/// never the network. One provider serves every host, so it conforms to
/// every read protocol; what a host doesn't support
/// (`CodeHostKind.supports(_:)`, which the screens check first) answers
/// empty, like a host with nothing to show. Pages of
/// `CodeDiscoveryLimits.pageSize`, the cursor being the offset.
extension FakeCodeHostProvider: CodeRepositoryInsightsReading, CodeReadmeReading, CodeRepositoryStarring, CodeRepositoryWatching,
                                CodeRepositorySearching, CodeReleaseReading, CodeContributorReading, CodeIssueReading,
                                CodeActivityFeedReading, CodeInboxReading, CodePushReading {

    // MARK: - Repository

    func repositoryExtras(of repository: CodeRepository) async throws -> CodeRepositoryExtras {
        guard host.supports(.repositoryExtras) else { return .empty }
        let repository = try entry(repository).repository
        return FakeCodeDiscoveryWriteStore.shared.applied(to: FakeCodeDiscoveryCatalog.extras(for: repository), of: repository)
    }

    func readme(of repository: CodeRepository, ref: String?) async throws -> CodeReadme? {
        FakeCodeDiscoveryCatalog.readme(for: try entry(repository).repository)
    }

    func starredRepositories() async throws -> [CodeDiscoveredRepository] {
        FakeCodeDiscoveryWriteStore.shared.appliedStars(to: FakeCodeDiscoveryCatalog.starred(for: host, clock: clock), host: host)
    }

    func watchedRepositories(among known: [CodeRepository]) async throws -> [CodeDiscoveredRepository] {
        FakeCodeDiscoveryWriteStore.shared.appliedWatches(to: FakeCodeDiscoveryCatalog.watched(for: host, among: known, clock: clock),
                                                          host: host)
    }

    func searchRepositories(_ query: String, sort: CodeRepositorySearchSort, cursor: String?) async throws -> CodePage<CodeDiscoveredRepository> {
        Self.discoveryPage(FakeCodeDiscoveryCatalog.search(query, sort: sort, host: host, clock: clock), cursor: cursor)
    }

    func releases(in repository: CodeRepository, cursor: String?) async throws -> CodePage<CodeRelease> {
        Self.discoveryPage(try allReleases(in: repository), cursor: cursor)
    }

    func release(tag: String, in repository: CodeRepository) async throws -> CodeRelease? {
        try allReleases(in: repository).first { $0.tagName == tag }
    }

    /// The catalog's releases with this session's (`FakeCodeReleaseWriteStore`).
    private func allReleases(in repository: CodeRepository) throws -> [CodeRelease] {
        FakeCodeReleaseWriteStore.shared.appliedReleases(to: FakeCodeDiscoveryCatalog.releases(for: try entry(repository), clock: clock),
                                                         in: repository)
    }

    func contributors(in repository: CodeRepository) async throws -> [CodeContributor] {
        FakeCodeDiscoveryCatalog.contributors(for: try entry(repository).repository)
    }

    // MARK: - Issues

    /// Filtered on device as the fake user (`FakeCodeDiscoveryCatalog.viewer`),
    /// newest update first, with this session's writes
    /// (`FakeCodeIssueWriteStore`).
    func issues(in repository: CodeRepository, filter: CodeIssueFilter, viewer: CodeHostUser?, cursor: String?) async throws -> CodePage<CodeIssue> {
        let me = FakeCodeDiscoveryCatalog.viewer(for: host)
        let matching = try allIssues(in: repository).filter { filter.matches($0, viewer: me) }
            .sorted { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }
        return Self.discoveryPage(matching, cursor: cursor)
    }

    /// The issue, or a sub-issue the catalog only names (built from its
    /// reference, so tapping it opens something).
    func issueDetail(number: Int, in repository: CodeRepository) async throws -> CodeIssue {
        let all = try allIssues(in: repository)
        if let issue = all.first(where: { $0.number == number }) { return issue }
        for parent in all {
            guard let reference = parent.subIssues.first(where: { $0.number == number }) else { continue }
            return CodeIssue(number: reference.number, title: reference.title, state: reference.state,
                             closeReason: reference.state == .closed ? .completed : nil, author: parent.author,
                             createdAt: parent.createdAt, updatedAt: parent.updatedAt, commentCount: 0,
                             body: FakeCodeDiscoveryCatalog.subIssueBody(parent: parent),
                             webURL: FakeCodeDiscoveryCatalog.issueWebURL(number, repository: repository),
                             workItem: parent.workItem.map { CodeWorkItemFields(type: "Task", processState: reference.state == .closed ? "Closed" : "New",
                                                                                  areaPath: $0.areaPath, iterationPath: $0.iterationPath) })
        }
        throw CodeHostError.notFound
    }

    /// The catalog's comments (as many as the catalog issue says), then
    /// this session's.
    func issueComments(number: Int, in repository: CodeRepository) async throws -> [CodeIssueComment] {
        let base = try entry(repository).repository
        let catalog = FakeCodeDiscoveryCatalog.issues(for: base, clock: clock).first { $0.number == number }
        let seeded = catalog.map { FakeCodeDiscoveryCatalog.comments(on: $0, host: host, clock: clock) } ?? []
        return seeded + FakeCodeIssueWriteStore.shared.addedComments(number: number, in: repository)
    }

    /// The catalog's issues with this session's writes.
    private func allIssues(in repository: CodeRepository) throws -> [CodeIssue] {
        let base = try entry(repository).repository
        return FakeCodeIssueWriteStore.shared.applied(to: FakeCodeDiscoveryCatalog.issues(for: base, clock: clock), in: repository)
    }

    // MARK: - Feed

    func activityFeed(viewer: CodeHostUser, repositories: [CodeRepository]) async throws -> [CodeFeedEvent] {
        FakeCodeDiscoveryCatalog.activity(for: host, clock: clock)
    }

    func inbox(filter: CodeInboxFilter, viewer: CodeHostUser?, repositories: [CodeRepository]) async throws -> [CodeInboxItem] {
        FakeCodeInboxWriteStore.shared.applied(to: FakeCodeDiscoveryCatalog.inbox(for: host, clock: clock), host: host)
            .filter(filter.matches)
    }

    /// The branch's commits from the head on (`commitCount` of them, 3 when
    /// unknown).
    func pushDetail(_ reference: CodePushReference, in repository: CodeRepository) async throws -> CodePushDetail {
        let entry = try entry(repository)
        guard let branchCommits = entry.browsing.commitsByBranch[reference.branch], !branchCommits.isEmpty else {
            throw CodeHostError.notFound
        }
        let start = reference.headSHA.flatMap { head in branchCommits.firstIndex { $0.sha == head } } ?? 0
        let count = max(1, reference.commitCount ?? 3)
        let commits = Array(branchCommits[start..<min(branchCommits.count, start + count)])
        var resolved = reference
        resolved.headSHA = commits.first?.sha
        if resolved.beforeSHA == nil, branchCommits.indices.contains(start + count) {
            resolved.beforeSHA = branchCommits[start + count].sha
        }
        return CodePushDetail(reference: resolved, commits: commits, totalCommits: commits.count, changedFiles: 14,
                              additions: 320, deletions: 88, compareURL: entry.repository.webURL)
    }

    static func discoveryPage<Item>(_ items: [Item], cursor: String?) -> CodePage<Item> {
        let offset = min(items.count, max(0, cursor.flatMap { Int($0) } ?? 0))
        let end = min(items.count, offset + CodeDiscoveryLimits.pageSize)
        return CodePage(items: Array(items[offset..<end]), nextCursor: end < items.count ? String(end) : nil)
    }
}
#endif
