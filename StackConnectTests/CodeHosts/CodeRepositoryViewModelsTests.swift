import XCTest
import StackProtocols
@testable import StackConnect

/// A code host account's screens: the repository list (offline-first cache,
/// sync toast, scope, search, lazy row summaries, invalid token → Update
/// Token) and the repository detail (latest run and pull requests loaded on
/// their own). Plus the cascade deletion of a code host account.
@MainActor
final class CodeRepositoryViewModelsTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var provider: MockCodeHostProvider!
    private var factory: MockCodeHostProviderFactory!
    private var statuses: MockAccountStatusProvider!
    private var now = Date(timeIntervalSince1970: 1_790_000_000)

    private let one = CodeHostFixtures.repository(path: "octo/one", id: "1")
    private let two = CodeHostFixtures.repository(path: "octo/two", id: "2", branch: "develop")

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        provider = MockCodeHostProvider(host: .github)
        factory = MockCodeHostProviderFactory(provider: provider)
        statuses = MockAccountStatusProvider()
    }

    override func tearDown() async throws {
        storage = nil
        keychain = nil
        analytics = nil
        provider = nil
        factory = nil
        statuses = nil
        try await super.tearDown()
    }

    private func account(scope: [String]? = nil) -> AccountModel {
        let account = CodeHostFixtures.account(.github, id: "gh-1", scope: scope)
        CodeHostCredentials(host: .github, token: "t").save(accountId: account.id, keychain: keychain)
        return account
    }

    private func makeList(_ account: AccountModel) -> CodeRepositoryListViewModel {
        CodeRepositoryListViewModel(account: account, storage: storage, keychain: keychain, analytics: analytics,
                                    providers: factory, statusProvider: statuses, now: { [unowned self] in self.now })
    }

    private func cache(for account: AccountModel) async throws -> CodeRepositoryListCache? {
        try await storage.fetch(CodeRepositoryListCache.self, id: CodeRepositoryListCache.storageId(accountId: account.id))
    }

    // MARK: - List

    func testLoadSyncsFromTheHostAndCachesTheList() async throws {
        provider.repositoriesResult = .success([one, two])
        let account = account()
        try await storage.save(account, id: account.id)
        let sut = makeList(account)

        await sut.load()

        XCTAssertEqual(sut.uiState.repositories, [one, two])
        XCTAssertFalse(sut.uiState.isLoading)
        XCTAssertFalse(sut.uiState.showSyncToast, "nothing cached: no toast, a spinner")
        XCTAssertNil(sut.uiState.error)
        let cached = try await cache(for: account)
        XCTAssertEqual(cached?.repositories, [one, two])
    }

    func testTheCachedListShowsFirstWithTheSyncToast() async throws {
        let account = account()
        try await storage.save(CodeRepositoryListCache(accountId: account.id, repositories: [one], fetchedAt: now),
                               id: CodeRepositoryListCache.storageId(accountId: account.id))
        provider.repositoriesResult = .failure(.offline)
        let sut = makeList(account)

        await sut.load()

        XCTAssertEqual(sut.uiState.repositories, [one])
        XCTAssertTrue(sut.uiState.showSyncToast)
        XCTAssertNil(sut.uiState.error, "offline with a cached list: the offline banner says it")
    }

    func testTheScopeNarrowsTheList() async {
        provider.repositoriesResult = .success([one, two])
        let sut = makeList(account(scope: ["octo/two"]))

        await sut.load()

        XCTAssertEqual(sut.uiState.repositories.map(\.fullPath), ["octo/two"])
    }

    func testSearchMatchesPathAndBranch() async {
        provider.repositoriesResult = .success([one, two])
        let sut = makeList(account())
        await sut.load()

        sut.uiState.searchQuery = "develop"
        XCTAssertEqual(sut.uiState.filteredRepositories, [two])
        sut.uiState.searchQuery = "ONE"
        XCTAssertEqual(sut.uiState.filteredRepositories, [one])
        sut.uiState.searchQuery = " "
        XCTAssertEqual(sut.uiState.filteredRepositories.count, 2)
    }

    func testARejectedTokenOffersUpdateToken() async {
        provider.repositoriesResult = .failure(.invalidToken)
        let sut = makeList(account())

        await sut.load()

        XCTAssertEqual(sut.uiState.reconnectMethod, .accessToken)
        XCTAssertEqual(sut.uiState.error, CodeHostError.invalidToken.message(host: .github))
    }

    func testAMissingTokenIsAnError() async {
        let sut = makeList(CodeHostFixtures.account(.github, id: "no-token"))

        await sut.load()

        XCTAssertNotNil(sut.uiState.error)
        XCTAssertEqual(provider.repositoriesCalls, 0)
    }

    func testRefreshIsTracked() async {
        provider.repositoriesResult = .success([one])
        let sut = makeList(account())

        await sut.refresh()

        XCTAssertEqual(analytics.results(of: .refresh), [.success])
    }

    // MARK: - Row summaries

    func testASummaryLoadsOnceWithinItsLifetime() async throws {
        provider.repositoriesResult = .success([one])
        provider.runs[one.id] = .success(CodeHostFixtures.run(.failed))
        provider.pullRequests[one.id] = .success([CodeHostFixtures.pull(1), CodeHostFixtures.pull(2)])
        let account = account()
        try await storage.save(account, id: account.id)
        let sut = makeList(account)
        await sut.load()

        await sut.loadSummaryIfNeeded(for: one)
        await sut.loadSummaryIfNeeded(for: one)

        let summary = try XCTUnwrap(sut.uiState.summaries[one.id])
        XCTAssertEqual(summary.latestRun?.status, .failed)
        XCTAssertEqual(summary.openPullRequestCount, 2)
        XCTAssertEqual(provider.runCalls, 1)
        let cached = try await cache(for: account)
        XCTAssertEqual(cached?.summaries[one.id]?.openPullRequestCount, 2, "cached with the list")

        now = now.addingTimeInterval(CodeRepositoryListViewModel.summaryLifetime + 1)
        await sut.loadSummaryIfNeeded(for: one)
        XCTAssertEqual(provider.runCalls, 2, "stale: loads again")
    }

    func testASummaryKeepsThePartThatLoaded() async throws {
        provider.runs[one.id] = .failure(.missingScope)
        provider.pullRequests[one.id] = .success([CodeHostFixtures.pull(1)])
        let sut = makeList(account())

        await sut.loadSummaryIfNeeded(for: one)

        let summary = try XCTUnwrap(sut.uiState.summaries[one.id])
        XCTAssertNil(summary.latestRun)
        XCTAssertEqual(summary.openPullRequestCount, 1)
    }

    // MARK: - Detail

    private func makeDetail(_ repository: CodeRepository, account: AccountModel) -> CodeRepositoryDetailViewModel {
        CodeRepositoryDetailViewModel(repository: repository, account: account, keychain: keychain, analytics: analytics, providers: factory)
    }

    func testDetailLoadsTheLatestRunAndPullRequests() async {
        provider.runs[one.id] = .success(CodeHostFixtures.run(.succeeded))
        provider.pullRequests[one.id] = .success([CodeHostFixtures.pull(7, draft: true)])
        let sut = makeDetail(one, account: account())

        await sut.load()

        XCTAssertTrue(sut.uiState.hasLoaded)
        XCTAssertEqual(sut.uiState.latestRun?.status, .succeeded)
        XCTAssertEqual(sut.uiState.pullRequests.map(\.number), [7])
        XCTAssertNil(sut.uiState.runError)
        XCTAssertNil(sut.uiState.pullRequestsError)
    }

    func testDetailShowsPullRequestsWhenTheRunFails() async {
        provider.runs[one.id] = .failure(.missingScope)
        provider.pullRequests[one.id] = .success([CodeHostFixtures.pull(1)])
        let sut = makeDetail(one, account: account())

        await sut.refresh()

        XCTAssertEqual(sut.uiState.runError, CodeHostError.missingScope.message(host: .github))
        XCTAssertEqual(sut.uiState.pullRequests.count, 1)
        XCTAssertEqual(analytics.results(of: .refresh), [.failure])
    }

    func testDetailWithoutATokenSaysSo() async {
        let sut = makeDetail(one, account: CodeHostFixtures.account(.github, id: "no-token"))

        await sut.load()

        XCTAssertNotNil(sut.uiState.runError)
        XCTAssertNotNil(sut.uiState.pullRequestsError)
        XCTAssertTrue(sut.uiState.hasLoaded)
    }

    // MARK: - Deletion

    func testDeletingACodeHostAccountRemovesItsTokenAndCachedRepositories() async throws {
        let account = account()
        let other = CodeHostFixtures.account(.gitlab, id: "gl-1")
        CodeHostCredentials(host: .gitlab, token: "keep").save(accountId: other.id, keychain: keychain)
        try await storage.save(account, id: account.id)
        try await storage.save(other, id: other.id)
        for owner in [account, other] {
            try await storage.save(CodeRepositoryListCache(accountId: owner.id, repositories: [one], fetchedAt: now),
                                   id: CodeRepositoryListCache.storageId(accountId: owner.id))
        }

        try await AccountCascadeDeleter.delete(account, storage: storage, keychain: keychain)

        let deletedCache = try await cache(for: account)
        let keptCache = try await cache(for: other)
        let remaining = try await storage.fetchAll(AccountModel.self)
        XCTAssertNil(CodeHostCredentials.load(accountId: account.id, keychain: keychain))
        XCTAssertNil(deletedCache)
        XCTAssertNotNil(CodeHostCredentials.load(accountId: other.id, keychain: keychain), "other accounts keep theirs")
        XCTAssertNotNil(keptCache)
        XCTAssertEqual(remaining.map(\.id), [other.id])
    }
}
