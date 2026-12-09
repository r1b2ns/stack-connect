import XCTest
import StackProtocols
@testable import StackConnect

/// Commit detail (code navigation, phases 3 and 4): the commit read once,
/// the checks card from the commit's runs (`CodeRunFilter.commitSHA`, else
/// the commit's combined status, else nothing; several runs open the Runs
/// list scoped to the commit), copying the full SHA, the line counts per host, and the
/// failure paths.
@MainActor
final class CodeCommitDetailViewModelTests: XCTestCase {

    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var provider: MockCodeHostProvider!
    private var browser: MockCodeHostBrowser!
    private var factory: MockCodeBrowsingProviderFactory!
    private var pasteboard: MockCodePasteboard!

    private let repository = CodeHostFixtures.repository(path: "octo/hello", id: "1", branch: "main")
    private let detail = CodeBrowsingFixtures.detail()
    private var sha: String { detail.sha }

    override func setUp() async throws {
        try await super.setUp()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        provider = MockCodeHostProvider(host: .github)
        browser = MockCodeHostBrowser()
        factory = MockCodeBrowsingProviderFactory(provider: provider, browser: browser)
        pasteboard = MockCodePasteboard()
    }

    override func tearDown() async throws {
        keychain = nil
        analytics = nil
        provider = nil
        browser = nil
        factory = nil
        pasteboard = nil
        try await super.tearDown()
    }

    private func account(withToken: Bool = true) -> AccountModel {
        let account = CodeHostFixtures.account(.github, id: "gh-1")
        if withToken {
            CodeHostCredentials(host: .github, token: "t").save(accountId: account.id, keychain: keychain)
        }
        return account
    }

    private func makeSUT(branch: String? = "main", account: AccountModel? = nil,
                         copiedDuration: Duration = .seconds(60)) -> CodeCommitDetailViewModel {
        CodeCommitDetailViewModel(commit: detail.commit, repository: repository, account: account ?? self.account(), branch: branch,
                                  keychain: keychain, analytics: analytics, providers: factory, pasteboard: pasteboard,
                                  copiedDuration: copiedDuration)
    }

    // MARK: - Commit

    func testShowsTheRowUntilTheDetailArrives() {
        let sut = makeSUT()

        XCTAssertEqual(sut.uiState.title, detail.commit.title)
        XCTAssertEqual(sut.uiState.shortSHA, String(sha.prefix(7)))
        XCTAssertNil(sut.uiState.message)
        XCTAssertTrue(sut.uiState.files.isEmpty)
        XCTAssertFalse(sut.uiState.showsLineCounts)
    }

    func testLoadsTheCommitOnce() async {
        browser.detailResult = .success(detail)
        let sut = makeSUT()

        await sut.load()
        await sut.load()

        XCTAssertEqual(browser.detailCalls, [sha])
        XCTAssertEqual(sut.uiState.message, "The grid used two columns.")
        XCTAssertEqual(sut.uiState.author, "octocat", "the login before the name")
        XCTAssertEqual(sut.uiState.parentShortSHAs, [String(format: "%040d", 6).prefix(7)].map(String.init))
        XCTAssertEqual(sut.uiState.files.map(\.path), detail.files.map(\.path))
        XCTAssertTrue(sut.uiState.showsLineCounts)
        XCTAssertEqual(sut.uiState.webURL?.absoluteString, "https://example.com/commit/\(sha)")
        XCTAssertNil(sut.uiState.error)
        XCTAssertTrue(sut.uiState.hasLoaded)
        XCTAssertFalse(sut.uiState.isLoading)
    }

    func testAzureDevOpsHidesTheLineCounts() async {
        let files = [CodeBrowsingFixtures.file("a.swift", additions: nil, deletions: nil),
                     CodeBrowsingFixtures.file("b.swift", additions: nil, deletions: nil)]
        browser.detailResult = .success(CodeBrowsingFixtures.detail(files: files))
        let sut = makeSUT()

        await sut.load()

        XCTAssertFalse(sut.uiState.showsLineCounts)
    }

    func testFailureShowsTheHostMessage() async {
        browser.detailResult = .failure(.rateLimited(retryAfter: nil))
        let sut = makeSUT()

        await sut.refresh()

        XCTAssertNil(sut.uiState.detail)
        XCTAssertEqual(sut.uiState.error, CodeHostError.rateLimited(retryAfter: nil).message(host: .github))
        XCTAssertEqual(analytics.results(of: .refresh), [.failure])
    }

    func testRefreshAfterAFailureClearsTheError() async {
        browser.detailResult = .failure(.offline)
        let sut = makeSUT()
        await sut.load()
        XCTAssertNotNil(sut.uiState.error)

        browser.detailResult = .success(detail)
        await sut.refresh()

        XCTAssertNil(sut.uiState.error)
        XCTAssertNotNil(sut.uiState.detail)
        XCTAssertEqual(analytics.results(of: .refresh), [.success])
    }

    func testWithoutATokenSaysSo() async {
        let sut = makeSUT(account: account(withToken: false))

        await sut.load()

        XCTAssertEqual(sut.uiState.error, CodeBrowsingCopy.noCredentials)
        XCTAssertTrue(browser.detailCalls.isEmpty)
    }

    // MARK: - Checks

