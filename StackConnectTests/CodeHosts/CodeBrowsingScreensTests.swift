import XCTest
import SwiftUI
import StackProtocols
@testable import StackConnect

/// Code navigation's wiring (plan `code-navigation.md`, phase 2): which
/// screen a repository opens per the `codeBrowsing` flag (OFF: the detail,
/// exactly as before), the routes, the shared branch selection, the host
/// pages, the commit row's formatting, and the pull request list.
@MainActor
final class CodeBrowsingScreensTests: XCTestCase {

    // MARK: - Flag

    func testFlagOffKeepsTheRepositoryDetail() {
        XCTAssertEqual(CodeRepositoryScreen(featureFlags: .testing([.codeBrowsing: false])), .detail)
        XCTAssertEqual(CodeRepositoryScreen(featureFlags: .testing([:])), .detail, "OFF by default")
        XCTAssertEqual(CodeRepositoryScreen(featureFlags: .testing([.codeBrowsing: false, .codeHostCIWrites: true])), .detail,
                       "writes alone never turn browsing on")
    }

    func testFlagOnOpensTheRepositoryHome() {
        XCTAssertEqual(CodeRepositoryScreen(featureFlags: .testing([.codeBrowsing: true])), .home)
    }

    // MARK: - Routes

    func testNavigationPushesTheCodeRoutes() {
        var routes: [HomeRoute] = []
        let coordinator = HomeCoordinator(routeHandler: { routes.append($0) })
        let repository = CodeHostFixtures.repository()
        let account = CodeHostFixtures.account()
        let selection = CodeRefSelection(ref: .branch("main"))

        coordinator.navigateToCodeBranches(repository: repository, account: account, selection: selection)
        coordinator.navigateToCodeTags(repository: repository, account: account, selection: selection)
        coordinator.navigateToCodeCommits(repository: repository, account: account, branch: "main")
        coordinator.navigateToCodeCommits(repository: repository, account: account, ref: .tag("v2.6.0"))
        coordinator.navigateToCodePullRequests(repository: repository, account: account)

        XCTAssertEqual(routes, [
            .codeBranches(repository: repository, account: account, selection: selection),
            .codeTags(repository: repository, account: account, selection: selection),
            .codeCommits(repository: repository, account: account, ref: .branch("main")),
            .codeCommits(repository: repository, account: account, ref: .tag("v2.6.0")),
            .codePullRequests(repository: repository, account: account)
        ])
    }

    func testRefSelectionIsHashedByIdentityAndOnlyReportsChanges() {
        let one = CodeRefSelection(ref: .branch("main"))
        let other = CodeRefSelection(ref: .branch("main"))
        XCTAssertEqual(one, one)
        XCTAssertNotEqual(one, other)
        XCTAssertEqual(Set([one, one, other]).count, 2)

        var picked: [CodeRef] = []
        one.observe { picked.append($0) }
        one.select(.branch("main"))
        one.select(.branch("feature"))
        one.select(.branch("feature"))

        XCTAssertEqual(picked, [.branch("feature")])
        XCTAssertEqual(one.branch, "feature")
        XCTAssertNil(one.tag)
    }

    func testRefSelectionTellsATagFromABranchOfTheSameName() {
        let selection = CodeRefSelection(ref: .branch("v2.6.0"))
        var picked: [CodeRef] = []
        selection.observe { picked.append($0) }

        selection.select(.tag("v2.6.0"))

        XCTAssertEqual(picked, [.tag("v2.6.0")], "A tag named like the branch is another ref")
        XCTAssertNil(selection.branch, "No branch is selected while a tag is")
        XCTAssertEqual(selection.tag, "v2.6.0")
    }

    // MARK: - Host pages

