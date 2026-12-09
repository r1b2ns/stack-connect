import XCTest
import StackProtocols
@testable import StackConnect

/// The Runs list (code navigation, phase 4): the first page, the filter
/// chips (Failed, Running, Mine with the token's user), paging with the
/// host's cursor, the branch / commit scope, analytics and the failure paths.
@MainActor
final class CodeRunsViewModelTests: XCTestCase {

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

    private func makeSUT(scope: CodeRunsScope = .repository, account: AccountModel? = nil) -> CodeRunsViewModel {
        CodeRunsViewModel(repository: repository, account: account ?? self.account(), scope: scope,
                          storage: storage, keychain: keychain, analytics: analytics, providers: factory)
    }

    private func runs(_ range: Range<Int>, status: CodePipelineConclusion? = .succeeded) -> [CodePipelineRun] {
        range.map { CodeBrowsingFixtures.run("r\($0)", name: "CI", workflow: "ci", sha: "sha\($0)", status: status) }
    }

    // MARK: - First page

    func testLoadReadsTheFirstPageOfEveryRun() async {
        browser.runPages[MockCodeHostBrowser.runsKey()] = .success(CodePage(items: runs(0..<3), nextCursor: "2"))
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(browser.runsCalls, [CodeRunFilter()])
        XCTAssertEqual(browser.runsCursors, [nil])
        XCTAssertEqual(sut.uiState.runs.map(\.id), ["r0", "r1", "r2"])
        XCTAssertTrue(sut.uiState.hasMore)
        XCTAssertTrue(sut.uiState.hasLoaded)
        XCTAssertNil(sut.uiState.error)
    }

    func testLoadIsOnceRefreshIsTracked() async {
        let sut = makeSUT()

        await sut.load()
        await sut.load()
        await sut.refresh()

        XCTAssertEqual(browser.runsCalls.count, 2)
        let event = analytics.actions(of: .refresh).first
        XCTAssertEqual(event?.parameters["screen_name"], .string("code_runs"))
    }

    func testFirstPageErrorShowsTheHostsMessage() async {
        browser.runsResult = .failure(.rateLimited(retryAfter: nil))
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(sut.uiState.error, CodeHostError.rateLimited(retryAfter: nil).message(host: .github))
        XCTAssertTrue(sut.uiState.runs.isEmpty)
        XCTAssertTrue(sut.uiState.hasLoaded)
    }

    func testMissingCredentialsSayIt() async {
        let sut = makeSUT(account: account(withToken: false))

        await sut.load()

        XCTAssertEqual(sut.uiState.error, CodeBrowsingCopy.noCredentials)
        XCTAssertTrue(browser.runsCalls.isEmpty)
    }

    // MARK: - Coming back (phase 6)

    /// Regression: back from a run detail, the list kept the old statuses
    /// until a pull to refresh. Every appearance after the first reads the
    /// first page again, merged: updated and new runs on top, the pages
    /// loaded past it kept, nothing tracked.
    func testComingBackReadsTheFirstPageAgainAndKeepsTheLaterPages() async {
        let page1 = runs(0..<3, status: .failed)
        browser.runPages[MockCodeHostBrowser.runsKey()] = .success(CodePage(items: page1, nextCursor: "3"))
        browser.runPages[MockCodeHostBrowser.runsKey(cursor: "3")] = .success(CodePage(items: runs(3..<5), nextCursor: nil))
        let sut = makeSUT()
        await sut.appear()
        await sut.loadMore()
        XCTAssertEqual(sut.uiState.runs.map(\.id), ["r0", "r1", "r2", "r3", "r4"])

        // r0 was restarted (running now), r9 is new: r2 moved to page 2.
        let restarted = CodeBrowsingFixtures.run("r0", name: "CI", workflow: "ci", sha: "sha0", status: nil, state: .running)
        let new = CodeBrowsingFixtures.run("r9", name: "CI", workflow: "ci", sha: "sha9", status: nil, state: .queued)
        browser.runPages[MockCodeHostBrowser.runsKey()] = .success(CodePage(items: [new, restarted, page1[1]], nextCursor: "3"))
        await sut.appear()

        XCTAssertEqual(sut.uiState.runs.map(\.id), ["r9", "r0", "r1", "r2", "r3", "r4"])
        XCTAssertEqual(sut.uiState.runs[1].status, .running)
        XCTAssertNil(sut.uiState.nextCursor, "The pages already read stay read")
        XCTAssertEqual(browser.runsCursors, [nil, "3", nil])
        XCTAssertTrue(analytics.actions(of: .refresh).isEmpty, "Not a pull to refresh")
    }

    func testComingBackShowsNoLoadingStateAndKeepsTheRunsMeanwhile() async throws {
        browser.runsResult = .success(CodePage(items: runs(0..<2), nextCursor: nil))
        let sut = makeSUT()
        await sut.appear()
        browser.runsDelayNanoseconds = 300_000_000

        let reload = Task { await sut.appear() }
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertFalse(sut.uiState.isLoading)
        XCTAssertEqual(sut.uiState.runs.map(\.id), ["r0", "r1"])
        await reload.value
        XCTAssertEqual(browser.runsCalls.count, 2)
    }

