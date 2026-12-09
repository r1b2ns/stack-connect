import XCTest
import StackProtocols
@testable import StackConnect

/// Tags (code navigation, tag selection): loading the host's tags, search,
/// the CI of the first tags' commits, the selected tag checked, picking a tag
/// for the repository home, and the failure / retry and empty paths.
@MainActor
final class CodeTagsViewModelTests: XCTestCase {

    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var browser: MockCodeHostBrowser!
    private var factory: MockCodeBrowsingProviderFactory!
    private var selection: CodeRefSelection!

    private let repository = CodeHostFixtures.repository(path: "octo/hello", id: "1", branch: "main")
    private let now = Date(timeIntervalSince1970: 1_790_000_000)

    override func setUp() async throws {
        try await super.setUp()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        browser = MockCodeHostBrowser()
        factory = MockCodeBrowsingProviderFactory(provider: MockCodeHostProvider(host: .github), browser: browser)
        selection = CodeRefSelection(ref: .branch("main"))
    }

    override func tearDown() async throws {
        keychain = nil
        analytics = nil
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

    private func makeSUT(account: AccountModel? = nil) -> CodeTagsViewModel {
        CodeTagsViewModel(repository: repository, account: account ?? self.account(), selection: selection,
                          keychain: keychain, analytics: analytics, providers: factory)
    }

    /// v2.6.0 (release), v2.5.0, build-1234 (lightweight, no title).
    private func tags() -> [CodeTag] {
        [
            CodeTag(name: "v2.6.0", commitSHA: "sha-260", date: now, commitTitle: "chore(release): 2.6.0", commitAuthor: "octocat",
                    message: "Release 2.6.0", hasRelease: true),
            CodeTag(name: "v2.5.0", commitSHA: "sha-250", date: now.addingTimeInterval(-86_400), commitTitle: "fix: sync",
                    hasRelease: false),
            CodeTag(name: "build-1234", commitSHA: "sha-1234")
        ]
    }

    // MARK: - Load

    func testLoadListsTheTagsAndTheCIOfTheirCommits() async {
        browser.tagsResult = .success(tags())
        browser.statusesResult = .success(["sha-260": .succeeded, "sha-250": .failed])
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(sut.uiState.tags.map(\.name), ["v2.6.0", "v2.5.0", "build-1234"])
        XCTAssertTrue(sut.uiState.hasLoaded)
        XCTAssertFalse(sut.uiState.isLoading)
        XCTAssertNil(sut.uiState.error)
        let tags = sut.uiState.tags
        XCTAssertEqual(sut.uiState.ci(of: tags[0]), .status(.succeeded))
        XCTAssertEqual(sut.uiState.ci(of: tags[1]), .status(.failed))
        XCTAssertEqual(sut.uiState.ci(of: tags[2]), CodeCommitCIState.none, "Looked up, no run: a grey dot")
        XCTAssertEqual(browser.statusCalls.first?.shas, ["sha-260", "sha-250", "sha-1234"])
        XCTAssertNil(browser.statusCalls.first?.branch, "One commit at a time, without a branch (capped)")
    }

    func testLoadOnlyOnceRefreshReadsAgainAndIsTracked() async {
        browser.tagsResult = .success(tags())
        let sut = makeSUT()

        await sut.load()
        await sut.load()
        XCTAssertEqual(browser.tagsCalls, 1)

        await sut.refresh()
        XCTAssertEqual(browser.tagsCalls, 2)
        let refresh = analytics.actions(of: .refresh).first
        XCTAssertEqual(refresh?.parameters[AnalyticsParameterKey.screenName], .string("code_tags"))
        XCTAssertEqual(refresh?.parameters[AnalyticsParameterKey.result], .string("success"))
    }

    func testAFailedCILookupLeavesTheDotsOut() async {
        browser.tagsResult = .success(tags())
        browser.statusesResult = .failure(.offline)
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(sut.uiState.tags.count, 3)
        XCTAssertEqual(sut.uiState.ci(of: sut.uiState.tags[0]), .unknown)
        XCTAssertNil(sut.uiState.error)
    }

    func testTheCILookupIsCapped() async {
        browser.tagsResult = .success((0..<25).map { CodeTag(name: "v1.\($0)", commitSHA: "sha-\($0)") })
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(browser.statusCalls.first?.shas.count, CodeHostBrowsingLimits.commitStatusLookups)
        XCTAssertEqual(sut.uiState.ci(of: sut.uiState.tags[24]), .unknown, "Tags past the cap show no dot")
    }

    // MARK: - Search

    func testSearchMatchesNameCommitTitleAndMessage() async {
        browser.tagsResult = .success(tags())
        let sut = makeSUT()
        await sut.load()

        sut.uiState.query = "2.5"
        XCTAssertEqual(sut.uiState.visibleTags.map(\.name), ["v2.5.0"])
        sut.uiState.query = "sync"
        XCTAssertEqual(sut.uiState.visibleTags.map(\.name), ["v2.5.0"], "By the commit's title")
        sut.uiState.query = "release 2.6"
        XCTAssertEqual(sut.uiState.visibleTags.map(\.name), ["v2.6.0"], "By the annotated tag's message")
        sut.uiState.query = "nothing-like-it"
        XCTAssertTrue(sut.uiState.visibleTags.isEmpty)
        sut.uiState.query = ""
        XCTAssertEqual(sut.uiState.visibleTags.count, 3)
    }

    // MARK: - Selection

    func testTheHomeTagIsCheckedAndABranchChecksNone() {
        XCTAssertNil(makeSUT().uiState.selectedTag, "The home shows a branch: no tag is checked")

        selection = CodeRefSelection(ref: .tag("v2.5.0"))
        XCTAssertEqual(makeSUT().uiState.selectedTag, "v2.5.0")
    }

    func testSelectingATagSetsTheHomeRef() async {
        browser.tagsResult = .success(tags())
        var picked: [CodeRef] = []
        selection.observe { picked.append($0) }
        let sut = makeSUT()
        await sut.load()

        sut.select(sut.uiState.tags[0])

        XCTAssertEqual(picked, [.tag("v2.6.0")])
        XCTAssertEqual(selection.ref, .tag("v2.6.0"))
        XCTAssertNil(selection.branch)
        XCTAssertEqual(sut.uiState.selectedTag, "v2.6.0")
    }

    // MARK: - Empty and failures

    func testNoTagsIsAnEmptyListWithoutError() async {
        let sut = makeSUT()

        await sut.load()

        XCTAssertTrue(sut.uiState.tags.isEmpty)
        XCTAssertTrue(sut.uiState.hasLoaded)
        XCTAssertNil(sut.uiState.error)
        XCTAssertTrue(browser.statusCalls.isEmpty, "Nothing to look up")
    }

    func testAFailureShowsTheHostMessageAndRetryRecovers() async {
        browser.tagsResult = .failure(.notFound)
        let sut = makeSUT()

        await sut.load()
        XCTAssertEqual(sut.uiState.error, CodeHostError.notFound.message(host: .github))
        XCTAssertTrue(sut.uiState.tags.isEmpty)
        XCTAssertEqual(analytics.actions(of: .refresh).count, 0)

        browser.tagsResult = .success(tags())
        await sut.refresh()

        XCTAssertNil(sut.uiState.error)
        XCTAssertEqual(sut.uiState.tags.count, 3)
        XCTAssertEqual(analytics.actions(of: .refresh).first?.parameters[AnalyticsParameterKey.result], .string("success"))
    }

    func testNoCredentialsIsAnError() async {
        let sut = makeSUT(account: account(withToken: false))

        await sut.load()

        XCTAssertEqual(sut.uiState.error, CodeBrowsingCopy.noCredentials)
        XCTAssertEqual(browser.tagsCalls, 0)
    }
}