    func testTagsAndPullRequestsPagesPerHost() {
        let github = CodeHostFixtures.repository(.github, path: "octo/hello")
        XCTAssertEqual(github.tagsWebURL?.absoluteString, "https://example.com/octo/hello/tags")
        XCTAssertEqual(github.pullRequestsWebURL?.absoluteString, "https://example.com/octo/hello/pulls")

        let gitlab = CodeHostFixtures.repository(.gitlab, path: "group/app")
        XCTAssertEqual(gitlab.tagsWebURL?.absoluteString, "https://example.com/group/app/-/tags")
        XCTAssertEqual(gitlab.pullRequestsWebURL?.absoluteString, "https://example.com/group/app/-/merge_requests")

        let azure = CodeHostFixtures.repository(.azureDevOps, path: "org/project/repo")
        XCTAssertEqual(azure.tagsWebURL?.absoluteString, "https://example.com/org/project/repo/tags")
        XCTAssertEqual(azure.pullRequestsWebURL?.absoluteString, "https://example.com/org/project/repo/pullrequests")
    }

    func testNoHostPagesWithoutAWebPageOrWithAnUnsafeOne() {
        var repository = CodeHostFixtures.repository()
        repository.webURL = nil
        XCTAssertNil(repository.tagsWebURL)
        XCTAssertNil(repository.pullRequestsWebURL)

        repository.webURL = URL(string: "javascript:alert(1)")
        XCTAssertNil(repository.tagsWebURL)
    }

    // MARK: - Commit row

    func testCommitRowFormatting() {
        XCTAssertEqual(CodeCommitRow.shortSHA("7c1e9a2f00d1"), "7c1e9a2")
        XCTAssertEqual(CodeCommitRow.initials(of: "Rubens Machion"), "RM")
        XCTAssertEqual(CodeCommitRow.initials(of: "octocat"), "OC")
        XCTAssertEqual(CodeCommitRow.initials(of: nil), "")
        XCTAssertEqual(CodeCommitRow.tint(of: "octocat"), CodeCommitRow.tint(of: "OctoCat"), "stable, case-insensitive")
    }
}

/// The pull request list pushed from the repository home.
@MainActor
final class CodePullRequestListViewModelTests: XCTestCase {

    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var provider: MockCodeHostProvider!
    private var factory: MockCodeHostProviderFactory!
    private let repository = CodeHostFixtures.repository(path: "octo/hello", id: "1")

    override func setUp() async throws {
        try await super.setUp()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        provider = MockCodeHostProvider(host: .github)
        factory = MockCodeHostProviderFactory(provider: provider)
    }

    override func tearDown() async throws {
        keychain = nil
        analytics = nil
        provider = nil
        factory = nil
        try await super.tearDown()
    }

    private func makeSUT(withToken: Bool = true) -> CodePullRequestListViewModel {
        let account = CodeHostFixtures.account(.github, id: "gh-1")
        if withToken {
            CodeHostCredentials(host: .github, token: "t").save(accountId: account.id, keychain: keychain)
        }
        // Pull request reviews OFF: the plain list (`CodePullRequestListReviewTests` covers ON).
        return CodePullRequestListViewModel(repository: repository, account: account, storage: MockPersistentStorable(),
                                            keychain: keychain, analytics: analytics, providers: factory,
                                            featureFlags: .testing([:]))
    }

    func testLoadListsTheOpenPullRequestsOnce() async {
        provider.pullRequests[repository.id] = .success([CodeHostFixtures.pull(7, draft: true), CodeHostFixtures.pull(3)])
        let sut = makeSUT()

        await sut.load()
        await sut.load()

        XCTAssertEqual(sut.uiState.pullRequests.map(\.number), [7, 3])
        XCTAssertNil(sut.uiState.error)
        XCTAssertEqual(provider.openPullRequestsCalls, 1)
    }

    func testFailureShowsTheHostMessageAndRefreshIsTracked() async {
        provider.pullRequests[repository.id] = .failure(.missingScope)
        let sut = makeSUT()

        await sut.refresh()

        XCTAssertEqual(sut.uiState.error, CodeHostError.missingScope.message(host: .github))
        XCTAssertEqual(analytics.results(of: .refresh), [.failure])
    }

    func testWithoutATokenSaysSo() async {
        let sut = makeSUT(withToken: false)

        await sut.load()

        XCTAssertEqual(sut.uiState.error, CodeBrowsingCopy.noCredentials)
        XCTAssertEqual(provider.openPullRequestsCalls, 0)
    }
}
