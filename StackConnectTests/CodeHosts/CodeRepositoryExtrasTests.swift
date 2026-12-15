import XCTest
import SwiftUI
import StackProtocols
@testable import StackConnect

/// The repository home extras (plan `code-repositories-and-feed.md`,
/// phase 2): header stats, the Releases / Contributors rows (hidden on Azure
/// DevOps), the README preview, and the Releases, release detail and
/// Contributors screens, with a mocked provider. No network.
@MainActor
final class CodeRepositoryExtrasTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
    }

    override func tearDown() async throws {
        storage = nil
        keychain = nil
        analytics = nil
        try await super.tearDown()
    }

    // MARK: - Helpers

    private func account(_ host: CodeHostKind, withToken: Bool = true) -> AccountModel {
        let provider: ProviderType
        switch host {
        case .github:      provider = .github
        case .gitlab:      provider = .gitlab
        case .azureDevOps: provider = .azureDevOps
        }
        let account = CodeHostFixtures.account(provider, id: "acc-\(host.rawValue)")
        if withToken {
            CodeHostCredentials(host: host, token: "t", organization: host == .azureDevOps ? "org" : nil)
                .save(accountId: account.id, keychain: keychain)
        }
        return account
    }

    private func makeHome(_ host: CodeHostKind, provider: MockCodeHostProvider) -> CodeRepositoryHomeViewModel {
        let repository = CodeHostFixtures.repository(host, path: "octo/hello", id: "1", branch: "main")
        let factory = MockCodeBrowsingProviderFactory(provider: provider, browser: MockCodeHostBrowser(host: host))
        return CodeRepositoryHomeViewModel(repository: repository, account: account(host), storage: storage, keychain: keychain,
                                           analytics: analytics, providers: factory)
    }

    private func page(_ releases: [CodeRelease], next: String? = nil) -> Result<CodePage<CodeRelease>, CodeHostError> {
        .success(CodePage(items: releases, nextCursor: next))
    }

    // MARK: - Home

    func testGitHubHomeLoadsStatsLatestReleaseContributorsAndReadme() async {
        let provider = MockCodeHostProvider(host: .github)
        provider.extrasResult = .success(CodeRepositoryExtras(stars: 128, forks: 14, license: "MIT",
                                                              website: URL(string: "https://www.example.com")))
        provider.releasePages[""] = page([CodeExtrasFixtures.release("v2.7.0-beta.1", prerelease: true),
                                          CodeExtrasFixtures.release("v2.6.1", latest: true),
                                          CodeExtrasFixtures.release("v2.6.0")])
        provider.contributorsResult = .success([CodeExtrasFixtures.contributor("a", 10), CodeExtrasFixtures.contributor("b", 3)])
        provider.readmeResult = .success(CodeExtrasFixtures.readme)
        let sut = makeHome(.github, provider: provider)

        await sut.load()

        let state = sut.uiState
        XCTAssertEqual(state.extras?.stars, 128)
        XCTAssertEqual(state.extras?.license, "MIT")
        XCTAssertEqual(state.latestReleaseTag, "v2.6.1", "The release marked latest, not the newer prerelease")
        XCTAssertEqual(state.contributorCount, 2)
        XCTAssertEqual(state.readme, CodeExtrasFixtures.readme)
        XCTAssertTrue(state.showsReadme)
        XCTAssertEqual(Set(provider.discoveryCalls), ["extras", "releases@", "contributors", "readme"])
    }

    func testMenuHasReleasesAndContributorsWithTheNewBadgeOnGitHubAndGitLab() {
        for host in [CodeHostKind.github, .gitlab] {
            let sut = makeHome(host, provider: MockCodeHostProvider(host: host))
            XCTAssertEqual(sut.uiState.menuItems, [.commits, .branches, .pullRequests, .runs, .releases, .tags, .contributors], "\(host)")
        }
        XCTAssertTrue(CodeRepositoryMenuItem.releases.isNew)
        XCTAssertTrue(CodeRepositoryMenuItem.contributors.isNew)
        XCTAssertFalse(CodeRepositoryMenuItem.commits.isNew)
        XCTAssertFalse(CodeRepositoryMenuItem.tags.isNew)
    }

    func testAzureDevOpsHidesReleasesAndContributorsAndOnlyReadsTheReadme() async {
        let provider = MockCodeHostProvider(host: .azureDevOps)
        // The mock answers everything: only the capability check keeps the
        // home from asking.
        provider.extrasResult = .success(CodeRepositoryExtras(stars: 9))
        provider.releasePages[""] = page([CodeExtrasFixtures.release("v1.0.0", latest: true)])
        provider.contributorsResult = .success([CodeExtrasFixtures.contributor("a", 1)])
        provider.readmeResult = .success(CodeExtrasFixtures.readme)
        let sut = makeHome(.azureDevOps, provider: provider)

        await sut.load()

        let state = sut.uiState
        XCTAssertFalse(state.menuItems.contains(.releases))
        XCTAssertFalse(state.menuItems.contains(.contributors))
        XCTAssertEqual(state.menuItems, [.commits, .branches, .pullRequests, .runs, .tags])
        XCTAssertNil(state.extras)
        XCTAssertNil(state.latestRelease)
        XCTAssertNil(state.contributorCount)
        XCTAssertEqual(state.readme, CodeExtrasFixtures.readme, "Azure DevOps has a README")
        XCTAssertEqual(provider.discoveryCalls, ["readme"])
    }

    func testExtrasFailuresAreSilentAndHideWhatTheyWouldShow() async {
        let provider = MockCodeHostProvider(host: .github)
        provider.extrasResult = .failure(.offline)
        provider.releasePages[""] = .failure(.offline)
        provider.contributorsResult = .failure(.rateLimited(retryAfter: nil))
        provider.readmeResult = .failure(.offline)
        let sut = makeHome(.github, provider: provider)

        await sut.load()

        let state = sut.uiState
        XCTAssertNil(state.extras)
        XCTAssertNil(state.latestReleaseTag)
        XCTAssertNil(state.contributorCount)
        XCTAssertNil(state.readme)
        XCTAssertTrue(state.hasLoadedReadme)
        XCTAssertFalse(state.showsReadme, "No README section after a failed read")
        XCTAssertTrue(state.menuItems.contains(.releases), "The rows stay, without a value")
        XCTAssertNil(state.runError, "The extras never touch the run card")
    }

    func testReadmeSectionShowsWhileLoadingThenHidesWithoutReadme() async {
        let provider = MockCodeHostProvider(host: .gitlab)
        let sut = makeHome(.gitlab, provider: provider)
        XCTAssertTrue(sut.uiState.showsReadme, "Spinner before the first answer")

        await sut.load()

        XCTAssertFalse(sut.uiState.showsReadme, "The repository has no README")
    }

    func testLatestReleaseFallsBackToTheNewestWhenNoneIsMarked() async {
        let provider = MockCodeHostProvider(host: .gitlab)
        provider.releasePages[""] = page([CodeExtrasFixtures.release("v3.0.0-rc.1", prerelease: true),
                                          CodeExtrasFixtures.release("v2.0.0")])
        let sut = makeHome(.gitlab, provider: provider)

        await sut.load()

        XCTAssertEqual(sut.uiState.latestReleaseTag, "v3.0.0-rc.1")
    }

    func testRefreshKeepsTheReadmeWhenItsReadFails() async {
        let provider = MockCodeHostProvider(host: .github)
        provider.readmeResult = .success(CodeExtrasFixtures.readme)
        let sut = makeHome(.github, provider: provider)
        await sut.load()

        provider.readmeResult = .failure(.offline)
        await sut.refresh()

        XCTAssertEqual(sut.uiState.readme, CodeExtrasFixtures.readme)
    }

    // MARK: - Releases

    private func makeReleases(_ host: CodeHostKind = .github, provider: MockCodeHostProvider,
                              withToken: Bool = true) -> CodeReleasesViewModel {
        CodeReleasesViewModel(repository: CodeHostFixtures.repository(host), account: account(host, withToken: withToken),
                              keychain: keychain, analytics: analytics, providers: MockCodeHostProviderFactory(provider: provider))
    }

    func testReleasesLoadThenPageAtTheEnd() async {
        let provider = MockCodeHostProvider(host: .github)
        provider.releasePages[""] = page(CodeExtrasFixtures.releases(0..<3), next: "3")
        provider.releasePages["3"] = page(CodeExtrasFixtures.releases(3..<5))
        let sut = makeReleases(provider: provider)

        await sut.load()
        XCTAssertEqual(sut.uiState.releases.count, 3)
        XCTAssertTrue(sut.uiState.hasMore)

        await sut.loadMoreIfNeeded(after: sut.uiState.releases[0])
        XCTAssertEqual(provider.discoveryCalls, ["releases@"], "Only the last row asks for more")

        await sut.loadMoreIfNeeded(after: sut.uiState.releases[2])
        XCTAssertEqual(sut.uiState.releases.map(\.tagName), CodeExtrasFixtures.releases(0..<5).map(\.tagName))
        XCTAssertFalse(sut.uiState.hasMore)
        XCTAssertEqual(provider.discoveryCalls, ["releases@", "releases@3"])
    }

    func testReleasesPageFailureOffersRetryAndKeepsTheList() async {
        let provider = MockCodeHostProvider(host: .github)
        provider.releasePages[""] = page(CodeExtrasFixtures.releases(0..<2), next: "2")
        provider.releasePages["2"] = .failure(.offline)
        let sut = makeReleases(provider: provider)
        await sut.load()

        await sut.loadMore()
        XCTAssertEqual(sut.uiState.loadMoreError, CodeHostError.offline.message(host: .github))
        XCTAssertEqual(sut.uiState.releases.count, 2)

        await sut.loadMoreIfNeeded(after: sut.uiState.releases[1])
        XCTAssertEqual(provider.discoveryCalls.filter { $0 == "releases@2" }.count, 1, "No automatic retry after a failure")

        provider.releasePages["2"] = page(CodeExtrasFixtures.releases(2..<3))
        await sut.loadMore()
        XCTAssertNil(sut.uiState.loadMoreError)
        XCTAssertEqual(sut.uiState.releases.count, 3)
    }

    func testReleasesErrorAndTrackedRefresh() async {
        let provider = MockCodeHostProvider(host: .gitlab)
        provider.releasePages[""] = .failure(.invalidToken)
        let sut = makeReleases(.gitlab, provider: provider)

        await sut.refresh()

        XCTAssertEqual(sut.uiState.error, CodeHostError.invalidToken.message(host: .gitlab))
        XCTAssertTrue(sut.uiState.hasLoaded)
        XCTAssertEqual(analytics.results(of: .refresh), [.failure])
    }

    func testReleasesWithoutCredentialsSayWhy() async {
        let sut = makeReleases(provider: MockCodeHostProvider(host: .github), withToken: false)

        await sut.load()

        XCTAssertEqual(sut.uiState.error, CodeBrowsingCopy.noCredentials)
    }

    func testReleasesOnAzureDevOpsReadNothing() async {
        let provider = MockCodeHostProvider(host: .azureDevOps)
        provider.releasePages[""] = page(CodeExtrasFixtures.releases(0..<2))
        let sut = makeReleases(.azureDevOps, provider: provider)

        await sut.load()

        XCTAssertTrue(sut.uiState.releases.isEmpty)
        XCTAssertNil(sut.uiState.error)
        XCTAssertTrue(provider.discoveryCalls.isEmpty)
    }

    func testReleaseBadgeAndSubtitle() {
        XCTAssertEqual(CodeReleaseBadge(release: CodeExtrasFixtures.release("v1", latest: true))?.title, CodeDiscoveryCopy.latestBadge)
        XCTAssertEqual(CodeReleaseBadge(release: CodeExtrasFixtures.release("v1", prerelease: true))?.title, CodeDiscoveryCopy.prereleaseBadge)
        XCTAssertEqual(CodeReleaseBadge(release: CodeExtrasFixtures.release("v1", latest: true, draft: true))?.title,
                       CodeDiscoveryCopy.draftBadge, "Draft wins")
        XCTAssertNil(CodeReleaseBadge(release: CodeExtrasFixtures.release("v1")))

        var named = CodeExtrasFixtures.release("v2.6.0")
        named.name = "Trails, offline"
        named.publishedAt = nil
        XCTAssertEqual(CodeReleaseRow.subtitle(of: named), "v2.6.0", "The tag under a named release")
        var bare = CodeExtrasFixtures.release("v2.6.0")
        bare.publishedAt = nil
        XCTAssertNil(CodeReleaseRow.subtitle(of: bare), "The tag is already the title")
    }

    // MARK: - Release detail

    private func makeDetail(_ release: CodeRelease, provider: MockCodeHostProvider) -> CodeReleaseDetailViewModel {
        CodeReleaseDetailViewModel(release: release, repository: CodeHostFixtures.repository(), account: account(.github),
                                   keychain: keychain, analytics: analytics, providers: MockCodeHostProviderFactory(provider: provider))
    }

    func testLongNotesStartCollapsedAndToggle() {
        let long = (1...10).map { "Paragraph \($0)" }.joined(separator: "\n\n")
        let sut = makeDetail(CodeExtrasFixtures.release("v1", body: long), provider: MockCodeHostProvider(host: .github))

        XCTAssertTrue(sut.uiState.canCollapseNotes)
        XCTAssertEqual(sut.uiState.visibleNoteBlocks, CodeReleaseDetailUiState.collapsedNoteBlocks)
        sut.toggleNotes()
        XCTAssertTrue(sut.uiState.isNotesExpanded)
        XCTAssertNil(sut.uiState.visibleNoteBlocks)
        sut.toggleNotes()
        XCTAssertFalse(sut.uiState.isNotesExpanded)
    }

    func testShortOrEmptyNotesNeverCollapse() {
        let short = makeDetail(CodeExtrasFixtures.release("v1", body: "## Fixes\n\n- One"), provider: MockCodeHostProvider(host: .github))
        XCTAssertFalse(short.uiState.canCollapseNotes)
        XCTAssertNil(short.uiState.visibleNoteBlocks)
        short.toggleNotes()
        XCTAssertFalse(short.uiState.isNotesExpanded)

        let empty = makeDetail(CodeExtrasFixtures.release("v1", body: "  \n"), provider: MockCodeHostProvider(host: .github))
        XCTAssertNil(empty.uiState.notes)
    }

    func testAssetsListBinariesBeforeSourceArchivesWithSizes() {
        let assets = [
            CodeReleaseAsset(id: "zip", name: "zip", isSourceArchive: true),
            CodeReleaseAsset(id: "bin", name: "App.xcframework.zip", size: 50_331_648),
            CodeReleaseAsset(id: "tar", name: "tar.gz", isSourceArchive: true)
        ]
        let sut = makeDetail(CodeExtrasFixtures.release("v1", assets: assets), provider: MockCodeHostProvider(host: .github))

        XCTAssertEqual(sut.uiState.assets.map(\.id), ["bin", "zip", "tar"])
        XCTAssertEqual(CodeReleaseDetailView<CodeReleaseDetailViewModel>.title(of: assets[0]), CodeDiscoveryCopy.sourceCode("zip"))
        XCTAssertEqual(CodeReleaseDetailView<CodeReleaseDetailViewModel>.title(of: assets[1]), "App.xcframework.zip")
        XCTAssertNotNil(CodeReleaseDetailView<CodeReleaseDetailViewModel>.size(of: assets[1]))
        XCTAssertNil(CodeReleaseDetailView<CodeReleaseDetailViewModel>.size(of: assets[0]))
    }

    func testRefreshReadsTheTagAgainAndKeepsTheLatestMark() async {
        let provider = MockCodeHostProvider(host: .github)
        var fresh = CodeExtrasFixtures.release("v2.6.1", body: "Updated notes")
        fresh.isLatest = false
        provider.releaseByTagResult = .success(fresh)
        let sut = makeDetail(CodeExtrasFixtures.release("v2.6.1", latest: true), provider: provider)

        await sut.refresh()

        XCTAssertEqual(provider.discoveryCalls, ["release:v2.6.1"])
        XCTAssertEqual(sut.uiState.release.body, "Updated notes")
        XCTAssertTrue(sut.uiState.release.isLatest)
        XCTAssertNil(sut.uiState.error)
        XCTAssertEqual(analytics.results(of: .refresh), [.success])
    }

    func testRefreshFailureKeepsTheReleaseShown() async {
        let provider = MockCodeHostProvider(host: .github)
        provider.releaseByTagResult = .failure(.offline)
        let release = CodeExtrasFixtures.release("v2.6.1", latest: true)
        let sut = makeDetail(release, provider: provider)

        await sut.refresh()

        XCTAssertEqual(sut.uiState.release, release)
        XCTAssertEqual(sut.uiState.error, CodeHostError.offline.message(host: .github))

        provider.releaseByTagResult = .success(nil)
        await sut.refresh()
        XCTAssertEqual(sut.uiState.error, CodeHostError.notFound.message(host: .github), "A deleted release")
    }

    // MARK: - Contributors

    private func makeContributors(_ host: CodeHostKind = .github, provider: MockCodeHostProvider) -> CodeContributorsViewModel {
        CodeContributorsViewModel(repository: CodeHostFixtures.repository(host), account: account(host), keychain: keychain,
                                  analytics: analytics, providers: MockCodeHostProviderFactory(provider: provider))
    }

    func testContributorsLoadMostCommitsFirst() async {
        let provider = MockCodeHostProvider(host: .gitlab)
        provider.contributorsResult = .success([CodeExtrasFixtures.contributor("b", 3), CodeExtrasFixtures.contributor("a", 40)])
        let sut = makeContributors(.gitlab, provider: provider)

        await sut.load()
        await sut.load()

        XCTAssertEqual(sut.uiState.contributors.map(\.login), ["a", "b"])
        XCTAssertEqual(provider.discoveryCalls, ["contributors"], "Loaded once")
    }

    func testContributorsErrorAndTrackedRefresh() async {
        let provider = MockCodeHostProvider(host: .github)
        provider.contributorsResult = .failure(.offline)
        let sut = makeContributors(provider: provider)

        await sut.refresh()

        XCTAssertEqual(sut.uiState.error, CodeHostError.offline.message(host: .github))
        XCTAssertEqual(analytics.results(of: .refresh), [.failure])
    }

    func testContributorsOnAzureDevOpsReadNothing() async {
        let provider = MockCodeHostProvider(host: .azureDevOps)
        provider.contributorsResult = .success([CodeExtrasFixtures.contributor("a", 1)])
        let sut = makeContributors(.azureDevOps, provider: provider)

        await sut.load()

        XCTAssertTrue(sut.uiState.contributors.isEmpty)
        XCTAssertTrue(provider.discoveryCalls.isEmpty)
    }

    // MARK: - Header stats

    func testStatsRowFormatsCountsAndKeepsOnlySafeWebsites() {
        XCTAssertFalse(CodeRepositoryStatsRow.compact(1_234).isEmpty)
        XCTAssertNotEqual(CodeRepositoryStatsRow.compact(1_234), "1234", "Compact notation")

        let site = CodeRepositoryStatsRow.website(of: CodeRepositoryExtras(website: URL(string: "https://www.example.com/docs")))
        XCTAssertEqual(site?.title, "example.com")
        XCTAssertNil(CodeRepositoryStatsRow.website(of: CodeRepositoryExtras(website: URL(string: "javascript:alert(1)"))))
        XCTAssertNil(CodeRepositoryStatsRow.website(of: .empty))
    }

    // MARK: - Routes

    func testNavigationPushesTheExtrasRoutes() {
        var routes: [HomeRoute] = []
        let coordinator = HomeCoordinator(routeHandler: { routes.append($0) })
        let repository = CodeHostFixtures.repository()
        let account = CodeHostFixtures.account()
        let release = CodeExtrasFixtures.release("v1.0.0")

        coordinator.navigateToCodeReleases(repository: repository, account: account)
        coordinator.navigateToCodeReleaseDetail(release: release, repository: repository, account: account)
        coordinator.navigateToCodeContributors(repository: repository, account: account)
        coordinator.navigateToCodeReadme(CodeExtrasFixtures.readme, repository: repository)

        XCTAssertEqual(routes, [
            .codeReleases(repository: repository, account: account),
            .codeReleaseDetail(release: release, repository: repository, account: account),
            .codeContributors(repository: repository, account: account),
            .codeReadme(readme: CodeExtrasFixtures.readme, repository: repository)
        ])
    }
}
