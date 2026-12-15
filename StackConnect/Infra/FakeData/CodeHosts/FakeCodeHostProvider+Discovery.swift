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
        Self.discoveryPage(FakeCodeDiscoveryCatalog.releases(for: try entry(repository), clock: clock), cursor: cursor)
    }

    func release(tag: String, in repository: CodeRepository) async throws -> CodeRelease? {
        FakeCodeDiscoveryCatalog.releases(for: try entry(repository), clock: clock).first { $0.tagName == tag }
    }

    func contributors(in repository: CodeRepository) async throws -> [CodeContributor] {
        FakeCodeDiscoveryCatalog.contributors(for: try entry(repository).repository)
    }

    // MARK: - Issues

    /// Filtered on device as the fake user (`FakeCodeDiscoveryCatalog.viewer`),
    /// newest update first.
    func issues(in repository: CodeRepository, filter: CodeIssueFilter, viewer: CodeHostUser?, cursor: String?) async throws -> CodePage<CodeIssue> {
        let all = FakeCodeDiscoveryCatalog.issues(for: try entry(repository).repository, clock: clock)
        let me = FakeCodeDiscoveryCatalog.viewer(for: host)
        let matching = all.filter { filter.matches($0, viewer: me) }
            .sorted { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }
        return Self.discoveryPage(matching, cursor: cursor)
    }

    func issueDetail(number: Int, in repository: CodeRepository) async throws -> CodeIssue {
        let all = FakeCodeDiscoveryCatalog.issues(for: try entry(repository).repository, clock: clock)
        guard let issue = all.first(where: { $0.number == number }) else { throw CodeHostError.notFound }
        return issue
    }

    func issueComments(number: Int, in repository: CodeRepository) async throws -> [CodeIssueComment] {
        let issue = try await issueDetail(number: number, in: repository)
        return FakeCodeDiscoveryCatalog.comments(on: issue, host: host, clock: clock)
    }

    // MARK: - Feed

    func activityFeed(viewer: CodeHostUser, repositories: [CodeRepository]) async throws -> [CodeFeedEvent] {
        FakeCodeDiscoveryCatalog.activity(for: host, clock: clock)
    }

    func inbox(filter: CodeInboxFilter, viewer: CodeHostUser?, repositories: [CodeRepository]) async throws -> [CodeInboxItem] {
        FakeCodeDiscoveryCatalog.inbox(for: host, clock: clock).filter(filter.matches)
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