    func testChecksAreTheLatestRunOfEachWorkflowOfTheCommit() async {
        browser.detailResult = .success(detail)
        let older = Date(timeIntervalSince1970: 1_000)
        let newer = Date(timeIntervalSince1970: 2_000)
        browser.runsResult = .success(CodePage(items: [
            CodeBrowsingFixtures.run("1", name: "UI Tests", workflow: "ui", sha: sha, status: .failed, startedAt: older),
            CodeBrowsingFixtures.run("2", name: "UI Tests", workflow: "ui", sha: sha, status: .succeeded, startedAt: newer),
            CodeBrowsingFixtures.run("3", name: "Build", workflow: "build", sha: sha.uppercased(), status: nil, state: .running),
            CodeBrowsingFixtures.run("4", name: "Lint", workflow: "lint", sha: "other", status: .failed)
        ], nextCursor: nil))
        let sut = makeSUT(branch: "feature/x")

        await sut.load()

        XCTAssertEqual(browser.runsCalls, [CodeRunFilter(branch: "feature/x", commitSHA: sha)])
        XCTAssertEqual(sut.uiState.checks?.runs.map(\.id), ["3", "2"], "by name, the latest UI Tests run only")
        XCTAssertEqual(sut.uiState.checks?.status, .running)
        XCTAssertEqual(sut.uiState.checksDestination, .runs, "several runs: the Runs list of the commit")
        XCTAssertTrue(browser.statusCalls.isEmpty)
    }

    func testOneRunOpensTheRunDetail() async {
        browser.detailResult = .success(detail)
        let run = CodeBrowsingFixtures.run("9", name: "Build", workflow: "build", sha: sha, status: .succeeded)
        browser.runsResult = .success(CodePage(items: [run], nextCursor: nil))
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(sut.uiState.checks?.status, .succeeded)
        XCTAssertEqual(sut.uiState.checksDestination, .run(run))
    }

    func testWithoutRunsTheCommitStatusIsUsed() async {
        browser.detailResult = .success(detail)
        browser.statusesResult = .success([sha: .failed])
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(browser.statusCalls.first?.shas, [sha])
        XCTAssertNil(browser.statusCalls.first?.branch, "looked up per commit")
        XCTAssertEqual(sut.uiState.checks, CodeCommitChecks(runs: [], status: .failed))
        XCTAssertEqual(sut.uiState.checksDestination, .web(URL(string: "https://example.com/commit/\(sha)")!))
    }

    func testWithoutABranchTheCommitsRunsAreStillListed() async {
        browser.detailResult = .success(detail)
        let run = CodeBrowsingFixtures.run("9", name: "Build", workflow: "build", sha: sha, status: .succeeded)
        browser.runsResult = .success(CodePage(items: [run], nextCursor: nil))
        let sut = makeSUT(branch: nil)

        await sut.load()

        XCTAssertEqual(browser.runsCalls, [CodeRunFilter(commitSHA: sha)], "any branch, this commit")
        XCTAssertEqual(sut.uiState.checksDestination, .run(run))
        XCTAssertTrue(browser.statusCalls.isEmpty)
    }

    func testWithoutABranchAndNoRunTheStatusIsLookedUp() async {
        browser.detailResult = .success(detail)
        browser.statusesResult = .success([sha: .succeeded])
        let sut = makeSUT(branch: nil)

        await sut.load()

        XCTAssertEqual(sut.uiState.checks?.status, .succeeded)
        XCTAssertNil(browser.statusCalls.first?.branch)
    }

    func testNoCIHidesTheCard() async {
        browser.detailResult = .success(detail)
        let sut = makeSUT()

        await sut.load()

        XCTAssertNil(sut.uiState.checks)
    }

    func testFailedCILookupsAreSilent() async {
        browser.detailResult = .success(detail)
        browser.runsResult = .failure(.server(statusCode: 500))
        browser.statusesResult = .failure(.offline)
        let sut = makeSUT()

        await sut.load()

        XCTAssertNil(sut.uiState.checks)
        XCTAssertNil(sut.uiState.error)
        XCTAssertNotNil(sut.uiState.detail)
    }

    // MARK: - Copy

    func testCopyPutsTheFullSHAOnThePasteboardAndShowsCopiedForAMoment() async {
        let sut = makeSUT(copiedDuration: .milliseconds(10))

        sut.copySHA()

        XCTAssertEqual(pasteboard.copied, [sha])
        XCTAssertTrue(sut.uiState.isSHACopied)
        XCTAssertEqual(analytics.taps(of: .copySha).count, 1)
        XCTAssertEqual(analytics.taps(of: .copySha).first?.parameters[AnalyticsParameterKey.screenName],
                       .string(AnalyticsScreen.codeCommitDetail.rawValue))

        await sut.copiedResetTask?.value

        XCTAssertFalse(sut.uiState.isSHACopied)
    }

    func testCopyingAgainRestartsTheCopiedTime() async {
        let sut = makeSUT(copiedDuration: .seconds(60))
        sut.copySHA()
        let first = sut.copiedResetTask

        sut.copySHA()
        await first?.value

        XCTAssertTrue(sut.uiState.isSHACopied, "the first reset was cancelled")
        XCTAssertEqual(pasteboard.copied.count, 2)
    }
}
