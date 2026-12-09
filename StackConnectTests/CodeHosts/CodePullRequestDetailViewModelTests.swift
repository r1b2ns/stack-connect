import XCTest
import StackProtocols
@testable import StackConnect

/// Pull request detail (plan `pull-request-reviews.md`, phase 2): the header
/// from the row until the detail arrives, the detail read once with the
/// token's user, checks / reviewers / conversation best effort, the tabs,
/// the "New since your last visit" divider, the checks destination and the
/// failure paths.
@MainActor
final class CodePullRequestDetailViewModelTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var provider: MockCodeHostProvider!
    private var browser: MockCodeHostBrowser!
    private var reader: MockCodePullRequestReader!
    private var factory: MockCodePullRequestProviderFactory!

    private let now = Date(timeIntervalSince1970: 1_800_100_000)
    private let repository = CodeHostFixtures.repository(path: "octo/hello", id: "1", branch: "main")
    private let account = CodeHostFixtures.account(.github, id: "gh-1")
    private let seed = CodePullRequestFixtures.pull(48, author: "ana-lima", headSHA: "seed-sha")

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        provider = MockCodeHostProvider(host: .github)
        browser = MockCodeHostBrowser()
        reader = MockCodePullRequestReader()
        factory = MockCodePullRequestProviderFactory(provider: provider, browser: browser, reader: reader)
        CodeHostCredentials(host: .github, token: "t").save(accountId: account.id, keychain: keychain)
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

    private func makeSUT(at date: Date? = nil) -> CodePullRequestDetailViewModel {
        let clock = date ?? now
        return CodePullRequestDetailViewModel(pull: seed, repository: repository, account: account, storage: storage,
                                              keychain: keychain, analytics: analytics, providers: factory, now: { clock })
    }

    private func minutesAgo(_ minutes: Double) -> Date {
        now.addingTimeInterval(-minutes * 60)
    }

    // MARK: - Header and detail

    func testShowsTheRowUntilTheDetailArrives() {
        let sut = makeSUT()

        XCTAssertEqual(sut.uiState.title, seed.title)
        XCTAssertEqual(sut.uiState.reference, "#48")
        XCTAssertEqual(sut.uiState.state, .open)
        XCTAssertEqual(sut.uiState.sourceBranch, "feature")
        XCTAssertNil(sut.uiState.body)
        XCTAssertNil(sut.uiState.conversationCount)
    }

    func testLoadsTheDetailOnceWithTheStoredTokenUser() async throws {
        let user = CodeHostUser(login: "r1b2ns")
        try await storage.save(CodeHostAccountSnapshot(accountId: account.id, user: user, watchedRepositoryIds: []),
                               id: CodeHostAccountSnapshot.storageId(accountId: account.id))
        reader.detailResult = .success(CodePullRequestFixtures.detail(state: .draft, body: "  Body  \n"))
        let sut = makeSUT()

        await sut.load()
        await sut.load()

        XCTAssertEqual(reader.detailCalls, [48])
        XCTAssertEqual(reader.viewers, [user])
        XCTAssertEqual(sut.uiState.state, .draft)
        XCTAssertEqual(sut.uiState.sourceBranch, "feature/tags")
        XCTAssertEqual(sut.uiState.body, "Body")
        XCTAssertNil(sut.uiState.error)
    }

    func testWithoutAStoredUserTheHostIsAsked() async {
        reader.detailResult = .success(CodePullRequestFixtures.detail())
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(reader.viewers, [CodeHostUser(login: "octocat", displayName: "The Octocat")])
    }

    func testADetailFailureShowsTheHostMessageAndRetryIsTracked() async {
        reader.detailResult = .failure(.missingScope)
        let sut = makeSUT()

        await sut.refresh()

        XCTAssertEqual(sut.uiState.error, CodeHostError.missingScope.message(host: .github))
        XCTAssertNil(sut.uiState.detail)
        XCTAssertNil(sut.uiState.threads)
        XCTAssertEqual(analytics.results(of: .refresh), [.failure])

        reader.detailResult = .success(CodePullRequestFixtures.detail())
        await sut.refresh()

        XCTAssertNil(sut.uiState.error)
        XCTAssertNotNil(sut.uiState.detail)
        XCTAssertEqual(analytics.results(of: .refresh), [.failure, .success])
    }

    func testWithoutCredentialsSaysSo() async {
        keychain = MockKeyStorable()
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(sut.uiState.error, CodeBrowsingCopy.noCredentials)
        XCTAssertTrue(reader.detailCalls.isEmpty)
    }

    // MARK: - Reviewers

    func testReviewersPutTheViewerFirst() async {
        reader.detailResult = .success(CodePullRequestFixtures.detail())
        reader.reviewersResult = .success([CodePullRequestFixtures.reviewer("diego-s", .approved),
                                           CodePullRequestFixtures.reviewer("r1b2ns", .pending, viewer: true)])
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(sut.uiState.reviewers?.map(\.id), ["r1b2ns", "diego-s"])
    }

    func testAReviewersFailureLeavesTheCardOut() async {
        reader.detailResult = .success(CodePullRequestFixtures.detail())
        reader.reviewersResult = .failure(.network)
        let sut = makeSUT()

        await sut.load()

        XCTAssertNil(sut.uiState.reviewers)
        XCTAssertNil(sut.uiState.error, "the pull request itself was read")
    }

    // MARK: - Checks

    func testOneRunOpensTheRunDetail() async {
        reader.detailResult = .success(CodePullRequestFixtures.detail())
        let run = CodeBrowsingFixtures.run("1", name: "UI Tests", workflow: "u", sha: "head-sha", status: .failed)
        reader.checksResult = .success([run])
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(sut.uiState.checks?.status, .failed)
        XCTAssertEqual(sut.uiState.checksDestination, .run(run))
    }

    func testSeveralRunsOpenTheRunsOfTheHeadCommit() async throws {
        reader.detailResult = .success(CodePullRequestFixtures.detail())
        reader.checksResult = .success([
            CodeBrowsingFixtures.run("2", name: "UI Tests", workflow: "u", sha: "head-sha", status: .failed),
            CodeBrowsingFixtures.run("1", name: "Build", workflow: "b", sha: "head-sha", status: .succeeded),
            CodeBrowsingFixtures.run("3", name: "Lint", workflow: "l", sha: "head-sha", status: .succeeded)
        ])
        let sut = makeSUT()

        await sut.load()

        let checks = try XCTUnwrap(sut.uiState.checks)
        XCTAssertEqual(checks.runs.map(\.name), ["Build", "Lint", "UI Tests"], "by name")
        XCTAssertEqual(sut.uiState.checksDestination, .runs)
        XCTAssertEqual(sut.uiState.runsScope, CodeRunsScope(commitSHA: "head-sha"))
        XCTAssertEqual(CodePullRequestCopy.checksTitle(checks), String(localized: "code.pr.checks.failed",
                                                                       defaultValue: "Checks: \(1) of \(3) failed"))
    }

    func testWithoutRunsTheHeadStatusOpensThePullRequestOnItsHost() async {
        reader.detailResult = .success(CodePullRequestFixtures.detail())
        browser.statusesResult = .success(["head-sha": .succeeded])
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(sut.uiState.checks, CodeCommitChecks(runs: [], status: .succeeded))
        XCTAssertEqual(sut.uiState.checksDestination, .web(URL(string: "https://github.com/octo/hello/pull/48")!))
    }

    func testWithoutAnyCINoCard() async {
        reader.detailResult = .success(CodePullRequestFixtures.detail())
        reader.checksResult = .failure(.network)
        browser.statusesResult = .failure(.network)
        let sut = makeSUT()

        await sut.load()

        XCTAssertNil(sut.uiState.checks)
        XCTAssertNil(sut.uiState.checksDestination)
    }

    func testChecksTitles() {
        let passed = CodeCommitChecks(runs: [CodeBrowsingFixtures.run("1", name: "A", workflow: "a", sha: nil, status: .succeeded)],
                                      status: .succeeded)
        XCTAssertEqual(CodePullRequestCopy.checksTitle(passed), String(localized: "code.pr.checks.passed", defaultValue: "All checks passed"))

        let running = CodeCommitChecks(runs: [CodeBrowsingFixtures.run("1", name: "A", workflow: "a", sha: nil, status: .succeeded),
                                              CodeBrowsingFixtures.run("2", name: "B", workflow: "b", sha: nil, status: nil, state: .running)],
                                       status: .running)
        XCTAssertEqual(CodePullRequestCopy.checksTitle(running),
                       String(localized: "code.pr.checks.running", defaultValue: "Checks: \(1) of \(2) running"))

        let statusOnly = CodeCommitChecks(runs: [], status: .cancelled)
        XCTAssertEqual(CodePullRequestCopy.checksTitle(statusOnly), "\(CodeBrowsingCopy.checks): \(CodePipelineStatus.cancelled.title)")
    }

    // MARK: - Conversation

    func testConversationIsFlattenedOldestFirstWithTheThreadsContext() async {
        reader.detailResult = .success(CodePullRequestFixtures.detail())
        let position = CodeReviewLinePosition(path: "Sources/CodeTagsView.swift", oldLine: nil, newLine: 42, side: .new)
        reader.conversationResult = .success([
            CodePullRequestFixtures.thread("review.1", kind: .review,
                                           comments: [CodePullRequestFixtures.comment("r1", at: minutesAgo(60), verdict: .approved)]),
            CodePullRequestFixtures.thread("line.1", kind: .line, position: position, comments: [
                CodePullRequestFixtures.comment("l1", author: "marina-k", at: minutesAgo(40), verdict: .changesRequested),
                CodePullRequestFixtures.comment("l2", author: "ana-lima", at: minutesAgo(12))
            ], resolved: true),
            CodePullRequestFixtures.thread("issue.1", comments: [CodePullRequestFixtures.comment("g1", at: minutesAgo(30), verdict: .pending)])
        ])
        let sut = makeSUT()

        await sut.load()

        let items = sut.uiState.conversation
        XCTAssertEqual(items.map(\.comment.id), ["r1", "l1", "g1", "l2"])
        XCTAssertEqual(sut.uiState.conversationCount, 4)
        XCTAssertEqual(items[0].verdict, .approved)
        XCTAssertEqual(items[1].fileName, "CodeTagsView.swift")
        XCTAssertTrue(items[1].isResolved)
        XCTAssertFalse(items[1].isReply)
        XCTAssertNil(items[2].verdict, "pending is never a badge")
        XCTAssertTrue(items[3].isReply)
        XCTAssertFalse(items[3].isResolved, "resolved shows once, on the thread's first comment")
        XCTAssertEqual(items[3].position?.line, 42)
        XCTAssertEqual(CodePullRequestCopy.location(file: "CodeTagsView.swift", line: 42),
                       String(localized: "code.pr.conversation.line", defaultValue: "\("CodeTagsView.swift") · line \(42)"))
    }

    func testAConversationFailureStaysInItsTab() async {
        reader.detailResult = .success(CodePullRequestFixtures.detail())
        reader.conversationResult = .failure(.offline)
        let sut = makeSUT()

        await sut.load()

        XCTAssertNil(sut.uiState.threads)
        XCTAssertEqual(sut.uiState.conversationError, CodeHostError.offline.message(host: .github))
        XCTAssertNil(sut.uiState.error)
    }

    func testTheFirstVisitHasNoDividerAndIsRemembered() async {
        reader.detailResult = .success(CodePullRequestFixtures.detail())
        reader.conversationResult = .success([CodePullRequestFixtures.thread("t", comments: [CodePullRequestFixtures.comment("c", at: minutesAgo(5))])])
        let sut = makeSUT()

        await sut.load()

        XCTAssertNil(sut.uiState.previousVisit)
        XCTAssertNil(sut.uiState.firstNewItemId)
        let key = TodayPullRequestTarget.readKey(accountId: account.id, repository: repository, number: 48)
        let remembered = await PullRequestCommentsReadStore(storage: storage).lastOpened(key)
        XCTAssertEqual(remembered, now)
    }

    func testTheDividerSitsAboveTheFirstCommentSinceThePreviousVisit() async {
        let key = TodayPullRequestTarget.readKey(accountId: account.id, repository: repository, number: 48)
        await PullRequestCommentsReadStore(storage: storage).markOpened(key, at: minutesAgo(45))
        reader.detailResult = .success(CodePullRequestFixtures.detail())
        reader.conversationResult = .success([
            CodePullRequestFixtures.thread("a", comments: [CodePullRequestFixtures.comment("old", at: minutesAgo(60))]),
            CodePullRequestFixtures.thread("b", comments: [CodePullRequestFixtures.comment("new1", at: minutesAgo(40)),
                                                            CodePullRequestFixtures.comment("new2", at: minutesAgo(12))])
        ])
        let sut = makeSUT()

        await sut.load()
        await sut.refresh()

        XCTAssertEqual(sut.uiState.previousVisit, minutesAgo(45), "a reload keeps the same previous visit")
        XCTAssertEqual(sut.uiState.firstNewItemId, "b|new1")
    }

    /// Regression: the divider sat above the token's user's own comment, as
    /// if it were new.
    func testYourOwnCommentsAreNeverNew() async {
        let key = TodayPullRequestTarget.readKey(accountId: account.id, repository: repository, number: 48)
        await PullRequestCommentsReadStore(storage: storage).markOpened(key, at: minutesAgo(45))
        var mine = CodePullRequestFixtures.comment("mine", author: "octocat", at: minutesAgo(30))
        mine.isViewer = true
        reader.detailResult = .success(CodePullRequestFixtures.detail())
        reader.conversationResult = .success([
            CodePullRequestFixtures.thread("a", comments: [CodePullRequestFixtures.comment("old", at: minutesAgo(60)), mine]),
            CodePullRequestFixtures.thread("b", comments: [CodePullRequestFixtures.comment("theirs", at: minutesAgo(12))])
        ])
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(sut.uiState.firstNewItemId, "b|theirs", "the divider skips your own comment")
    }

    func testOnlyYourOwnCommentsSinceThePreviousVisitPlaceNoDivider() async {
        let key = TodayPullRequestTarget.readKey(accountId: account.id, repository: repository, number: 48)
        await PullRequestCommentsReadStore(storage: storage).markOpened(key, at: minutesAgo(45))
        var mine = CodePullRequestFixtures.comment("mine", author: "octocat", at: minutesAgo(10))
        mine.isViewer = true
        reader.detailResult = .success(CodePullRequestFixtures.detail())
        reader.conversationResult = .success([
            CodePullRequestFixtures.thread("a", comments: [CodePullRequestFixtures.comment("old", at: minutesAgo(60)), mine])
        ])
        let sut = makeSUT()

        await sut.load()

        XCTAssertNil(sut.uiState.firstNewItemId)
    }

    func testTheReadKeyIsSharedWithTodaysCommentsScreen() {
        let target = TodayPullRequestTarget(repository: repository, accountId: account.id, number: 48, title: nil)
        XCTAssertEqual(target.readKey, TodayPullRequestTarget.readKey(accountId: account.id, repository: repository, number: 48))
        XCTAssertEqual(target.readKey, "gh-1.\(repository.id).48", "stored keys must never change")
    }

    // MARK: - Tabs

    func testSelectingATabIsTrackedOnce() {
        let sut = makeSUT()

        sut.selectTab(.conversation)
        sut.selectTab(.conversation)

        XCTAssertEqual(sut.uiState.tab, .conversation)
        let taps = analytics.taps(of: .pullRequestTab)
        XCTAssertEqual(taps.count, 1)
        XCTAssertEqual(taps.first?.parameters[AnalyticsParameterKey.tab], .string("conversation"))
        XCTAssertEqual(taps.first?.parameters[AnalyticsParameterKey.screenName], .string("code_pull_request_detail"))
    }

    func testTabTitlesCountTheComments() {
        XCTAssertEqual(CodePullRequestCopy.tabTitle(.conversation, count: 3), "\(CodePullRequestCopy.tabTitle(.conversation)) · 3")
        XCTAssertEqual(CodePullRequestCopy.filesChanged(count: nil), CodePullRequestCopy.filesChanged)
    }

    // MARK: - Byline

    func testBylineNamesTheReferenceAndTheAuthor() {
        var state = CodePullRequestDetailUiState(repository: CodeHostFixtures.repository(.gitlab), account: account, pull: seed)
        XCTAssertEqual(CodePullRequestDetailView<CodePullRequestDetailViewModel>.byline(state), "!48 · ana-lima")
        state.detail = CodePullRequestFixtures.detail()
        state.detail?.createdAt = nil
        state.detail?.authorDisplayName = "Ana Lima"
        XCTAssertEqual(CodePullRequestDetailView<CodePullRequestDetailViewModel>.byline(state), "!48 · Ana Lima")
    }
}
