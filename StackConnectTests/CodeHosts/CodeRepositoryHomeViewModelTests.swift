import XCTest
import StackProtocols
@testable import StackConnect

/// The repository home of code navigation (flag `codeBrowsing`): the cached
/// summary first, the selected branch's latest run and recent commits (with
/// their CI, best effort), the open pull request count, picking another
/// branch from Branches, and the failure paths.
@MainActor
final class CodeRepositoryHomeViewModelTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var provider: MockCodeHostProvider!
    private var browser: MockCodeHostBrowser!
    private var factory: MockCodeBrowsingProviderFactory!

    private let repository = CodeHostFixtures.repository(path: "octo/hello", id: "1", branch: "main")

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        provider = MockCodeHostProvider(host: .github)
        browser = MockCodeHostBrowser()
        factory = MockCodeBrowsingProviderFactory(provider: provider, browser: browser)
    }

    override func tearDown() async throws {
        storage = nil
        keychain = nil
        analytics = nil
        provider = nil
        browser = nil
        factory = nil
        try await super.tearDown()
    }

    private func account(withToken: Bool = true) -> AccountModel {
        let account = CodeHostFixtures.account(.github, id: "gh-1")
        if withToken {
            CodeHostCredentials(host: .github, token: "t").save(accountId: account.id, keychain: keychain)
        }
        return account
    }

    private func makeSUT(_ repository: CodeRepository? = nil, account: AccountModel? = nil) -> CodeRepositoryHomeViewModel {
        CodeRepositoryHomeViewModel(repository: repository ?? self.repository, account: account ?? self.account(),
                                    storage: storage, keychain: keychain, analytics: analytics, providers: factory)
    }

    private func page(_ range: Range<Int>, next: String? = nil) -> Result<CodePage<CodeCommit>, CodeHostError> {
        .success(CodePage(items: CodeBrowsingFixtures.commits(range), nextCursor: next))
    }

    // MARK: - Load

    func testLoadShowsTheDefaultBranchRunRecentCommitsAndPullRequestCount() async {
        provider.runs[repository.id] = .success(CodeHostFixtures.run(.failed))
        provider.pullRequests[repository.id] = .success([CodeHostFixtures.pull(1), CodeHostFixtures.pull(2)])
        browser.commitPages["main@"] = page(0..<5, next: "2")
        let commits = CodeBrowsingFixtures.commits(0..<3)
        browser.statusesResult = .success([commits[0].sha: .failed, commits[1].sha: .succeeded])
        let sut = makeSUT()

        await sut.load()

        let state = sut.uiState
        XCTAssertEqual(state.refName, "main")
        XCTAssertEqual(state.ref, .branch("main"))
        XCTAssertEqual(state.latestRun?.status, .failed)
        XCTAssertNil(state.runError)
        XCTAssertEqual(state.recentCommits.map(\.sha), commits.map(\.sha))
        XCTAssertEqual(state.ci(of: commits[0]), .status(.failed))
        XCTAssertEqual(state.ci(of: commits[1]), .status(.succeeded))
        XCTAssertEqual(state.ci(of: commits[2]), CodeCommitCIState.none)
        XCTAssertEqual(state.pullRequestCount?.count, 2)
        XCTAssertTrue(state.hasLoaded)
        XCTAssertTrue(state.hasLoadedRun)
        XCTAssertTrue(state.hasLoadedCommits)
        XCTAssertEqual(browser.commitsCalls, ["main@"])
        XCTAssertEqual(browser.statusCalls.first?.shas, commits.map(\.sha))
        XCTAssertEqual(browser.statusCalls.first?.branch, "main")
    }

    func testLoadRunsOnceAndRefreshReadsAgainTracked() async {
        browser.commitPages["main@"] = page(0..<2)
        let sut = makeSUT()

        await sut.load()
        await sut.load()
        XCTAssertEqual(browser.commitsCalls.count, 1)

        await sut.refresh()
        XCTAssertEqual(browser.commitsCalls.count, 2)
        XCTAssertEqual(analytics.results(of: .refresh), [.success])
    }

    func testCachedSummaryShowsFirstAndStaysWhenTheHostFails() async throws {
        let cached = CodeHostFixtures.run(.succeeded)
        let summary = CodeRepositorySummary(latestRun: cached, openPullRequestCount: 4,
                                            loadedAt: Date(timeIntervalSince1970: 1_700_000_000),
                                            openPullRequestCountIsLowerBound: false)
        let account = account()
        try await storage.save(CodeRepositoryListCache(accountId: account.id, repositories: [repository],
                                                       summaries: [repository.id: summary],
                                                       fetchedAt: Date(timeIntervalSince1970: 1_700_000_000)),
                               id: CodeRepositoryListCache.storageId(accountId: account.id))
        provider.runs[repository.id] = .failure(.offline)
        provider.pullRequestCounts[repository.id] = .failure(.offline)
        let sut = makeSUT(account: account)

        await sut.load()

        XCTAssertEqual(sut.uiState.latestRun, cached)
        XCTAssertEqual(sut.uiState.pullRequestCount?.count, 4)
        XCTAssertEqual(sut.uiState.runError, CodeHostError.offline.message(host: .github))
    }

    func testCommitsFailureKeepsTheRun() async {
        provider.runs[repository.id] = .success(CodeHostFixtures.run(.succeeded))
        browser.commitPages["main@"] = .failure(.missingScope)
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(sut.uiState.latestRun?.status, .succeeded)
        XCTAssertEqual(sut.uiState.commitsError, CodeHostError.missingScope.message(host: .github))
        XCTAssertTrue(sut.uiState.recentCommits.isEmpty)
    }

    func testFailedStatusLookupLeavesNoMarks() async {
        browser.commitPages["main@"] = page(0..<2)
        browser.statusesResult = .failure(.rateLimited(retryAfter: nil))
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(sut.uiState.recentCommits.count, 2)
        XCTAssertNil(sut.uiState.commitsError)
        XCTAssertEqual(sut.uiState.ci(of: CodeBrowsingFixtures.commit(0)), .unknown)
    }

    func testWithoutATokenSaysSo() async {
        let sut = makeSUT(account: account(withToken: false))

        await sut.load()

        XCTAssertEqual(sut.uiState.runError, CodeBrowsingCopy.noCredentials)
        XCTAssertEqual(sut.uiState.commitsError, CodeBrowsingCopy.noCredentials)
        XCTAssertTrue(sut.uiState.hasLoaded)
        XCTAssertTrue(browser.commitsCalls.isEmpty)
    }

    func testEmptyRepositoryHasNoBranchAndReadsNoCommits() async {
        let empty = CodeHostFixtures.repository(path: "octo/empty", id: "9", branch: nil)
        let sut = makeSUT(empty)

        await sut.load()

        XCTAssertNil(sut.uiState.ref)
        XCTAssertTrue(sut.uiState.hasLoadedRun)
        XCTAssertTrue(sut.uiState.hasLoadedCommits)
        XCTAssertTrue(browser.commitsCalls.isEmpty)
        XCTAssertEqual(provider.runCalls, 0)
    }

    // MARK: - Branch

    func testPickingABranchReloadsItsRunAndCommits() async {
        browser.commitPages["main@"] = page(0..<3)
        browser.commitPages["feature/x@"] = page(10..<12)
        let sut = makeSUT()
        await sut.load()

        sut.refSelection.select(.branch("feature/x"))
        XCTAssertEqual(sut.uiState.refName, "feature/x")
        XCTAssertTrue(sut.uiState.recentCommits.isEmpty, "the old branch's commits are cleared at once")
        await sut.branchTask?.value

        XCTAssertEqual(sut.uiState.recentCommits.map(\.sha), CodeBrowsingFixtures.commits(10..<12).map(\.sha))
        XCTAssertEqual(browser.commitsCalls, ["main@", "feature/x@"])
        XCTAssertEqual(provider.runCalls, 2)
        XCTAssertTrue(sut.uiState.hasLoadedCommits)
    }

    func testPickingTheSameBranchDoesNothing() async {
        browser.commitPages["main@"] = page(0..<3)
        let sut = makeSUT()
        await sut.load()

        sut.refSelection.select(.branch("main"))

        XCTAssertNil(sut.branchTask)
        XCTAssertEqual(browser.commitsCalls, ["main@"])
    }

    // MARK: - Tag

    func testPickingATagReloadsItsRunAndCommitsAsATag() async {
        browser.commitPages["main@"] = page(0..<3)
        browser.commitPages["v2.6.0@"] = page(20..<23)
        let tagged = CodeBrowsingFixtures.commits(20..<23)
        browser.statusesResult = .success([tagged[0].sha: .succeeded])
        let sut = makeSUT()
        await sut.load()
        provider.runs[repository.id] = .success(CodeHostFixtures.run(.succeeded))

        sut.refSelection.select(.tag("v2.6.0"))
        XCTAssertEqual(sut.uiState.ref, .tag("v2.6.0"))
        XCTAssertEqual(sut.uiState.refName, "v2.6.0")
        XCTAssertNil(sut.uiState.latestRun, "the branch's run is cleared at once")
        await sut.branchTask?.value

        XCTAssertEqual(sut.uiState.recentCommits.map(\.sha), tagged.map(\.sha))
        XCTAssertEqual(sut.uiState.ci(of: tagged[0]), .status(.succeeded))
        XCTAssertNotNil(sut.uiState.latestRun, "the tag's latest run")
        XCTAssertEqual(provider.runRefs.last, .tag("v2.6.0"), "the run is read for the tag, not a branch")
        XCTAssertEqual(browser.commitRefs.last, .tag("v2.6.0"))
        XCTAssertEqual(browser.statusRefs.last, .tag("v2.6.0"))
        XCTAssertNil(sut.refSelection.branch, "Branches checks no branch while a tag is shown")
    }

    func testPickingABranchAfterATagGoesBackToABranch() async {
        browser.commitPages["main@"] = page(0..<3)
        browser.commitPages["v2.6.0@"] = page(20..<23)
        let sut = makeSUT()
        await sut.load()
        sut.refSelection.select(.tag("v2.6.0"))
        await sut.branchTask?.value

        sut.refSelection.select(.branch("main"))
        await sut.branchTask?.value

        XCTAssertEqual(sut.uiState.ref, .branch("main"))
        XCTAssertEqual(sut.uiState.recentCommits.map(\.sha), CodeBrowsingFixtures.commits(0..<3).map(\.sha))
        XCTAssertEqual(provider.runRefs.last, .branch("main"))
    }

    // MARK: - Menu

    func testMenuAlwaysListsTagsInApp() {
        // GitHub: Releases and Contributors too (`CodeRepositoryExtrasTests`).
        // The board's order; Issues only with `codeIssues` (`CodeIssuesViewModelTests`).
        XCTAssertEqual(makeSUT().uiState.menuItems, [.pullRequests, .runs, .releases, .commits, .branches, .tags, .contributors])

        var noPage = repository
        noPage.webURL = nil
        XCTAssertTrue(makeSUT(noPage).uiState.menuItems.contains(.tags),
                      "Tags is a screen of the app now, not the host's page")
    }

    // MARK: - Runs row

    func testTheRunsRowCountsTheLiveRunsOfEveryBranch() async {
        browser.runPages[MockCodeHostBrowser.runsKey(status: .inProgress)] = .success(CodePage(items: [
            CodeBrowsingFixtures.run("1", name: "CI", workflow: "ci", sha: "a", status: nil, state: .running),
            CodeBrowsingFixtures.run("2", name: "CI", workflow: "ci", sha: "b", status: nil, state: .queued)
        ], nextCursor: nil))
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(sut.uiState.runningCount, 2)
        XCTAssertEqual(browser.runsCalls, [CodeRunFilter(status: .inProgress)], "every branch, one listing")
        XCTAssertEqual(CodeBrowsingCopy.runningCount(2), "2 running")
    }

    func testAFailedRunningCountLeavesTheRowWithoutValue() async {
        browser.runsResult = .failure(.missingScope)
        let sut = makeSUT()

        await sut.load()

        XCTAssertNil(sut.uiState.runningCount)
        XCTAssertNil(sut.uiState.runError, "the run card doesn't depend on it")
    }

    func testHostWordsForRuns() {
        XCTAssertEqual(CodeHostKind.github.runsMenuTitle, "Runs (Actions)")
        XCTAssertEqual(CodeHostKind.github.runsTitle, "Runs")
        XCTAssertEqual(CodeHostKind.gitlab.runsMenuTitle, "Pipelines")
        XCTAssertEqual(CodeHostKind.azureDevOps.runsTitle, "Pipelines")
        XCTAssertEqual(CodeHostKind.gitlab.branchRunsTitle, "Pipelines of This Branch")
    }
}
