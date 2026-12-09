import XCTest
@testable import StackConnect

/// `TodayLiveRefresher` (plan `today.md` §6.4): polls only the live runs, by
/// id, writes them back, stops when nothing is live, when stopped or when
/// rate limited; and `TodayViewModel` runs it only while Today is visible
/// with a pipeline running.
@MainActor
final class TodayLiveRefresherTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var provider: MockCodeHostProvider!
    private var keychain: MockKeyStorable!
    private let account = CodeHostFixtures.account(.github, id: "gh")
    private let repository = CodeHostFixtures.repository(.github, path: "octo/hello")
    private let flags = FeatureFlags.testing([.today: true, .githubAccounts: true])

    override func setUp() async throws {
        storage = MockPersistentStorable()
        provider = MockCodeHostProvider(host: .github)
        keychain = MockKeyStorable()
        CodeHostCredentials(host: .github, token: "ghp_test").save(accountId: account.id, keychain: keychain)
        try await storage.save(account, id: account.id)
    }

    private func run(_ id: String, _ conclusion: CodePipelineConclusion?, state: CodePipelineState = .completed) -> CodePipelineRun {
        CodeHostFixtures.run(conclusion, state: state).with(id: id)
    }

    private func store(_ runs: [CodePipelineRun]) async throws -> CodeHostRepositorySnapshot {
        let snapshot = CodeHostRepositorySnapshot(accountId: account.id, repository: repository, runs: runs, pullRequests: [],
                                                  tags: [], tagsFirstSeenAt: [:], fetchedAt: Date())
        try await storage.save(snapshot, id: snapshot.storageId)
        return snapshot
    }

    private func makeSUT(sleep: @escaping @Sendable (Duration) async throws -> Void = { _ in await Task.yield() }) -> TodayLiveRefresher {
        TodayLiveRefresher(storage: storage, keychain: keychain, providers: MockCodeHostProviderFactory(provider: provider),
                           featureFlags: flags, sleep: sleep)
    }

    private func storedRuns(_ snapshot: CodeHostRepositorySnapshot) async throws -> [CodePipelineRun] {
        try await storage.fetch(CodeHostRepositorySnapshot.self, id: snapshot.storageId)?.runs ?? []
    }

    func testPollAsksOnlyTheLiveRunsAndStoresTheirNewState() async throws {
        let snapshot = try await store([run("live", nil, state: .running), run("queued", nil, state: .queued), run("done", .failed)])
        provider.runsById["live"] = .success(run("live", .succeeded))
        provider.runsById["queued"] = .success(run("queued", nil, state: .queued))

        let outcome = await makeSUT().poll()

        XCTAssertTrue(outcome.changed)
        XCTAssertFalse(outcome.rateLimited)
        XCTAssertEqual(Set(provider.runByIdCalls), ["live", "queued"], "never the finished one")
        let runs = try await storedRuns(snapshot)
        XCTAssertEqual(runs.map(\.status), [.succeeded, .queued, .failed])
    }

    func testAnUnchangedRunChangesNothing() async throws {
        _ = try await store([run("live", nil, state: .running)])
        provider.runsById["live"] = .success(run("live", nil, state: .running))

        let outcome = await makeSUT().poll()

        XCTAssertFalse(outcome.changed)
    }

    /// Regression: the Running Pipelines widget polls with Today OFF.
    func testTodayOffStillListsTheLiveRunsOfAHostWhoseFlagIsOn() async throws {
        _ = try await store([run("live", nil, state: .running)])
        let sut = TodayLiveRefresher(storage: storage, keychain: keychain, providers: MockCodeHostProviderFactory(provider: provider),
                                     featureFlags: .testing([.today: false, .githubAccounts: true]), sleep: { _ in })

        let live = await sut.liveRuns()

        XCTAssertEqual(live.map(\.run.id), ["live"])
    }

    func testFlagsOffMeanNoLiveRuns() async throws {
        _ = try await store([run("live", nil, state: .running)])
        let sut = TodayLiveRefresher(storage: storage, keychain: keychain, providers: MockCodeHostProviderFactory(provider: provider),
                                     featureFlags: .testing([.today: true]), sleep: { _ in })

        let live = await sut.liveRuns()

        XCTAssertTrue(live.isEmpty)
    }

    func testTheLoopPollsUntilNothingIsLiveThenStops() async throws {
        let snapshot = try await store([run("live", nil, state: .running)])
        provider.runsById["live"] = .success(run("live", .failed))
        let sut = makeSUT()
        let changed = expectation(description: "onChange")

        sut.start { changed.fulfill() }
        await fulfillment(of: [changed], timeout: 5)

        await sut.waitUntilEnded()
        XCTAssertFalse(sut.isRunning, "nothing live any more")
        XCTAssertEqual(provider.runByIdCalls, ["live"])
        let runs = try await storedRuns(snapshot)
        XCTAssertEqual(runs.first?.status, .failed)
    }

    func testNothingLiveStartsNothing() async throws {
        _ = try await store([run("done", .succeeded)])
        let sut = makeSUT()

        sut.start {}
        await sut.waitUntilEnded()

        XCTAssertFalse(sut.isRunning)
        XCTAssertTrue(provider.runByIdCalls.isEmpty)
    }

    func testStopEndsTheWait() async throws {
        _ = try await store([run("live", nil, state: .running)])
        let sut = makeSUT(sleep: { _ in try await Task.sleep(for: .seconds(60)) })

        sut.start {}
        XCTAssertTrue(sut.isRunning)
        sut.stop()

        XCTAssertFalse(sut.isRunning)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(provider.runByIdCalls.isEmpty, "never polled")
    }

    func testARateLimitEndsTheLoop() async throws {
        _ = try await store([run("live", nil, state: .running)])
        provider.runsById["live"] = .failure(.rateLimited(retryAfter: nil))

        let outcome = await makeSUT().poll()

        XCTAssertTrue(outcome.rateLimited)
    }

    // MARK: - Today

    func testTodayStartsTheRefresherOnlyWhileVisibleWithAPipelineRunning() async throws {
        try await storage.save(TodayFixtures.account("gh", provider: .github), id: "gh")
        let refresher = SpyLiveRefresher()
        let provider = StubTodayProvider()
        let live = run("live", nil, state: .running)
        provider.cards = [TodayCard(
            id: "run", section: .live, priority: 1, date: TodayFixtures.now, source: TodaySource(provider: .github, accountId: "gh"),
            dedupeKey: nil, content: .pipelineRun(TodayPipelineRun(run: live, repository: repository, accountId: "gh")),
            destination: .none
        )]
        let sut = TodayViewModel(storage: storage, providers: [provider], sync: MockTodaySync(),
                                 connectivity: MockConnectivityProviding(online: true), analytics: MockAnalyticsTracker(),
                                 liveRefresher: refresher, now: { TodayFixtures.now })

        await sut.load()
        XCTAssertEqual(refresher.starts, 0, "not visible yet")

        await sut.appeared()
        XCTAssertEqual(refresher.starts, 1)

        sut.setVisible(false)
        XCTAssertEqual(refresher.stops, 1)

        provider.cards = []
        sut.setVisible(true)
        await sut.load()
        XCTAssertEqual(refresher.starts, 2, "the last feed still had the run when it became visible")
        refresher.isRunning = false
        await sut.load()
        XCTAssertEqual(refresher.starts, 2, "nothing live: not started")
    }
}

@MainActor
private final class SpyLiveRefresher: TodayLiveRefreshing {
    var isRunning = false
    private(set) var starts = 0
    private(set) var stops = 0

    func start(onChange: @escaping @MainActor () async -> Void) {
        starts += 1
        isRunning = true
    }

    func stop() {
        stops += 1
        isRunning = false
    }
}
