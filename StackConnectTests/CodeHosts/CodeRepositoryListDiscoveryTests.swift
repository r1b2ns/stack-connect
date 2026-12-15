import Combine
import XCTest
import StackProtocols
@testable import StackConnect

/// The account repository list's discovery (plan
/// `code-repositories-and-feed.md`, phase 3): the Mine / Watching / Starred
/// scopes and their counts per host, favorites, the search on the whole
/// host (debounce, cancel, sort, paging, stale answers), Azure DevOps
/// without any of it, and the list unchanged with `codeDiscovery` OFF.
@MainActor
final class CodeRepositoryListDiscoveryTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var provider: MockCodeHostProvider!
    private var factory: MockCodeHostProviderFactory!
    private var statuses: MockAccountStatusProvider!
    private var flagChanges: PassthroughSubject<Void, Never>!

    private let one = CodeHostFixtures.repository(path: "octo/one", id: "1")
    private let two = CodeHostFixtures.repository(path: "octo/two", id: "2", branch: "develop")

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        statuses = MockAccountStatusProvider()
        flagChanges = PassthroughSubject()
        useHost(.github)
    }

    override func tearDown() async throws {
        storage = nil
        keychain = nil
        analytics = nil
        provider = nil
        factory = nil
        statuses = nil
        flagChanges = nil
        try await super.tearDown()
    }

    private func useHost(_ host: CodeHostKind) {
        provider = MockCodeHostProvider(host: host)
        factory = MockCodeHostProviderFactory(provider: provider)
    }

    private func account(_ type: ProviderType = .github) async throws -> AccountModel {
        let account = CodeHostFixtures.account(type, id: "acc-\(type.rawValue)")
        switch type {
        case .gitlab:      CodeHostCredentials(host: .gitlab, token: "t").save(accountId: account.id, keychain: keychain)
        case .azureDevOps: CodeHostCredentials(host: .azureDevOps, token: "t", organization: "contoso").save(accountId: account.id, keychain: keychain)
        default:           CodeHostCredentials(host: .github, token: "t").save(accountId: account.id, keychain: keychain)
        }
        try await storage.save(account, id: account.id)
        return account
    }

    private func discoveryFlags(_ on: Bool = true) -> FeatureFlags {
        FeatureFlags.testing([.codeBrowsing: true, .codeDiscovery: on])
    }

    private func makeList(_ account: AccountModel, flags: FeatureFlags, debounce: Duration = .zero) -> CodeRepositoryListViewModel {
        CodeRepositoryListViewModel(account: account, storage: storage, keychain: keychain, analytics: analytics,
                                    providers: factory, statusProvider: statuses, featureFlags: flags,
                                    flagChanges: flagChanges.eraseToAnyPublisher(), searchDebounce: debounce)
    }

    private func page(_ items: [CodeDiscoveredRepository], next: String? = nil) -> Result<CodePage<CodeDiscoveredRepository>, CodeHostError> {
        .success(CodePage(items: items, nextCursor: next))
    }

    private var searchCalls: [String] {
        provider.discoveryCalls.filter { $0.hasPrefix("search:") }
    }

    private func search(_ sut: CodeRepositoryListViewModel, _ query: String) async {
        sut.uiState.searchQuery = query
        sut.searchQueryDidChange()
        await sut.searchTask?.value
    }

    // MARK: - Flag OFF

    func testWithTheFlagOffTheListIsAsBefore() async throws {
        provider.repositoriesResult = .success([one, two])
        provider.starredResult = .success([CodeExtrasFixtures.discovered("swift/swift", id: "9")])
        let account = try await account()
        try await CodeRepositoryAnnotationStore(storage: storage).setFavorite(true, repository: one, accountId: account.id)
        let sut = makeList(account, flags: discoveryFlags(false))

        await sut.load()
        await search(sut, "o")

        XCTAssertFalse(sut.uiState.isDiscoveryEnabled)
        XCTAssertTrue(provider.discoveryCalls.isEmpty, "no starred, watched or search read")
        XCTAssertEqual(sut.uiState.availableScopes, [])
        XCTAssertFalse(sut.uiState.showsScopes)
        XCTAssertFalse(sut.uiState.showsGlobalSearch)
        XCTAssertEqual(sut.uiState.favoriteRepositories, [one], "favorites stay on top while searching, as before")
        XCTAssertEqual(sut.uiState.regularRepositories, [two])
        XCTAssertFalse(sut.uiState.isWatched(two))
    }

    func testWithTheFlagOffAnEmptySearchShowsTheEmptyState() async throws {
        provider.repositoriesResult = .success([one])
        let sut = makeList(try await account(), flags: discoveryFlags(false))
        await sut.load()

        sut.uiState.searchQuery = "nothing"

        XCTAssertTrue(sut.uiState.showsEmptyState)
    }

    // MARK: - Scopes

    func testGitHubLoadsStarredAndWatchedWithTheirCounts() async throws {
        let external = CodeExtrasFixtures.discovered("swift/swift", id: "9", stars: 60_000, language: "C++")
        provider.repositoriesResult = .success([one, two])
        provider.starredResult = .success([external])
        provider.watchedResult = .success([CodeDiscoveredRepository(repository: two, extras: .empty), external])
        let sut = makeList(try await account(), flags: discoveryFlags())

        await sut.load()

        XCTAssertEqual(sut.uiState.availableScopes, [.mine, .watching, .starred])
        XCTAssertTrue(sut.uiState.showsScopes)
        XCTAssertEqual(sut.uiState.count(of: .mine), 2)
        XCTAssertEqual(sut.uiState.count(of: .watching), 2)
        XCTAssertEqual(sut.uiState.count(of: .starred), 1)
        XCTAssertTrue(sut.uiState.isWatched(two), "the eye on the Mine row too")
        XCTAssertFalse(sut.uiState.isWatched(one))
        XCTAssertEqual(sut.uiState.regularRepositories, [one, two])
        XCTAssertEqual(CodeRepositoryListCopy.chipTitle(.watching, count: 2), "Watching · 2")
    }

    func testSelectingAScopeListsItsRepositories() async throws {
        let external = CodeExtrasFixtures.discovered("swift/swift", id: "9")
        provider.repositoriesResult = .success([one])
        provider.starredResult = .success([external])
        let sut = makeList(try await account(), flags: discoveryFlags())
        await sut.load()

        sut.selectScope(.starred)

        XCTAssertEqual(sut.uiState.scope, .starred)
        XCTAssertEqual(sut.uiState.regularRepositories, [external.repository])
        XCTAssertFalse(sut.uiState.isAccountRepository(external.repository), "no archive for a repository of elsewhere")
        XCTAssertEqual(analytics.trackedEvents.last?.parameters[AnalyticsParameterKey.kind], .string("starred"))
    }

    func testAScopeThatFailedShowsItsErrorAndKeepsTheOthers() async throws {
        provider.repositoriesResult = .success([one])
        provider.starredResult = .failure(.rateLimited(retryAfter: nil))
        provider.watchedResult = .success([])
        let sut = makeList(try await account(), flags: discoveryFlags())
        await sut.load()

        XCTAssertNil(sut.uiState.count(of: .starred))
        XCTAssertEqual(sut.uiState.count(of: .watching), 0)
        sut.selectScope(.starred)
        XCTAssertNotNil(sut.uiState.scopeError)
        XCTAssertEqual(sut.uiState.regularRepositories, [])
    }

    func testFavoritesIncludeWatchedOnesAndHideWhileSearching() async throws {
        let external = CodeExtrasFixtures.discovered("swift/swift", id: "9")
        provider.repositoriesResult = .success([one, two])
        provider.watchedResult = .success([external])
        let account = try await account()
        let annotations = CodeRepositoryAnnotationStore(storage: storage)
        try await annotations.setFavorite(true, repository: one, accountId: account.id)
        try await annotations.setFavorite(true, repository: external.repository, accountId: account.id)
        let sut = makeList(account, flags: discoveryFlags())
        await sut.load()

        XCTAssertEqual(sut.uiState.favoriteRepositories, [one, external.repository])
        XCTAssertEqual(sut.uiState.regularRepositories, [two], "the favorites aren't repeated below")

        sut.uiState.searchQuery = "one"
        XCTAssertEqual(sut.uiState.favoriteRepositories, [], "while searching, the account section lists them")
        XCTAssertEqual(sut.uiState.regularRepositories, [one])
    }

    func testArchivedRepositoriesLeaveEveryScope() async throws {
        provider.repositoriesResult = .success([one, two])
        provider.watchedResult = .success([CodeDiscoveredRepository(repository: two, extras: .empty)])
        let account = try await account()
        try await CodeRepositoryAnnotationStore(storage: storage).setArchived(true, repository: two, accountId: account.id)
        let sut = makeList(account, flags: discoveryFlags())
        await sut.load()

        XCTAssertEqual(sut.uiState.count(of: .mine), 1)
        XCTAssertEqual(sut.uiState.count(of: .watching), 0)
    }

    func testGitLabChecksWatchingAmongTheKnownProjects() async throws {
        useHost(.gitlab)
        let mine = CodeHostFixtures.repository(.gitlab, path: "group/app", id: "41")
        let starredOnly = CodeExtrasFixtures.discovered("open/tiles", id: "52", host: .gitlab)
        provider.repositoriesResult = .success([mine])
        provider.starredResult = .success([starredOnly, CodeDiscoveredRepository(repository: mine, extras: .empty)])
        provider.watchedResult = .success([CodeDiscoveredRepository(repository: mine, extras: .empty)])
        let sut = makeList(try await account(.gitlab), flags: discoveryFlags())

        await sut.load()

        XCTAssertEqual(provider.discoveryCalls, ["starred", "watched"])
        XCTAssertEqual(provider.watchedKnown.last, [mine, starredOnly.repository], "the account's and the starred ones, once each")
        XCTAssertEqual(sut.uiState.availableScopes, [.mine, .watching, .starred])
        XCTAssertTrue(CodeRepositoryListCopy.scopeFooter(.watching, host: .gitlab).contains("GitLab has no list"))
    }

    // MARK: - Azure DevOps

    func testAzureDevOpsHasNoScopesNorSearchOnTheHost() async throws {
        useHost(.azureDevOps)
        let ios = CodeHostFixtures.repository(.azureDevOps, path: "contoso/Mobile/ios", id: "a1")
        let api = CodeHostFixtures.repository(.azureDevOps, path: "contoso/Backend/api", id: "a2")
        provider.repositoriesResult = .success([ios, api])
        let sut = makeList(try await account(.azureDevOps), flags: discoveryFlags())

        await sut.load()
        await search(sut, "ios")

        XCTAssertTrue(sut.uiState.isDiscoveryEnabled)
        XCTAssertEqual(sut.uiState.availableScopes, [.mine])
        XCTAssertFalse(sut.uiState.showsScopes, "no lone chip")
        XCTAssertFalse(sut.uiState.showsGlobalSearch)
        XCTAssertTrue(provider.discoveryCalls.isEmpty, "the mock answers anything: the list asked the host's capabilities")
        XCTAssertEqual(sut.uiState.regularRepositories, [ios], "the organization filtered on device")
    }

    func testAzureDevOpsSearchWithoutMatchKeepsTheList() async throws {
        useHost(.azureDevOps)
        provider.repositoriesResult = .success([CodeHostFixtures.repository(.azureDevOps, path: "contoso/Mobile/ios", id: "a1")])
        let sut = makeList(try await account(.azureDevOps), flags: discoveryFlags())
        await sut.load()

        sut.uiState.searchQuery = "zzz"

        XCTAssertFalse(sut.uiState.showsEmptyState, "the section says no repository matches")
        XCTAssertEqual(sut.uiState.regularRepositories, [])
    }

    // MARK: - Search on the host

    func testTheSearchIsDebouncedAndCancelsThePreviousWords() async throws {
        provider.repositoriesResult = .success([one])
        provider.searchPages["swift bit|bestMatch|"] = page([CodeExtrasFixtures.discovered("x/swift-bitcoin", id: "7", stars: 1_200, language: "Swift")])
        let sut = makeList(try await account(), flags: discoveryFlags(), debounce: .milliseconds(80))
        await sut.load()

        sut.uiState.searchQuery = "swift"
        sut.searchQueryDidChange()
        let first = sut.searchTask
        XCTAssertTrue(sut.uiState.globalSearch.isLoading)
        sut.uiState.searchQuery = "swift bit"
        sut.searchQueryDidChange()
        await first?.value
        await sut.searchTask?.value

        XCTAssertEqual(searchCalls, ["search:swift bit|bestMatch|"], "only the last words reach the host")
        XCTAssertTrue(sut.uiState.showsGlobalSearch)
        XCTAssertEqual(sut.uiState.globalSearch.results.map(\.repository.fullPath), ["x/swift-bitcoin"])
        XCTAssertEqual(sut.uiState.globalSearch.query, "swift bit")
        XCTAssertFalse(sut.uiState.globalSearch.isLoading)
    }

    func testTheSameWordsAreNotSearchedAgain() async throws {
        provider.searchPages["one|bestMatch|"] = page([CodeExtrasFixtures.discovered("x/one", id: "7")])
        let sut = makeList(try await account(), flags: discoveryFlags())
        await sut.load()

        await search(sut, "one")
        await search(sut, "one ")

        XCTAssertEqual(searchCalls.count, 1)
        XCTAssertFalse(sut.uiState.globalSearch.isLoading)
    }

    func testTheSortSearchesAgainRightAway() async throws {
        let small = CodeExtrasFixtures.discovered("x/small", id: "7", stars: 5)
        let big = CodeExtrasFixtures.discovered("x/big", id: "8", stars: 900)
        provider.searchPages["kit|bestMatch|"] = page([small, big])
        provider.searchPages["kit|mostStars|"] = page([big, small])
        let sut = makeList(try await account(), flags: discoveryFlags(), debounce: .seconds(5))
        await sut.load()
        sut.uiState.searchQuery = "kit"
        sut.searchQueryDidChange()

        sut.setSearchSort(.mostStars)
        await sut.searchTask?.value

        XCTAssertEqual(searchCalls, ["search:kit|mostStars|"], "the debounced best match search was replaced")
        XCTAssertEqual(sut.uiState.globalSearch.sort, .mostStars)
        XCTAssertEqual(sut.uiState.globalSearch.results, [big, small])
        XCTAssertEqual(analytics.trackedEvents.last?.parameters[AnalyticsParameterKey.kind], .string("mostStars"))
    }

    func testTheNextPageIsAppendedUpToTheCap() async throws {
        let first = (0..<30).map { CodeExtrasFixtures.discovered("x/a\($0)", id: "a\($0)") }
        let second = (0..<30).map { CodeExtrasFixtures.discovered("x/b\($0)", id: "b\($0)") }
        let third = (0..<40).map { CodeExtrasFixtures.discovered("x/c\($0)", id: "c\($0)") }
        provider.searchPages["x|bestMatch|"] = page(first, next: "2")
        provider.searchPages["x|bestMatch|2"] = page(second, next: "3")
        provider.searchPages["x|bestMatch|3"] = page(third, next: "4")
        let sut = makeList(try await account(), flags: discoveryFlags())
        await sut.load()
        await search(sut, "x")

        await sut.loadMoreSearchResultsIfNeeded(after: first[3])
        XCTAssertEqual(sut.uiState.globalSearch.results.count, 30, "only the last row asks for more")

        await sut.loadMoreSearchResultsIfNeeded(after: first[29])
        await sut.loadMoreSearchResultsIfNeeded(after: second[29])

        XCTAssertEqual(sut.uiState.globalSearch.results.count, CodeRepositoryListViewModel.maxSearchResults)
        XCTAssertNil(sut.uiState.globalSearch.nextCursor, "capped: no more pages")
    }

    func testAnAnswerForOldWordsIsDropped() async throws {
        provider.searchPages["old|bestMatch|"] = page([CodeExtrasFixtures.discovered("x/old", id: "7")])
        provider.searchDelayNanoseconds = 150_000_000
        let sut = makeList(try await account(), flags: discoveryFlags())
        await sut.load()
        sut.uiState.searchQuery = "old"
        sut.searchQueryDidChange()
        let running = sut.searchTask
        try await Task.sleep(nanoseconds: 30_000_000)

        sut.uiState.searchQuery = ""
        sut.searchQueryDidChange()
        await running?.value

        XCTAssertFalse(sut.uiState.showsGlobalSearch)
        XCTAssertEqual(sut.uiState.globalSearch.results, [])
        XCTAssertFalse(sut.uiState.globalSearch.isLoading)
    }

    func testASearchFailureIsShownInItsSection() async throws {
        provider.searchPages["x|bestMatch|"] = .failure(.rateLimited(retryAfter: nil))
        let sut = makeList(try await account(), flags: discoveryFlags())
        await sut.load()

        await search(sut, "x")

        XCTAssertNotNil(sut.uiState.globalSearch.error)
        XCTAssertTrue(sut.uiState.globalSearch.hasLoaded)
        XCTAssertFalse(sut.uiState.globalSearch.isLoading)
    }

    func testAWatchedResultShowsTheEye() async throws {
        let watched = CodeExtrasFixtures.discovered("x/watched", id: "7")
        provider.watchedResult = .success([watched])
        provider.searchPages["x|bestMatch|"] = page([watched, CodeExtrasFixtures.discovered("x/other", id: "8")])
        let sut = makeList(try await account(), flags: discoveryFlags())
        await sut.load()
        await search(sut, "x")

        XCTAssertEqual(sut.uiState.globalSearch.results.map(sut.uiState.isWatched), [true, false])
    }

    // MARK: - Live flag

    func testTurningTheFlagOffLiveResetsTheScopeAndTheSearch() async throws {
        provider.repositoriesResult = .success([one])
        provider.starredResult = .success([CodeExtrasFixtures.discovered("x/s", id: "7")])
        provider.searchPages["o|bestMatch|"] = page([CodeExtrasFixtures.discovered("x/o", id: "8")])
        let flags = discoveryFlags()
        let sut = makeList(try await account(), flags: flags)
        await sut.load()
        sut.selectScope(.starred)
        await search(sut, "o")

        flags.setEnabled(false, for: .codeDiscovery)
        flagChanges.send()

        XCTAssertFalse(sut.uiState.isDiscoveryEnabled)
        XCTAssertEqual(sut.uiState.scope, .mine)
        XCTAssertNil(sut.uiState.starred)
        XCTAssertEqual(sut.uiState.globalSearch.results, [])
        XCTAssertFalse(sut.uiState.showsScopes)
    }
}