    func testComingBackDropsTheRunsThatLeftTheFilter() async {
        browser.runPages[MockCodeHostBrowser.runsKey(status: .failed)] = .success(CodePage(items: runs(5..<7, status: .failed), nextCursor: nil))
        let sut = makeSUT()
        await sut.appear()
        await sut.setFilter(.failed)
        XCTAssertEqual(sut.uiState.runs.map(\.id), ["r5", "r6"])

        // r5 was restarted: no longer failed.
        browser.runPages[MockCodeHostBrowser.runsKey(status: .failed)] = .success(CodePage(items: runs(6..<7, status: .failed), nextCursor: nil))
        await sut.appear()

        XCTAssertEqual(sut.uiState.runs.map(\.id), ["r6"])
    }

    func testComingBackKeepsTheListWhenTheReadFails() async {
        browser.runsResult = .success(CodePage(items: runs(0..<2), nextCursor: nil))
        let sut = makeSUT()
        await sut.appear()

        browser.runsResult = .failure(.rateLimited(retryAfter: nil))
        await sut.appear()

        XCTAssertEqual(sut.uiState.runs.map(\.id), ["r0", "r1"])
        XCTAssertNil(sut.uiState.error)
    }

    func testTheFirstAppearanceLoads() async {
        browser.runsResult = .success(CodePage(items: runs(0..<2), nextCursor: nil))
        let sut = makeSUT()

        await sut.appear()

        XCTAssertEqual(sut.uiState.runs.map(\.id), ["r0", "r1"])
        XCTAssertTrue(sut.uiState.hasLoaded)
        XCTAssertEqual(browser.runsCalls.count, 1)
    }

    // MARK: - Filters

    func testFailedAndRunningFiltersAskTheHostAndAreTracked() async {
        browser.runPages[MockCodeHostBrowser.runsKey(status: .failed)] = .success(CodePage(items: runs(5..<6, status: .failed), nextCursor: nil))
        browser.runPages[MockCodeHostBrowser.runsKey(status: .inProgress)] = .success(CodePage(items: runs(7..<9, status: nil), nextCursor: nil))
        let sut = makeSUT()
        await sut.load()

        await sut.setFilter(.failed)
        XCTAssertEqual(sut.uiState.runs.map(\.id), ["r5"])
        await sut.setFilter(.running)
        XCTAssertEqual(sut.uiState.runs.map(\.id), ["r7", "r8"])
        await sut.setFilter(.running)

        XCTAssertEqual(browser.runsCalls.map(\.status), [nil, .failed, .inProgress], "the same chip again reads nothing")
        let kinds = analytics.taps(of: .runFilter).map { $0.parameters[AnalyticsParameterKey.kind] }
        XCTAssertEqual(kinds, [.string("failed"), .string("running")])
        XCTAssertEqual(analytics.taps(of: .runFilter).first?.parameters["screen_name"], .string("code_runs"))
    }

    func testMineAsksForTheTokensUser() async {
        let sut = makeSUT()
        await sut.load()

        await sut.setFilter(.mine)

        XCTAssertEqual(browser.runsCalls.last?.requestedBy?.login, "octocat")
        XCTAssertEqual(sut.uiState.user?.login, "octocat")
    }

    func testMineWithoutAKnownUserShowsNothing() async {
        provider.user = .failure(.network)
        let sut = makeSUT()
        await sut.load()

        await sut.setFilter(.mine)

        XCTAssertEqual(browser.runsCalls.count, 1, "nothing could match: no call")
        XCTAssertTrue(sut.uiState.runs.isEmpty)
        XCTAssertNil(sut.uiState.error)
    }

    func testChangingTheFilterClearsTheOldRunsAndCursor() async {
        browser.runPages[MockCodeHostBrowser.runsKey()] = .success(CodePage(items: runs(0..<3), nextCursor: "2"))
        browser.runPages[MockCodeHostBrowser.runsKey(status: .failed)] = .failure(.offline)
        let sut = makeSUT()
        await sut.load()

        await sut.setFilter(.failed)

        XCTAssertTrue(sut.uiState.runs.isEmpty)
        XCTAssertFalse(sut.uiState.hasMore)
        XCTAssertEqual(sut.uiState.error, CodeHostError.offline.message(host: .github))
    }

    // MARK: - Scope

    func testBranchAndCommitScopeNarrowEveryFilter() async {
        let sut = makeSUT(scope: CodeRunsScope(branch: "feature/x", commitSHA: "abcdef0123"))

        await sut.load()
        await sut.setFilter(.failed)

        XCTAssertEqual(browser.runsCalls, [
            CodeRunFilter(branch: "feature/x", commitSHA: "abcdef0123"),
            CodeRunFilter(branch: "feature/x", status: .failed, commitSHA: "abcdef0123")
        ])
        XCTAssertEqual(sut.uiState.shortSHA, "abcdef0")
    }

