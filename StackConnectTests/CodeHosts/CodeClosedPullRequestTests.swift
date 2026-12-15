import XCTest
import StackProtocols
@testable import StackConnect

/// The pull request list's Closed chip (prototype `PullRequests.dc.html`,
/// plan `code-repositories-and-feed.md` phase 7): each host's recently
/// merged / closed read, the chip only once the host answered, merged rows
/// moving there live, and the fake data mode's session merges.
@MainActor
final class CodeClosedPullRequestTests: XCTestCase {

    private var transport: StubCodeHostTransport!

    override func setUp() async throws {
        try await super.setUp()
        transport = StubCodeHostTransport()
    }

    override func tearDown() async throws {
        transport = nil
        try await super.tearDown()
    }

    // MARK: - Providers

    func testGitHubReadsClosedPullsAndTellsMergedFromClosed() async throws {
        transport.on("/repos/o/r/pulls", body: """
        [{"number":40,"title":"Map style picker","merged_at":"2026-12-14T10:00:00Z","closed_at":"2026-12-14T10:00:00Z"},
         {"number":39,"title":"Vector tiles","merged_at":null,"closed_at":"2026-12-13T09:00:00Z"}]
        """)
        let sut = GitHubCodeHostProvider(token: "t", transport: transport)

        let pulls = try await sut.recentlyClosedPullRequests(in: CodeHostFixtures.repository(path: "o/r"))

        XCTAssertEqual(pulls.map(\.number), [40, 39])
        XCTAssertEqual(pulls.map(\.closure), [.merged, .closed])
        XCTAssertNotNil(pulls[1].closedAt)
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.queryValue("state"), "closed")
        XCTAssertEqual(request.queryValue("sort"), "updated")
        XCTAssertEqual(request.queryValue("per_page"), "30")
        XCTAssertEqual(transport.requests.count, 1, "One page")
    }

    func testGitLabKeepsOnlyMergedAndClosed() async throws {
        transport.on("/api/v4/projects/42/merge_requests", body: """
        [{"iid":41,"title":"Material 3","state":"merged","merged_at":"2026-12-14T10:00:00Z"},
         {"iid":44,"title":"Open one","state":"opened"},
         {"iid":38,"title":"Dropped","state":"closed","closed_at":"2026-12-12T10:00:00Z"}]
        """)
        let sut = GitLabCodeHostProvider(token: "t", instanceURL: URL(string: "https://gitlab.com")!, transport: transport)

        let pulls = try await sut.recentlyClosedPullRequests(in: CodeHostFixtures.repository(.gitlab, id: "42"))

        XCTAssertEqual(pulls.map(\.number), [41, 38])
        XCTAssertEqual(pulls.map(\.closure), [.merged, .closed])
        XCTAssertEqual(transport.requests.first?.queryValue("state"), "all")
        XCTAssertEqual(transport.requests.first?.queryValue("order_by"), "updated_at")
    }

    func testAzureReadsCompletedAndAbandonedNewestCloseFirst() async throws {
        let path = "/northwind/Mobile/_apis/git/repositories/guid/pullrequests"
        transport.on(path, query: "searchCriteria.status=completed", body: """
        {"value":[{"pullRequestId":40,"title":"Done","status":"completed","closedDate":"2026-12-12T10:00:00Z"}]}
        """)
        transport.on(path, query: "searchCriteria.status=abandoned", body: """
        {"value":[{"pullRequestId":39,"title":"Dropped","status":"abandoned","closedDate":"2026-12-14T10:00:00Z"}]}
        """)
        let sut = AzureDevOpsCodeHostProvider(token: "t", organization: "northwind", transport: transport)
        let repository = CodeHostFixtures.repository(.azureDevOps, path: "northwind/Mobile/Trailhead", id: "guid")

        let pulls = try await sut.recentlyClosedPullRequests(in: repository)

        XCTAssertEqual(pulls.map(\.number), [39, 40])
        XCTAssertEqual(pulls.map(\.closure), [.closed, .merged])
        XCTAssertEqual(transport.requests.count, 2)
    }

    func testFakeDataListsOnlyThisSessionsMerges() async throws {
        let clock = FakeClock(now: Date())
        let sut = FakeCodeHostProvider(host: .github, clock: clock)
        let repository = try XCTUnwrap(FakeCodeHostCatalog.repositories(for: .github, clock: clock).first?.repository)

        let pulls = try await sut.recentlyClosedPullRequests(in: repository)

        XCTAssertTrue(pulls.allSatisfy { $0.closure == .merged }, "Merged this session only")
    }

    // MARK: - List

    func testTheClosedChipShowsTheClosedListAndRowsKeepNoReviewBadge() async {
        let (sut, provider) = makeList()
        provider.closedPullRequests[repository.id] = .success([closed(40, .merged), closed(39, .closed)])

        await sut.load()

        XCTAssertEqual(sut.uiState.availableFilters.last, .closed)
        sut.setFilter(.closed)
        XCTAssertEqual(sut.uiState.visiblePullRequests.map(\.number), [40, 39])
        XCTAssertNil(sut.uiState.reviewState(of: sut.uiState.visiblePullRequests[0]), "No review badge on a closed row")
        XCTAssertEqual(CodePullRequestCopy.filterTitle(.closed), "Closed")
        XCTAssertEqual(CodePullRequestCopy.empty(.closed), "Nothing merged or closed recently.")
    }

    func testNoClosedChipWhenTheHostCantSay() async {
        let (sut, _) = makeList()

        await sut.load()

        XCTAssertFalse(sut.uiState.availableFilters.contains(.closed))
    }

    func testAMergeMovesThePullToClosed() async {
        let (sut, provider) = makeList()
        provider.closedPullRequests[repository.id] = .success([])
        await sut.load()

        sut.didMerge(CodePullRequestMergedEvent(accountId: account.id, repositoryId: repository.id, number: 48))

        XCTAssertFalse(sut.uiState.pullRequests.contains { $0.number == 48 })
        XCTAssertEqual(sut.uiState.closedPullRequests.map(\.number), [48])
        XCTAssertEqual(sut.uiState.closedPullRequests.first?.closure, .merged)
    }

    // MARK: - Helpers

    private let repository = CodeHostFixtures.repository(path: "octo/hello", id: "1")
    private let account = CodeHostFixtures.account(.github, id: "gh-1")

    private func makeList() -> (CodePullRequestListViewModel, MockCodeHostProvider) {
        let keychain = MockKeyStorable()
        let provider = MockCodeHostProvider(host: .github, user: .success(CodeHostUser(login: "r1b2ns")))
        provider.pullRequests[repository.id] = .success([
            CodePullRequestFixtures.pull(48, author: "ana-lima", reviewers: ["r1b2ns"], headSHA: "sha48")
        ])
        CodeHostCredentials(host: .github, token: "t").save(accountId: account.id, keychain: keychain)
        let factory = MockCodePullRequestProviderFactory(provider: provider, browser: MockCodeHostBrowser(), reader: MockCodePullRequestReader())
        let sut = CodePullRequestListViewModel(repository: repository, account: account, storage: MockPersistentStorable(), keychain: keychain,
                                               analytics: MockAnalyticsTracker(), providers: factory,
                                               featureFlags: .testing([.codeBrowsing: true]))
        return (sut, provider)
    }

    private func closed(_ number: Int, _ closure: CodePullRequestClosure) -> CodePullRequest {
        var pull = CodePullRequestFixtures.pull(number, author: "ana-lima", reviewers: [])
        pull.closure = closure
        pull.closedAt = Date()
        return pull
    }
}
