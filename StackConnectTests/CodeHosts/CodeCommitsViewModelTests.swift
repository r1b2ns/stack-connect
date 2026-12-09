import XCTest
import StackProtocols
@testable import StackConnect

/// Commits (code navigation): the first page grouped by day, paging with the
/// host's cursor (more only at the end), each page's CI looked up best
/// effort, and the failure paths (first page, next page, no token).
@MainActor
final class CodeCommitsViewModelTests: XCTestCase {

    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var provider: MockCodeHostProvider!
    private var browser: MockCodeHostBrowser!
    private var factory: MockCodeBrowsingProviderFactory!

    private let repository = CodeHostFixtures.repository(path: "octo/hello", id: "1", branch: "main")
    private let branch = "feature/x"
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }()
    /// 2026-01-15 12:00 UTC.
    private let noon = Date(timeIntervalSince1970: 1_768_478_400)

    override func setUp() async throws {
        try await super.setUp()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        provider = MockCodeHostProvider(host: .github)
        browser = MockCodeHostBrowser()
        factory = MockCodeBrowsingProviderFactory(provider: provider, browser: browser)
    }

    override func tearDown() async throws {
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

    private func makeSUT(account: AccountModel? = nil) -> CodeCommitsViewModel {
        CodeCommitsViewModel(repository: repository, account: account ?? self.account(), ref: .branch(branch),
                             keychain: keychain, analytics: analytics, providers: factory, calendar: calendar)
    }

    private func key(_ cursor: String?) -> String {
        MockCodeHostBrowser.pageKey(branch: branch, cursor: cursor)
    }

    private func page(_ range: Range<Int>, next: String?, date: Date? = nil) -> Result<CodePage<CodeCommit>, CodeHostError> {
        .success(CodePage(items: CodeBrowsingFixtures.commits(range, date: date), nextCursor: next))
    }

    // MARK: - First page

    func testFirstPageIsGroupedByDayNewestFirst() async {
        let commits = [
            CodeBrowsingFixtures.commit(0, date: noon.addingTimeInterval(3600)),
            CodeBrowsingFixtures.commit(1, date: noon),
            CodeBrowsingFixtures.commit(2, date: noon.addingTimeInterval(-24 * 3600)),
            CodeBrowsingFixtures.commit(3, date: nil),
            CodeBrowsingFixtures.commit(4, date: noon.addingTimeInterval(-3 * 24 * 3600))
        ]
        browser.commitPages[key(nil)] = .success(CodePage(items: commits, nextCursor: nil))
        let sut = makeSUT()

        await sut.load()

        let days = sut.uiState.days
        XCTAssertEqual(days.count, 3)
        XCTAssertEqual(days[0].day, calendar.startOfDay(for: noon))
        XCTAssertEqual(days[0].commits.map(\.sha), [commits[0].sha, commits[1].sha])
        XCTAssertEqual(days[1].commits.map(\.sha), [commits[2].sha, commits[3].sha], "an undated commit joins the day before it")
        XCTAssertEqual(days[2].commits.map(\.sha), [commits[4].sha])
        XCTAssertFalse(sut.uiState.hasMore)
        XCTAssertEqual(browser.commitsCalls, [key(nil)])
    }

    /// Regression (phase 6): a branch's own commits older than the base
    /// commits listed after them (fake `feature/projects`: own commits of
    /// yesterday, then the default branch's of today) made two "Today"
    /// groups with one id, and the list showed only one of them.
    func testADayThatComesBackIsAGroupOfItsOwn() async {
        let commits = [
            CodeBrowsingFixtures.commit(0, date: noon),
            CodeBrowsingFixtures.commit(1, date: noon.addingTimeInterval(-24 * 3600)),
            CodeBrowsingFixtures.commit(2, date: noon.addingTimeInterval(-3600))
        ]
        browser.commitPages[key(nil)] = .success(CodePage(items: commits, nextCursor: nil))
        let sut = makeSUT()

        await sut.load()

        let days = sut.uiState.days
        XCTAssertEqual(days.map { $0.commits.map(\.sha) }, [[commits[0].sha], [commits[1].sha], [commits[2].sha]])
        XCTAssertEqual(days[0].day, days[2].day)
        XCTAssertEqual(Set(days.map(\.id)).count, days.count, "Every group has its own id")
    }

    func testATagsCommitsAndCIAreReadAsATag() async {
        browser.commitPages[MockCodeHostBrowser.pageKey(branch: "v2.6.0", cursor: nil)] = page(0..<3, next: "2")
        browser.commitPages[MockCodeHostBrowser.pageKey(branch: "v2.6.0", cursor: "2")] = page(3..<4, next: nil)
        let sut = CodeCommitsViewModel(repository: repository, account: account(), ref: .tag("v2.6.0"),
                                       keychain: keychain, analytics: analytics, providers: factory, calendar: calendar)

        await sut.load()
        await sut.loadMore()

        XCTAssertEqual(sut.uiState.commits.count, 4)
        XCTAssertEqual(browser.commitRefs, [.tag("v2.6.0"), .tag("v2.6.0")], "Every page is read for the tag")
        XCTAssertEqual(browser.statusRefs, [.tag("v2.6.0"), .tag("v2.6.0")], "And each page's CI")
    }

    func testEachPageCIIsLookedUpForTheBranch() async {
        browser.commitPages[key(nil)] = page(0..<3, next: "2", date: noon)
        let first = CodeBrowsingFixtures.commits(0..<3)
        browser.statusesResult = .success([first[0].sha: .failed])
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(browser.statusCalls.first?.branch, branch)
        XCTAssertEqual(browser.statusCalls.first?.shas, first.map(\.sha))
        XCTAssertEqual(sut.uiState.ci(of: first[0]), .status(.failed))
        XCTAssertEqual(sut.uiState.ci(of: first[1]), CodeCommitCIState.none)
    }

    func testFailedCILookupIsSilent() async {
        browser.commitPages[key(nil)] = page(0..<2, next: nil, date: noon)
        browser.statusesResult = .failure(.server(statusCode: 500))
        let sut = makeSUT()

        await sut.load()

        XCTAssertNil(sut.uiState.error)
        XCTAssertEqual(sut.uiState.commits.count, 2)
        XCTAssertEqual(sut.uiState.ci(of: CodeBrowsingFixtures.commit(0)), .unknown)
    }

    func testEmptyBranch() async {
        let sut = makeSUT()

        await sut.load()

        XCTAssertTrue(sut.uiState.commits.isEmpty)
        XCTAssertTrue(sut.uiState.days.isEmpty)
        XCTAssertTrue(sut.uiState.hasLoaded)
        XCTAssertNil(sut.uiState.error)
        XCTAssertTrue(browser.statusCalls.isEmpty)
    }

    // MARK: - Paging

    func testMoreLoadsOnlyAtTheEndWithTheHostCursor() async {
        browser.commitPages[key(nil)] = page(0..<3, next: "2", date: noon)
        browser.commitPages[key("2")] = page(3..<5, next: nil, date: noon)
        browser.statusesResult = .success([CodeBrowsingFixtures.commit(4).sha: .succeeded])
        let sut = makeSUT()
        await sut.load()

        await sut.loadMoreIfNeeded(after: CodeBrowsingFixtures.commit(1))
        XCTAssertEqual(browser.commitsCalls, [key(nil)], "not the last row")

        await sut.loadMoreIfNeeded(after: CodeBrowsingFixtures.commit(2))
        XCTAssertEqual(browser.commitsCalls, [key(nil), key("2")])
        XCTAssertEqual(sut.uiState.commits.count, 5)
        XCTAssertFalse(sut.uiState.hasMore)
        XCTAssertEqual(sut.uiState.ci(of: CodeBrowsingFixtures.commit(4)), .status(.succeeded))
        XCTAssertEqual(sut.uiState.days.count, 1)

        await sut.loadMore()
        XCTAssertEqual(browser.commitsCalls.count, 2, "no next page")
    }

    func testNextPageFailureKeepsTheListAndRetries() async {
        browser.commitPages[key(nil)] = page(0..<3, next: "2", date: noon)
        browser.commitPages[key("2")] = .failure(.offline)
        let sut = makeSUT()
        await sut.load()

        await sut.loadMoreIfNeeded(after: CodeBrowsingFixtures.commit(2))
        XCTAssertEqual(sut.uiState.loadMoreError, CodeHostError.offline.message(host: .github))
        XCTAssertEqual(sut.uiState.commits.count, 3)
        XCTAssertTrue(sut.uiState.hasMore)

        await sut.loadMoreIfNeeded(after: CodeBrowsingFixtures.commit(2))
        XCTAssertEqual(browser.commitsCalls.count, 2, "no automatic retry after a failure")

        browser.commitPages[key("2")] = page(3..<4, next: nil, date: noon)
        await sut.loadMore()
        XCTAssertNil(sut.uiState.loadMoreError)
        XCTAssertEqual(sut.uiState.commits.count, 4)
    }

    func testRefreshStartsOverFromTheFirstPage() async {
        browser.commitPages[key(nil)] = page(0..<3, next: "2", date: noon)
        browser.commitPages[key("2")] = page(3..<5, next: nil, date: noon)
        let sut = makeSUT()
        await sut.load()
        await sut.loadMore()
        XCTAssertEqual(sut.uiState.commits.count, 5)

        await sut.refresh()

        XCTAssertEqual(sut.uiState.commits.count, 3)
        XCTAssertTrue(sut.uiState.hasMore)
        XCTAssertEqual(analytics.results(of: .refresh), [.success])
    }

    // MARK: - Failures

    func testFirstPageFailureShowsTheHostMessage() async {
        browser.commitPages[key(nil)] = .failure(.invalidToken)
        let sut = makeSUT()

        await sut.refresh()

        XCTAssertEqual(sut.uiState.error, CodeHostError.invalidToken.message(host: .github))
        XCTAssertTrue(sut.uiState.hasLoaded)
        XCTAssertEqual(analytics.results(of: .refresh), [.failure])
    }

    func testWithoutATokenSaysSo() async {
        let sut = makeSUT(account: account(withToken: false))

        await sut.load()

        XCTAssertEqual(sut.uiState.error, CodeBrowsingCopy.noCredentials)
        XCTAssertTrue(browser.commitsCalls.isEmpty)
    }
}