    func testATagScopeAsksForTheTagsRunsAndRunsOnTheTag() async {
        let sut = makeSUT(scope: CodeRunsScope(ref: .tag("v2.6.0")))

        await sut.load()
        await sut.setFilter(.failed)

        XCTAssertEqual(browser.runsCalls.map(\.ref), [.tag("v2.6.0"), .tag("v2.6.0")],
                       "Azure DevOps reads refs/tags/ from the filter's kind")
        XCTAssertEqual(browser.runsCalls.last?.status, .failed)
        XCTAssertEqual(sut.uiState.runRef, .tag("v2.6.0"), "The run sheet starts on the tag")
    }

    func testWithoutScopeTheRunSheetStartsOnTheDefaultBranch() {
        XCTAssertEqual(makeSUT().uiState.runRef, .branch("main"))
    }

    // MARK: - Paging

    func testTheLastRowLoadsTheNextPageOnce() async {
        browser.runPages[MockCodeHostBrowser.runsKey()] = .success(CodePage(items: runs(0..<3), nextCursor: "2"))
        browser.runPages[MockCodeHostBrowser.runsKey(cursor: "2")] = .success(CodePage(items: runs(2..<5), nextCursor: nil))
        let sut = makeSUT()
        await sut.load()

        await sut.loadMoreIfNeeded(after: sut.uiState.runs[0])
        XCTAssertEqual(browser.runsCursors, [nil], "not the last row")
        await sut.loadMoreIfNeeded(after: sut.uiState.runs[2])
        await sut.loadMoreIfNeeded(after: sut.uiState.runs[4])

        XCTAssertEqual(browser.runsCursors, [nil, "2"])
        XCTAssertEqual(sut.uiState.runs.map(\.id), ["r0", "r1", "r2", "r3", "r4"], "a run on both pages once")
        XCTAssertFalse(sut.uiState.hasMore)
    }

    func testANextPageErrorKeepsTheLoadedRuns() async {
        browser.runPages[MockCodeHostBrowser.runsKey()] = .success(CodePage(items: runs(0..<2), nextCursor: "2"))
        browser.runPages[MockCodeHostBrowser.runsKey(cursor: "2")] = .failure(.server(statusCode: 502))
        let sut = makeSUT()
        await sut.load()

        await sut.loadMore()

        XCTAssertEqual(sut.uiState.runs.count, 2)
        XCTAssertEqual(sut.uiState.loadMoreError, CodeHostError.server(statusCode: 502).message(host: .github))
        await sut.loadMoreIfNeeded(after: sut.uiState.runs[1])
        XCTAssertEqual(browser.runsCursors, [nil, "2"], "no automatic retry after an error")
    }

    func testAnEmptyPageWithMoreCanBeLoadedOnDemand() async {
        // Azure DevOps picks a commit's runs on device: a page can be empty.
        browser.runPages[MockCodeHostBrowser.runsKey()] = .success(CodePage(items: [], nextCursor: "token"))
        browser.runPages[MockCodeHostBrowser.runsKey(cursor: "token")] = .success(CodePage(items: runs(0..<1), nextCursor: nil))
        let sut = makeSUT(scope: CodeRunsScope(commitSHA: "sha0"))
        await sut.load()
        XCTAssertTrue(sut.uiState.runs.isEmpty)
        XCTAssertTrue(sut.uiState.hasMore)

        await sut.loadMore()

        XCTAssertEqual(sut.uiState.runs.map(\.id), ["r0"])
    }

    // MARK: - Row

    func testTriggerWords() {
        func trigger(_ kind: CodePipelineTrigger?, author: String? = "octocat", pull: Int? = nil,
                     host: CodeHostKind = .github) -> String? {
            var run = CodeBrowsingFixtures.run("1", name: "CI", workflow: "ci", sha: nil, status: .succeeded)
            run.trigger = kind
            run.author = author
            run.pullRequestNumber = pull
            return CodeBrowsingCopy.trigger(of: run, host: host)
        }
        XCTAssertEqual(trigger(.push), "push by octocat")
        XCTAssertEqual(trigger(.pullRequest, pull: 121), "PR #121 by octocat")
        // Regression: GitLab writes a merge request as "!121", not "PR #121".
        XCTAssertEqual(trigger(.pullRequest, pull: 121, host: .gitlab), "!121 by octocat")
        XCTAssertEqual(trigger(.pullRequest, pull: 121, host: .azureDevOps), "PR #121 by octocat")
        XCTAssertEqual(trigger(.pullRequest, author: nil), "PR")
        XCTAssertEqual(trigger(.manual, author: nil), "manual")
        XCTAssertEqual(trigger(.schedule), "scheduled", "a schedule's actor isn't who started it")
        XCTAssertEqual(trigger(.other), "by octocat")
        XCTAssertNil(trigger(nil, author: nil))
    }
}
