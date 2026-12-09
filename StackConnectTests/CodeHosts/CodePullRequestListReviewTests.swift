import XCTest
import StackProtocols
@testable import StackConnect

/// The pull request list with pull request reviews (plan
/// `pull-request-reviews.md`, phase 2, `codeBrowsing` ON): the filters All /
/// To Review / Mine from the token's user, the review state and CI dot per
/// row (best effort), the empty state per filter; OFF, the plain list as
/// before.
@MainActor
final class CodePullRequestListReviewTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var provider: MockCodeHostProvider!
    private var browser: MockCodeHostBrowser!
    private var reader: MockCodePullRequestReader!
    private var factory: MockCodePullRequestProviderFactory!
    private let repository = CodeHostFixtures.repository(path: "octo/hello", id: "1")
    private let account = CodeHostFixtures.account(.github, id: "gh-1")

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        provider = MockCodeHostProvider(host: .github, user: .success(CodeHostUser(login: "r1b2ns")))
        browser = MockCodeHostBrowser()
        reader = MockCodePullRequestReader()
        factory = MockCodePullRequestProviderFactory(provider: provider, browser: browser, reader: reader)
        CodeHostCredentials(host: .github, token: "t").save(accountId: account.id, keychain: keychain)
        provider.pullRequests[repository.id] = .success([
            CodePullRequestFixtures.pull(48, author: "ana-lima", reviewers: ["r1b2ns", "diego-s"], headSHA: "sha48"),
            CodePullRequestFixtures.pull(47, author: "R1B2NS", reviewers: [], headSHA: "sha47"),
            CodePullRequestFixtures.pull(46, author: "diego-s", reviewers: ["marina-k"], headSHA: "sha46"),
            CodePullRequestFixtures.pull(44, author: "ana-lima", reviewers: [], draft: true)
        ])
    }

    override func tearDown() async throws {
        storage = nil
        keychain = nil
        analytics = nil
        provider = nil
        browser = nil
        reader = nil
        factory = nil
        try await super.tearDown()
    }

    private func makeSUT(reviews: Bool = true) -> CodePullRequestListViewModel {
        CodePullRequestListViewModel(repository: repository, account: account, storage: storage, keychain: keychain,
                                     analytics: analytics, providers: factory,
                                     featureFlags: .testing([.codeBrowsing: reviews]))
    }

    // MARK: - Filters

    func testFiltersFollowTheTokenUser() async {
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(sut.uiState.user?.login, "r1b2ns")
        XCTAssertEqual(sut.uiState.availableFilters, [.all, .toReview, .mine])
        XCTAssertEqual(sut.uiState.filter, .all)
        XCTAssertEqual(sut.uiState.visiblePullRequests.map(\.number), [48, 47, 46, 44])
        XCTAssertEqual(sut.uiState.count(of: .toReview), 1)
        XCTAssertNil(sut.uiState.count(of: .mine))

        sut.setFilter(.toReview)
        XCTAssertEqual(sut.uiState.visiblePullRequests.map(\.number), [48])

        sut.setFilter(.mine)
        XCTAssertEqual(sut.uiState.visiblePullRequests.map(\.number), [47], "the author matches case-insensitively")
    }

    func testTheStoredUserWinsOverTheHost() async throws {
        try await storage.save(CodeHostAccountSnapshot(accountId: account.id, user: CodeHostUser(login: "diego-s"), watchedRepositoryIds: []),
                               id: CodeHostAccountSnapshot.storageId(accountId: account.id))
        let sut = makeSUT()

        await sut.load()
        sut.setFilter(.mine)

        XCTAssertEqual(sut.uiState.visiblePullRequests.map(\.number), [46])
    }

    func testTheReviewStateAlsoCountsForToReview() async {
        reader.summaries = [46: CodePullRequestReviewSummary(approvals: 0, changesRequested: false, awaitsViewer: true, hasConflicts: nil)]
        let sut = makeSUT()

        await sut.load()
        sut.setFilter(.toReview)

        XCTAssertEqual(sut.uiState.visiblePullRequests.map(\.number), [48, 46])
    }

    func testWithoutTheTokenUserNoFilterIsShown() async {
        provider.user = .failure(.network)
        let sut = makeSUT()

        await sut.load()

        XCTAssertNil(sut.uiState.user)
        XCTAssertEqual(sut.uiState.availableFilters, [])
        XCTAssertEqual(sut.uiState.visiblePullRequests.count, 4)
    }

    func testToReviewIsHiddenWhenTheHostDidntSayWhoIsAsked() async {
        provider.pullRequests[repository.id] = .success([CodePullRequestFixtures.pull(48, reviewers: nil)])
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(sut.uiState.availableFilters, [.all, .mine])
    }

    func testAFilterThatCantBeToldAnyMoreFallsBackToAll() async {
        let sut = makeSUT()
        await sut.load()
        sut.setFilter(.toReview)

        provider.pullRequests[repository.id] = .success([CodePullRequestFixtures.pull(48, reviewers: nil)])
        await sut.refresh()

        XCTAssertEqual(sut.uiState.filter, .all)
    }

    func testFilterTapsAreTrackedWithTheirKind() async {
        let sut = makeSUT()
        await sut.load()

        sut.setFilter(.toReview)
        sut.setFilter(.toReview)
        sut.setFilter(.mine)

        let kinds = analytics.taps(of: .pullRequestFilter).map { $0.parameters[AnalyticsParameterKey.kind] }
        XCTAssertEqual(kinds, [.string("to_review"), .string("mine")])
        XCTAssertEqual(analytics.taps(of: .pullRequestFilter).first?.parameters[AnalyticsParameterKey.screenName],
                       .string("code_pull_requests"))
    }

    func testEmptyStatePerFilter() {
        XCTAssertEqual(CodePullRequestCopy.empty(.all), CodeBrowsingCopy.nothingOpen)
        XCTAssertNotEqual(CodePullRequestCopy.empty(.toReview), CodePullRequestCopy.empty(.mine))
        XCTAssertEqual(CodePullRequestCopy.filterTitle(.toReview, count: 2), "\(CodePullRequestCopy.filterTitle(.toReview)) · 2")
        XCTAssertEqual(CodePullRequestCopy.filterTitle(.all, count: nil), CodePullRequestCopy.filterTitle(.all))
    }

    // MARK: - Review states and CI

    func testRowsShowTheReviewStateAndTheHeadCommitsCI() async {
        reader.summaries = [
            48: CodePullRequestReviewSummary(approvals: 1, changesRequested: true, awaitsViewer: true, hasConflicts: nil),
            47: CodePullRequestReviewSummary(approvals: 2, changesRequested: false, awaitsViewer: false, hasConflicts: false),
            46: CodePullRequestReviewSummary(approvals: 0, changesRequested: false, awaitsViewer: false, hasConflicts: true)
        ]
        browser.statusesResult = .success(["sha48": .failed, "sha47": .succeeded])
        let sut = makeSUT()

        await sut.load()

        let pulls = sut.uiState.pullRequests
        XCTAssertEqual(pulls.map(sut.uiState.reviewState(of:)), [.reviewPending, .approved(2), .conflicts, nil])
        XCTAssertEqual(pulls.map(sut.uiState.ci(of:)), [.status(.failed), .status(.succeeded), CodeCommitCIState.none, .unknown])
        XCTAssertEqual(reader.summaryCalls, [[48, 47, 46, 44]])
        XCTAssertEqual(browser.statusCalls.map(\.shas), [["sha48", "sha47", "sha46"]], "the heads known, at once")
    }

    func testAFailedCILookupLeavesTheDotsOut() async {
        browser.statusesResult = .failure(.network)
        let sut = makeSUT()

        await sut.load()

        XCTAssertNil(sut.uiState.ci(of: sut.uiState.pullRequests[0]))
    }

    func testNoHeadWithCILeavesTheDotsOut() async {
        browser.statusesResult = .success([:])
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(browser.statusCalls.count, 1)
        XCTAssertNil(sut.uiState.ci(of: sut.uiState.pullRequests[0]), "no grey dot on every row")
    }

    func testReviewStateTitles() {
        XCTAssertEqual(CodePullRequestCopy.reviewState(.approved(2)).title,
                       String(localized: "code.pr.review.approvedCount", defaultValue: "Approved · \(2)"))
        XCTAssertEqual(CodePullRequestCopy.reviewState(.reviewPending).color, .blue)
        XCTAssertEqual(CodePullRequestCopy.reviewState(.changesRequested).color, .red)
    }

    // MARK: - Flag OFF

    func testWithoutPullRequestReviewsTheListIsPlainAsBefore() async {
        reader.summaries = [48: CodePullRequestReviewSummary(approvals: 1, changesRequested: false, awaitsViewer: true, hasConflicts: nil)]
        browser.statusesResult = .success(["sha48": .failed])
        let sut = makeSUT(reviews: false)

        await sut.load()

        XCTAssertEqual(sut.uiState.pullRequests.count, 4)
        XCTAssertEqual(sut.uiState.availableFilters, [])
        XCTAssertNil(sut.uiState.reviewState(of: sut.uiState.pullRequests[0]))
        XCTAssertNil(sut.uiState.ci(of: sut.uiState.pullRequests[0]))
        XCTAssertTrue(reader.summaryCalls.isEmpty)
        XCTAssertTrue(browser.statusCalls.isEmpty)
    }
}
