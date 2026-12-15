import XCTest
@testable import StackConnect

/// The fake data mode's discovery, issues and feed
/// (`FakeCodeDiscoveryCatalog` served by `FakeCodeHostProvider`): rich
/// enough for every board of plan `code-repositories-and-feed.md`, per host,
/// and only what each host supports.
final class FakeCodeDiscoveryDataTests: XCTestCase {

    private let clock = FakeClock(now: Date(timeIntervalSince1970: 1_796_000_000))

    private func primary(_ host: CodeHostKind) throws -> CodeRepository {
        try XCTUnwrap(FakeCodeHostCatalog.repositories(for: host, clock: clock).first?.repository)
    }

    private func provider(_ host: CodeHostKind) -> FakeCodeHostProvider {
        FakeCodeHostProvider(host: host, clock: clock)
    }

    func testTheFakeFactoryServesEveryReadCapability() {
        let factory = FakeCodeHostProviderFactory(clock: clock)
        let credentials = CodeHostCredentials(host: .github, token: FakeCodeHostCatalog.placeholderToken)

        XCTAssertNotNil(factory.makeCapability((any CodeIssueReading).self, credentials: credentials))
        XCTAssertNotNil(factory.makeCapability((any CodeInboxReading).self, credentials: credentials))
        XCTAssertNotNil(factory.makeCapability((any CodeActivityFeedReading).self, credentials: credentials))
        XCTAssertNotNil(factory.makeCapability((any CodeRepositorySearching).self, credentials: credentials))
        XCTAssertNotNil(factory.makeCapability((any CodeIssueWriting).self, credentials: credentials), "Issue writes (phase 5)")
    }

    // MARK: - Repository

    func testExtrasReadmeReleasesAndContributorsOnGitHubAndGitLab() async throws {
        for host in [CodeHostKind.github, .gitlab] {
            let repository = try primary(host)
            let sut = provider(host)

            let extras = try await sut.repositoryExtras(of: repository)
            let readme = try await sut.readme(of: repository, ref: nil)
            let releases = try await sut.releases(in: repository, cursor: nil).items
            let contributors = try await sut.contributors(in: repository)

            XCTAssertNotNil(extras.stars, "\(host)")
            XCTAssertNotNil(extras.license, "\(host)")
            XCTAssertEqual(extras.isWatching, true, "\(host)")
            XCTAssertTrue(readme?.text.contains("# \(repository.name)") ?? false, "\(host)")
            XCTAssertEqual(releases.filter(\.isLatest).count, 1, "\(host)")
            XCTAssertTrue(releases.first?.isPrerelease ?? false, "\(host): a prerelease on top")
            let latest = try XCTUnwrap(releases.first(where: \.isLatest))
            XCTAssertEqual(latest.tagName, FakeCodeBrowsingCatalog.releaseTag, "\(host): the browsing tag with a release")
            XCTAssertTrue(latest.assets.contains { !$0.isSourceArchive }, "\(host)")
            XCTAssertEqual(latest.assets.filter(\.isSourceArchive).count, 2, "\(host)")
            let byTag = try await sut.release(tag: latest.tagName, in: repository)
            XCTAssertEqual(byTag?.id, latest.id)
            XCTAssertGreaterThanOrEqual(contributors.count, 3, "\(host)")
        }
    }

    func testAzureDevOpsHasOnlyAReadme() async throws {
        let repository = try primary(.azureDevOps)
        let sut = provider(.azureDevOps)

        let extras = try await sut.repositoryExtras(of: repository)
        let readme = try await sut.readme(of: repository, ref: nil)
        let releases = try await sut.releases(in: repository, cursor: nil)
        let contributors = try await sut.contributors(in: repository)
        let starred = try await sut.starredRepositories()
        let search = try await sut.searchRepositories("trail", sort: .bestMatch, cursor: nil)
        let activity = try await sut.activityFeed(viewer: FakeCodeHostProvider.user(for: .azureDevOps), repositories: [repository])

        XCTAssertEqual(extras, .empty)
        XCTAssertNotNil(readme)
        XCTAssertTrue(releases.items.isEmpty)
        XCTAssertTrue(contributors.isEmpty)
        XCTAssertTrue(starred.isEmpty)
        XCTAssertTrue(search.items.isEmpty)
        XCTAssertTrue(activity.isEmpty)
    }

    // MARK: - Lists and search

    func testStarredWatchedAndSearch() async throws {
        let github = provider(.github)
        let starred = try await github.starredRepositories()
        let watched = try await github.watchedRepositories(among: [])
        let search = try await github.searchRepositories("trail", sort: .mostStars, cursor: nil)

        XCTAssertGreaterThanOrEqual(starred.count, 4)
        XCTAssertTrue(starred.allSatisfy { $0.extras.isStarred == true })
        XCTAssertTrue(starred.contains { $0.repository.namespace != "northwind-labs" }, "Repositories of other owners")
        XCTAssertTrue(watched.contains { $0.repository.fullPath == "northwind-labs/trailhead-ios" })
        XCTAssertFalse(search.items.isEmpty)
        let stars = search.items.compactMap(\.extras.stars)
        XCTAssertEqual(stars, stars.sorted(by: >))
        let empty = try await github.searchRepositories("  ", sort: .bestMatch, cursor: nil)
        XCTAssertTrue(empty.items.isEmpty)

        let gitlab = provider(.gitlab)
        let known = FakeCodeHostCatalog.repositories(for: .gitlab, clock: clock).map(\.repository)
        let gitlabWatched = try await gitlab.watchedRepositories(among: known)
        XCTAssertEqual(gitlabWatched.map(\.repository.fullPath), ["northwind/mobile/trailhead-android"])
        let none = try await gitlab.watchedRepositories(among: [])
        XCTAssertTrue(none.isEmpty, "GitLab only knows the projects it's given")
    }

