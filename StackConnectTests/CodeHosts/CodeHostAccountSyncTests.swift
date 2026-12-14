import XCTest
@testable import StackConnect

/// Today's code host sync (plan `today.md` §6.1, §6.2): the watched set,
/// what `CodeHostAccountSync` stores per repository, how failures land in the
/// account's `SyncMetadata`, the rate-limit pause, the account cascade and
/// the `SyncService` gate on the flags.
@MainActor
final class CodeHostAccountSyncTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var provider: MockCodeHostProvider!
    private var now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() async throws {
        storage = MockPersistentStorable()
        provider = MockCodeHostProvider(host: .github, user: .success(CodeHostUser(login: "octocat")))
        now = Date(timeIntervalSince1970: 1_800_000_000)
    }

    private let account = CodeHostFixtures.account(.github, id: "code.1")

    private func repo(_ name: String, hoursAgo: Double) -> CodeRepository {
        var repository = CodeHostFixtures.repository(.github, path: "octo/\(name)", id: name)
        repository.lastActivityAt = Date(timeIntervalSince1970: 1_800_000_000 - hoursAgo * 3600)
        return repository
    }

    private func run(_ id: String, _ conclusion: CodePipelineConclusion?, state: CodePipelineState = .completed,
                     minutesAgo: Double = 10) -> CodePipelineRun {
        var run = CodeHostFixtures.run(conclusion, state: state).with(id: id)
        run.startedAt = now.addingTimeInterval(-minutesAgo * 60)
        return run
    }

    private func makeSUT() -> CodeHostAccountSync {
        let clock = now
        return CodeHostAccountSync(account: account, provider: provider, storage: storage, now: { clock })
    }

    private func seed(repositories: [CodeRepository], fetchedHoursAgo: Double = 1) async throws {
        try await storage.save(account, id: account.id)
        let cache = CodeRepositoryListCache(accountId: account.id, repositories: repositories,
                                            fetchedAt: now.addingTimeInterval(-fetchedHoursAgo * 3600))
        try await storage.save(cache, id: CodeRepositoryListCache.storageId(accountId: account.id))
    }

    private func snapshot(_ repository: CodeRepository) async throws -> CodeHostRepositorySnapshot? {
        try await storage.fetch(CodeHostRepositorySnapshot.self,
                                id: CodeHostRepositorySnapshot.storageId(accountId: account.id, repositoryId: repository.id))
    }

    private func metadata() async throws -> SyncMetadata? {
        try await storage.fetch(SyncMetadata.self, id: "sync.account.\(account.id)")
    }

    // MARK: - Watched repositories

    func testWatchedAreFavoritesThenTheMostRecentlyPushed() {
        let repositories = (0..<12).map { repo("r\($0)", hoursAgo: Double($0)) }

        let watched = CodeHostWatchedRepositories.resolve(
            repositories: repositories,
            favoriteIds: [repositories[10].id, repositories[11].id],
            archivedIds: [repositories[0].id]
        )

        XCTAssertEqual(watched.map(\.name), ["r10", "r11", "r1", "r2", "r3", "r4", "r5"],
                       "favorites (most recently pushed first), then 5 recent; the archived most recent one never")
    }

    func testWatchedNeverPassTheCap() {
        let repositories = (0..<30).map { repo("r\($0)", hoursAgo: Double($0)) }

        let watched = CodeHostWatchedRepositories.resolve(
            repositories: repositories,
            favoriteIds: Set(repositories.prefix(20).map(\.id)),
            archivedIds: []
        )

        XCTAssertEqual(watched.count, CodeHostWatchedRepositories.cap)
    }

    func testWatchedWithoutFavoritesAreTheFiveMostRecentlyPushedNotArchived() {
        let repositories = (0..<9).map { repo("r\($0)", hoursAgo: Double($0)) }

        let watched = CodeHostWatchedRepositories.resolve(
            repositories: repositories,
            favoriteIds: [],
            archivedIds: [repositories[1].id]
        )

        XCTAssertEqual(watched.map(\.name), ["r0", "r2", "r3", "r4", "r5"])
    }

    func testWatchedReadAnnotationsFromStorage() async throws {
        let repositories = (0..<8).map { repo("r\($0)", hoursAgo: Double($0)) }
        let annotations = CodeRepositoryAnnotationStore(storage: storage)
        try await annotations.setFavorite(true, repository: repositories[7], accountId: account.id)
        try await annotations.setFavorite(true, repository: repositories[5], accountId: account.id)
        try await annotations.setArchived(true, repository: repositories[0], accountId: account.id)

        let watched = await CodeHostWatchedRepositories.load(accountId: account.id, repositories: repositories,
                                                              storage: storage)

        XCTAssertEqual(watched.map(\.name), ["r5", "r7", "r1", "r2", "r3", "r4", "r6"],
                       "favorites first, then the 5 most recent others; no project input any more")
    }

    // MARK: - Storing

    func testStoresRunsPullRequestsTagsAndTheUser() async throws {
        let hello = repo("hello", hoursAgo: 1)
        try await seed(repositories: [hello])
        var pull = CodeHostFixtures.pull(7)
        pull.requestedReviewers = ["octocat"]
        provider.recentRuns[hello.id] = .success([run("old", .succeeded, minutesAgo: 60), run("new", nil, state: .running, minutesAgo: 2)])
        provider.pullRequests[hello.id] = .success([pull])
        provider.tagsResult = .success([CodeTag(name: "v1.0", commitSHA: "a")])

        let change = await makeSUT().run()

        XCTAssertTrue(change.failedAccountIds.isEmpty)
        let storedValue = try await snapshot(hello)
        let stored = try XCTUnwrap(storedValue)
        XCTAssertEqual(stored.runs.map(\.id), ["new", "old"], "newest first")
        XCTAssertEqual(stored.pullRequests.first?.requestedReviewers, ["octocat"])
        XCTAssertEqual(stored.tags.map(\.name), ["v1.0"])
        XCTAssertEqual(stored.tagsFirstSeenAt["v1.0"], .distantPast, "a first sync's tags are not news")
        XCTAssertEqual(provider.lastRecentRunsSince, now.addingTimeInterval(-CodeHostAccountSync.runWindow))
        let accountSnapshotValue = try await storage.fetch(CodeHostAccountSnapshot.self, id: CodeHostAccountSnapshot.storageId(accountId: account.id))
        let accountSnapshot = try XCTUnwrap(accountSnapshotValue)
        XCTAssertEqual(accountSnapshot.user?.login, "octocat")
        XCTAssertEqual(accountSnapshot.watchedRepositoryIds, [hello.id])
        let metadataValue = try await metadata()
        let metadata = try XCTUnwrap(metadataValue)
        XCTAssertNil(metadata.lastError)
        XCTAssertEqual(metadata.appsSynced, 1)
    }

    func testANewTagIsFirstSeenAtTheSync() async throws {
        let hello = repo("hello", hoursAgo: 1)
        try await seed(repositories: [hello])
        provider.tagsResult = .success([CodeTag(name: "v1.0")])
        _ = await makeSUT().run()
        now = now.addingTimeInterval(3600)
        provider.tagsResult = .success([CodeTag(name: "v1.1"), CodeTag(name: "v1.0")])

        _ = await makeSUT().run()

        let storedValue = try await snapshot(hello)

        let stored = try XCTUnwrap(storedValue)
        XCTAssertEqual(stored.tagsFirstSeenAt["v1.1"], now)
        XCTAssertEqual(stored.tagsFirstSeenAt["v1.0"], .distantPast)
        XCTAssertEqual(stored.appearedAt(CodeTag(name: "v1.1")), now)
        XCTAssertNil(stored.appearedAt(CodeTag(name: "v1.0")))
    }

    func testAStaleRepositoryListIsFetchedAgainKeepingItsSummaries() async throws {
        let hello = repo("hello", hoursAgo: 1)
        let gone = repo("gone", hoursAgo: 2)
        try await storage.save(account, id: account.id)
        let summary = CodeRepositorySummary(latestRun: nil, openPullRequestCount: 3, loadedAt: now)
        try await storage.save(CodeRepositoryListCache(accountId: account.id, repositories: [hello, gone],
                                                       summaries: [hello.id: summary, gone.id: summary],
                                                       fetchedAt: now.addingTimeInterval(-7 * 3600)),
                               id: CodeRepositoryListCache.storageId(accountId: account.id))
        provider.repositoriesResult = .success([hello])

        _ = await makeSUT().run()

        XCTAssertEqual(provider.repositoriesCalls, 1)
        let cacheValue = try await storage.fetch(CodeRepositoryListCache.self, id: CodeRepositoryListCache.storageId(accountId: account.id))
        let cache = try XCTUnwrap(cacheValue)
        XCTAssertEqual(cache.repositories.map(\.id), [hello.id])
        XCTAssertEqual(Array(cache.summaries.keys), [hello.id])
        XCTAssertEqual(cache.fetchedAt, now)
    }

    func testAFreshRepositoryListIsNotFetched() async throws {
        try await seed(repositories: [repo("hello", hoursAgo: 1)])

        _ = await makeSUT().run()

        XCTAssertEqual(provider.repositoriesCalls, 0)
    }

    func testARepositoryNoLongerWatchedLosesItsSnapshot() async throws {
        let hello = repo("hello", hoursAgo: 1)
        let old = repo("old", hoursAgo: 2)
        try await seed(repositories: [hello, old])
        _ = await makeSUT().run()
        let value1 = try await snapshot(old)
        XCTAssertNotNil(value1)
        try await CodeRepositoryAnnotationStore(storage: storage).setArchived(true, repository: old, accountId: account.id)

        _ = await makeSUT().run()

        let value2 = try await snapshot(old)
        XCTAssertNil(value2)
        let value3 = try await snapshot(hello)
        XCTAssertNotNil(value3)
    }

    // MARK: - Failures

    func testARefusedTokenFailsTheAccountAndKeepsTheStoredData() async throws {
        let hello = repo("hello", hoursAgo: 1)
        try await seed(repositories: [hello])
        provider.recentRuns[hello.id] = .success([run("kept", .failed)])
        _ = await makeSUT().run()
        provider.recentRuns[hello.id] = .failure(.invalidToken)

        let change = await makeSUT().run()

        XCTAssertEqual(change.failedAccountIds, [account.id])
        XCTAssertEqual(change.failureCategories, [.invalidCredentials])
        let value4 = try await metadata()?.lastError
        XCTAssertEqual(value4, CodeHostError.invalidToken.message(host: .github))
        let value5 = try await snapshot(hello)?.runs.map(\.id)
        XCTAssertEqual(value5, ["kept"])
    }

    func testAMissingPermissionOnOnePartKeepsItsPreviousData() async throws {
        let hello = repo("hello", hoursAgo: 1)
        try await seed(repositories: [hello])
        provider.recentRuns[hello.id] = .success([run("kept", .succeeded)])
        _ = await makeSUT().run()
        provider.recentRuns[hello.id] = .failure(.missingScope)
        provider.pullRequests[hello.id] = .success([CodeHostFixtures.pull(9)])

        let change = await makeSUT().run()

        XCTAssertTrue(change.failedAccountIds.isEmpty)
        let storedValue = try await snapshot(hello)
        let stored = try XCTUnwrap(storedValue)
        XCTAssertEqual(stored.runs.map(\.id), ["kept"])
        XCTAssertEqual(stored.pullRequests.map(\.number), [9])
        let value6 = try await metadata()?.lastError
        XCTAssertNil(value6)
    }

    func testARateLimitPausesTheAccountUntilTheHostsReset() async throws {
        let hello = repo("hello", hoursAgo: 1)
        try await seed(repositories: [hello])
        provider.recentRuns[hello.id] = .failure(.rateLimited(retryAfter: 600))

        let first = await makeSUT().run()

        XCTAssertEqual(first.failedAccountIds, [account.id])
        let value7 = try await metadata()?.lastError
        XCTAssertEqual(value7, CodeHostError.rateLimited(retryAfter: 600).message(host: .github))
        let paused = try await storage.fetch(CodeHostAccountSnapshot.self, id: CodeHostAccountSnapshot.storageId(accountId: account.id))
        XCTAssertEqual(paused?.rateLimitedUntil, now.addingTimeInterval(600))

        now = now.addingTimeInterval(300)
        let second = await makeSUT().run()
        XCTAssertEqual(second.failedAccountIds, [account.id])
        XCTAssertEqual(provider.recentRunsCalls.count, 1, "no call while paused")

        now = now.addingTimeInterval(400)
        provider.recentRuns[hello.id] = .success([])
        let third = await makeSUT().run()
        XCTAssertTrue(third.failedAccountIds.isEmpty)
        XCTAssertEqual(provider.recentRunsCalls.count, 2)
        let value8 = try await metadata()?.lastError
        XCTAssertNil(value8)
    }

    func testAnAccountDeletedMeanwhileGetsNothingWritten() async throws {
        let hello = repo("hello", hoursAgo: 1)
        try await storage.save(CodeRepositoryListCache(accountId: account.id, repositories: [hello], fetchedAt: now),
                               id: CodeRepositoryListCache.storageId(accountId: account.id))

        _ = await makeSUT().run()

        let value9 = try await snapshot(hello)
        XCTAssertNil(value9)
        let value10 = try await metadata()
        XCTAssertNil(value10)
    }

    // MARK: - Cascade

    func testDeletingTheAccountRemovesItsSnapshots() async throws {
        let hello = repo("hello", hoursAgo: 1)
        try await seed(repositories: [hello])
        _ = await makeSUT().run()
        let other = CodeHostRepositorySnapshot(accountId: "other", repository: hello, runs: [], pullRequests: [], tags: [],
                                               tagsFirstSeenAt: [:], fetchedAt: now)
        try await storage.save(other, id: other.storageId)
        let value11 = try await snapshot(hello)
        XCTAssertNotNil(value11)

        try await AccountCascadeDeleter.delete(account, storage: storage, keychain: MockKeyStorable())

        let value12 = try await snapshot(hello)
        XCTAssertNil(value12)
        let value13 = try await storage.fetch(CodeHostAccountSnapshot.self, id: CodeHostAccountSnapshot.storageId(accountId: account.id))
        XCTAssertNil(value13)
        let value14 = try await storage.fetch(CodeHostRepositorySnapshot.self, id: other.storageId)
        XCTAssertNotNil(value14, "another account's stay")
    }

    // MARK: - SyncService

    private func syncService(_ flags: [FeatureFlag: Bool]) -> SyncService {
        let keychain = MockKeyStorable()
        CodeHostCredentials(host: .github, token: "ghp_test").save(accountId: account.id, keychain: keychain)
        return SyncService(
            storage: storage,
            keychain: keychain,
            codeHostProviders: MockCodeHostProviderFactory(provider: provider),
            widgetSnapshotWriter: { _ in },
            analytics: MockAnalyticsTracker(),
            featureFlags: .testing(flags)
        )
    }

    func testSyncServiceRunsTheCodeHostLegWithTodayAndTheHostFlagOn() async throws {
        let hello = repo("hello", hoursAgo: 1)
        try await seed(repositories: [hello])
        provider.recentRuns[hello.id] = .success([run("r", .failed)])

        let sut = syncService([.today: true, .githubAccounts: true])
        await sut.syncAll().value

        let value15 = try await snapshot(hello)?.runs.map(\.id)
        XCTAssertEqual(value15, ["r"])
        let value16 = try await metadata()
        XCTAssertNotNil(value16)
    }

    func testSyncServiceSkipsCodeHostsWhileTheHostFlagIsOff() async throws {
        let hello = repo("hello", hoursAgo: 1)
        try await seed(repositories: [hello])

        // Held: `syncAll` keeps the service weakly.
        let hostOff = syncService([.today: true, .githubAccounts: false])
        await hostOff.syncAll().value
        XCTAssertNotNil(hostOff.state.lastSyncedAt, "the run happened")

        XCTAssertTrue(provider.recentRunsCalls.isEmpty)
        let value17 = try await snapshot(hello)
        XCTAssertNil(value17)
        let value18 = try await metadata()
        XCTAssertNil(value18)
        XCTAssertFalse(SyncService.isSynced(account, featureFlags: .testing([.today: true])))
        XCTAssertFalse(SyncService.isSynced(account, featureFlags: .testing([:])))
        XCTAssertTrue(SyncService.isSynced(account, featureFlags: .testing([.today: true, .githubAccounts: true])))
    }

    /// Regression: the Running Pipelines widget reads what this leg stores,
    /// so a code host account syncs with its host's flag ON even while
    /// Today is OFF.
    func testCodeHostsAreSyncedWithTheirHostFlagWhateverToday() {
        XCTAssertTrue(SyncService.isSynced(account, featureFlags: .testing([.githubAccounts: true])))
        XCTAssertTrue(SyncService.isSynced(account, featureFlags: .testing([.today: false, .githubAccounts: true])))
        let azure = CodeHostFixtures.account(.azureDevOps, id: "az")
        XCTAssertTrue(SyncService.isSynced(azure, featureFlags: .testing([.azureDevOpsAccounts: true])))
        XCTAssertFalse(SyncService.isSynced(azure, featureFlags: .testing([.githubAccounts: true])), "another host's flag")
        let gitlab = CodeHostFixtures.account(.gitlab, id: "gl")
        XCTAssertTrue(SyncService.isSynced(gitlab, featureFlags: .testing([.gitlabAccounts: true])))
    }

    func testSyncServiceRunsTheCodeHostLegWithTodayOff() async throws {
        let hello = repo("hello", hoursAgo: 1)
        try await seed(repositories: [hello])
        provider.recentRuns[hello.id] = .success([run("r", nil, state: .running)])

        let sut = syncService([.today: false, .githubAccounts: true])
        await sut.syncAll().value

        let runs = try await snapshot(hello)?.runs.map(\.id)
        XCTAssertEqual(runs, ["r"])
        let stored = try await metadata()
        XCTAssertNil(stored?.lastError)
        // Today's own step stays OFF: no delivery memory written.
        let memory = try await storage.fetch(DeliveryMemory.self, id: DeliveryMemory.storageId)
        XCTAssertNil(memory)
    }

    func testSyncServiceFailsACodeHostAccountWithoutCredentials() async throws {
        try await seed(repositories: [repo("hello", hoursAgo: 1)])
        let sut = SyncService(
            storage: storage,
            keychain: MockKeyStorable(),
            codeHostProviders: MockCodeHostProviderFactory(provider: provider),
            widgetSnapshotWriter: { _ in },
            analytics: MockAnalyticsTracker(),
            featureFlags: .testing([.today: true, .githubAccounts: true])
        )

        await sut.syncAll().value

        let value19 = try await metadata()?.lastError
        XCTAssertNotNil(value19)
        XCTAssertTrue(provider.recentRunsCalls.isEmpty)
    }
}
