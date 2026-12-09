import XCTest
import StackProtocols
@testable import StackConnect

/// Branches (code navigation): sorting, the Yours / Active / All segments
/// with their automatic fallback, search across every branch, the tips' CI,
/// picking a branch for the repository home, and the failure paths.
@MainActor
final class CodeBranchesViewModelTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var provider: MockCodeHostProvider!
    private var browser: MockCodeHostBrowser!
    private var factory: MockCodeBrowsingProviderFactory!
    private var selection: CodeRefSelection!

    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private let day: TimeInterval = 24 * 3600
    private let repository = CodeHostFixtures.repository(path: "octo/hello", id: "1", branch: "main")
    private let me = CodeHostUser(login: "octocat", displayName: "The Octocat")

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        provider = MockCodeHostProvider(host: .github, user: .success(me))
        browser = MockCodeHostBrowser()
        factory = MockCodeBrowsingProviderFactory(provider: provider, browser: browser)
        selection = CodeRefSelection(ref: .branch("main"))
    }

    override func tearDown() async throws {
        storage = nil
        keychain = nil
        analytics = nil
        provider = nil
        browser = nil
        factory = nil
        selection = nil
        try await super.tearDown()
    }

    private func account(withToken: Bool = true) -> AccountModel {
        let account = CodeHostFixtures.account(.github, id: "gh-1")
        if withToken {
            CodeHostCredentials(host: .github, token: "t").save(accountId: account.id, keychain: keychain)
        }
        return account
    }

    private func makeSUT(account: AccountModel? = nil) -> CodeBranchesViewModel {
        CodeBranchesViewModel(repository: repository, account: account ?? self.account(), selection: selection,
                              storage: storage, keychain: keychain, analytics: analytics, providers: factory,
                              now: { [unowned self] in self.now })
    }

    /// main (default), mine (yours, 2 days), theirs-recent (5 days),
    /// theirs-old (30 days), undated.
    private func branches() -> [CodeBranch] {
        [
            CodeBrowsingFixtures.branch("theirs-old", author: "Mona", login: "mona", date: now.addingTimeInterval(-30 * day)),
            CodeBrowsingFixtures.branch("mine", author: "The Octocat", login: "octocat", date: now.addingTimeInterval(-2 * day)),
            CodeBrowsingFixtures.branch("undated"),
            CodeBrowsingFixtures.branch("main", isDefault: true, isProtected: true, author: "Mona", login: "mona",
                                        date: now.addingTimeInterval(-40 * day)),
            CodeBrowsingFixtures.branch("theirs-recent", author: "Mona", login: "mona", date: now.addingTimeInterval(-5 * day))
        ]
    }

    // MARK: - Load and segments

    func testLoadSortsDefaultFirstAndStartsOnYours() async {
        browser.branchesResult = .success(branches())
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(sut.uiState.branches.map(\.name), ["main", "mine", "theirs-recent", "theirs-old", "undated"])
        XCTAssertEqual(sut.uiState.user, me, "asked to the host: no snapshot stored")
        XCTAssertEqual(sut.uiState.filter, .yours)
        XCTAssertEqual(sut.uiState.visibleBranches.map(\.name), ["main", "mine"])
        XCTAssertEqual(sut.uiState.selectedBranch, "main")
    }

    func testStoredTokenUserIsUsedBeforeAskingTheHost() async throws {
        let account = account()
        let stored = CodeHostUser(login: "mona", displayName: "Mona")
        try await storage.save(CodeHostAccountSnapshot(accountId: account.id, user: stored, watchedRepositoryIds: []),
                               id: CodeHostAccountSnapshot.storageId(accountId: account.id))
        browser.branchesResult = .success(branches())
        let sut = makeSUT(account: account)

        await sut.load()

        XCTAssertEqual(sut.uiState.user, stored)
        XCTAssertEqual(sut.uiState.visibleBranches.map(\.name), ["main", "theirs-recent", "theirs-old"])
    }

    func testActiveAndAllSegments() async {
        browser.branchesResult = .success(branches())
        let sut = makeSUT()
        await sut.load()

        sut.setFilter(.active)
        XCTAssertEqual(sut.uiState.visibleBranches.map(\.name), ["main", "mine", "theirs-recent"],
                       "14 days: 5 days ago is active, 30 is not, undated is not; the default branch always shows")

        sut.setFilter(.all)
        XCTAssertEqual(sut.uiState.visibleBranches.count, 5)
        XCTAssertEqual(analytics.taps(of: .branchFilter).count, 2)
        XCTAssertEqual(analytics.taps(of: .branchFilter).last?.parameters[AnalyticsParameterKey.kind], .string("all"))
    }

    func testFallsBackToActiveWithoutBranchesOfYourOwn() async {
        provider.user = .failure(.network)
        browser.branchesResult = .success(branches())
        let sut = makeSUT()

        await sut.load()

        XCTAssertNil(sut.uiState.user)
        XCTAssertEqual(sut.uiState.filter, .active)
    }

    func testFallsBackToAllWhenNothingIsActive() async {
        provider.user = .failure(.network)
        browser.branchesResult = .success([
            CodeBrowsingFixtures.branch("main", isDefault: true, date: now),
            CodeBrowsingFixtures.branch("old", date: now.addingTimeInterval(-60 * day))
        ])
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(sut.uiState.filter, .all)
        XCTAssertEqual(sut.uiState.visibleBranches.map(\.name), ["main", "old"])
    }

    func testAPickedSegmentSurvivesARefresh() async {
        browser.branchesResult = .success(branches())
        let sut = makeSUT()
        await sut.load()

        sut.setFilter(.all)
        await sut.refresh()

        XCTAssertEqual(sut.uiState.filter, .all)
        XCTAssertEqual(analytics.results(of: .refresh), [.success])
    }

    func testSearchMatchesEveryBranchWhateverTheSegment() async {
        browser.branchesResult = .success(branches())
        let sut = makeSUT()
        await sut.load()

        sut.uiState.query = "  THEIRS "

        XCTAssertEqual(sut.uiState.filter, .yours)
        XCTAssertEqual(sut.uiState.visibleBranches.map(\.name), ["theirs-recent", "theirs-old"])
    }

    // MARK: - CI

    func testTipStatusesAreLookedUpWithoutABranch() async {
        browser.branchesResult = .success(branches())
        browser.statusesResult = .success(["sha-main": .failed, "sha-mine": .running])
        let sut = makeSUT()

        await sut.load()

        XCTAssertNil(browser.statusCalls.first?.branch)
        XCTAssertEqual(browser.statusCalls.first?.shas.first, "sha-main")
        let byName = Dictionary(uniqueKeysWithValues: sut.uiState.branches.map { ($0.name, $0) })
        XCTAssertEqual(sut.uiState.ci(of: byName["main"]!), .status(.failed))
        XCTAssertEqual(sut.uiState.ci(of: byName["mine"]!), .status(.running))
        XCTAssertEqual(sut.uiState.ci(of: byName["theirs-old"]!), CodeCommitCIState.none)
    }

    func testStatusLookupIsCappedAndItsFailureIsSilent() async {
        let many = (0..<25).map { CodeBrowsingFixtures.branch("b\($0)", date: now) }
        browser.branchesResult = .success(many)
        browser.statusesResult = .failure(.rateLimited(retryAfter: 60))
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(browser.statusCalls.first?.shas.count, CodeHostBrowsingLimits.commitStatusLookups)
        XCTAssertNil(sut.uiState.error)
        XCTAssertEqual(sut.uiState.ci(of: many[0]), .unknown)
    }

    // MARK: - Selection

    func testSelectingABranchSetsTheHomeBranch() async {
        browser.branchesResult = .success(branches())
        var picked: [CodeRef] = []
        selection.observe { picked.append($0) }
        let sut = makeSUT()
        await sut.load()

        sut.select(sut.uiState.branches[1])

        XCTAssertEqual(picked, [.branch("mine")])
        XCTAssertEqual(selection.branch, "mine")
        XCTAssertEqual(sut.uiState.selectedBranch, "mine")
    }

    func testWhileATagIsShownNoBranchIsCheckedAndABranchCanBePicked() async {
        browser.branchesResult = .success(branches())
        selection = CodeRefSelection(ref: .tag("v2.6.0"))
        var picked: [CodeRef] = []
        selection.observe { picked.append($0) }
        let sut = makeSUT()
        await sut.load()

        XCTAssertNil(sut.uiState.selectedBranch, "No branch is checked while the home shows a tag")

        sut.select(sut.uiState.branches[0])

        XCTAssertEqual(picked, [.branch("main")], "The default branch is picked even though its name was the home's before")
        XCTAssertEqual(selection.ref, .branch("main"))
        XCTAssertEqual(sut.uiState.selectedBranch, "main")
    }

    // MARK: - Failures

    func testBranchesFailureShowsTheHostMessage() async {
        browser.branchesResult = .failure(.notFound)
        let sut = makeSUT()

        await sut.refresh()

        XCTAssertEqual(sut.uiState.error, CodeHostError.notFound.message(host: .github))
        XCTAssertTrue(sut.uiState.hasLoaded)
        XCTAssertEqual(analytics.results(of: .refresh), [.failure])
    }

    func testWithoutATokenSaysSo() async {
        let sut = makeSUT(account: account(withToken: false))

        await sut.load()

        XCTAssertEqual(sut.uiState.error, CodeBrowsingCopy.noCredentials)
        XCTAssertEqual(browser.branchesCalls, 0)
    }
}