    // MARK: - Issues

    func testIssuesCoverEveryFilterAndTheTaskList() async throws {
        for host in [CodeHostKind.github, .gitlab, .azureDevOps] {
            let repository = try primary(host)
            let sut = provider(host)
            for filter in CodeIssueFilter.filters(for: host) {
                let page = try await sut.issues(in: repository, filter: filter, viewer: nil, cursor: nil)
                XCTAssertFalse(page.items.isEmpty, "\(host) \(filter)")
            }
            let open = try await sut.issues(in: repository, filter: .open, viewer: nil, cursor: nil).items
            XCTAssertTrue(open.contains { $0.taskProgress?.total == 5 }, "\(host): the task list issue")
            XCTAssertTrue(open.contains { !$0.subIssues.isEmpty }, "\(host): sub-issues")
            let withComments = try XCTUnwrap(open.first { ($0.commentCount ?? 0) > 0 })
            let comments = try await sut.issueComments(number: withComments.number, in: repository)
            XCTAssertEqual(comments.count, withComments.commentCount)
        }
    }

    func testGitHubLabelsHaveColorsAndAzureWorkItemsHaveTheirFields() async throws {
        let github = try await provider(.github).issues(in: try primary(.github), filter: .open, viewer: nil, cursor: nil).items
        XCTAssertTrue(github.contains { $0.labels.count >= 3 && $0.labels.allSatisfy { $0.colorHex != nil } })
        let task = try await provider(.github).issueDetail(number: FakeCodeDiscoveryCatalog.taskIssueNumber, in: try primary(.github))
        XCTAssertEqual(task.taskProgress, CodeTaskProgress(completed: 0, total: 5))

        let azure = try await provider(.azureDevOps).issues(in: try primary(.azureDevOps), filter: .open, viewer: nil, cursor: nil).items
        XCTAssertEqual(Set(azure.compactMap(\.workItem?.type)), ["Bug", "User Story", "Task", "Feature"])
        XCTAssertTrue(azure.allSatisfy { $0.workItem?.iterationPath != nil })
    }

    func testAMissingIssueIsNotFound() async throws {
        do {
            _ = try await provider(.github).issueDetail(number: 99_999, in: try primary(.github))
            XCTFail("Expected notFound")
        } catch {
            XCTAssertEqual(error as? CodeHostError, .notFound)
        }
    }

    // MARK: - Feed

    func testGitHubActivityHasEveryKindAndGitLabAllButStarsAndForks() async throws {
        let github = try await provider(.github).activityFeed(viewer: FakeCodeHostProvider.user(for: .github), repositories: [])
        XCTAssertEqual(Set(github.map(\.kind)), Set(CodeFeedEventKind.allCases))
        XCTAssertEqual(github.map(\.date), github.map(\.date).sorted(by: >))
        XCTAssertGreaterThan(CodeFeedGrouping.byDay(github).count, 1, "Events over several days")

        let gitlab = try await provider(.gitlab).activityFeed(viewer: FakeCodeHostProvider.user(for: .gitlab), repositories: [])
        XCTAssertEqual(Set(gitlab.map(\.kind)), Set(CodeFeedEventKind.allCases).subtracting([.star, .fork]))
    }

    func testEveryPushEventOpensItsCommits() async throws {
        for host in [CodeHostKind.github, .gitlab] {
            let sut = provider(host)
            let events = try await sut.activityFeed(viewer: FakeCodeHostProvider.user(for: host), repositories: [])
            for event in events {
                guard case .push(let reference) = event.target else { continue }
                let repository = try XCTUnwrap(FakeCodeHostCatalog.repositories(for: host, clock: clock)
                    .first { $0.repository.fullPath == event.repositoryPath }?.repository)
                let detail = try await sut.pushDetail(reference, in: repository)
                XCTAssertEqual(detail.commits.count, reference.commitCount, "\(host)")
                XCTAssertEqual(detail.headCommit?.sha, reference.headSHA, "\(host)")
            }
        }
    }

    func testInboxReasonsPerHost() async throws {
        let github = try await provider(.github).inbox(filter: .all, viewer: nil, repositories: [])
        XCTAssertTrue(Set(github.map(\.reason)).isSuperset(of: [.reviewRequested, .ciFailed, .mention, .author, .watching, .assigned]))
        XCTAssertTrue(github.contains { $0.isUnread } && github.contains { !$0.isUnread })
        XCTAssertTrue(github.contains { $0.target == .pullRequest(number: FakeCodeDiscoveryCatalog.reviewRequestedPullRequest, opensReview: true) })
        let unread = try await provider(.github).inbox(filter: .unread, viewer: nil, repositories: [])
        XCTAssertTrue(unread.allSatisfy(\.isUnread))
        XCTAssertLessThan(unread.count, github.count)

        let gitlab = try await provider(.gitlab).inbox(filter: .all, viewer: nil, repositories: [])
        XCTAssertTrue(Set(gitlab.map(\.reason)).isSuperset(of: [.reviewRequested, .ciFailed, .mention, .approvalRequired]))

        let azure = try await provider(.azureDevOps).inbox(filter: .all, viewer: nil, repositories: [])
        XCTAssertEqual(Set(azure.map(\.reason)), [.reviewRequested, .author, .assigned, .ciFailed])
        XCTAssertTrue(azure.allSatisfy { $0.isUnread && !$0.canMarkRead }, "Pending has no read state")
    }
}
