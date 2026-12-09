import XCTest
@testable import StackConnect

/// Running Pipelines: which runs it lists (live only, the accounts the sync
/// covers, the project's repositories), in which order, how many each size
/// shows, its empty states, its live refresh while visible, and how the
/// feature flags gate it in the galleries.
@MainActor
final class RunningPipelinesWidgetTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private let flagsOn = FeatureFlags.testing([.today: true, .githubAccounts: true, .gitlabAccounts: true])
    private let github = CodeHostFixtures.account(.github, id: "gh")
    private let gitlab = CodeHostFixtures.account(.gitlab, id: "gl")
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
    }

    override func tearDown() async throws {
        storage = nil
        try await super.tearDown()
    }

    // MARK: - Fixtures

    private func run(_ id: String, state: CodePipelineState, conclusion: CodePipelineConclusion? = nil,
                     startedMinutesAgo: Double? = nil, name: String = "CI") -> CodePipelineRun {
        CodePipelineRun(id: id, name: name, branch: "main", commitSHA: "abc", state: state, conclusion: conclusion,
                        rawStatus: state.rawValue,
                        startedAt: startedMinutesAgo.map { now.addingTimeInterval(-$0 * 60) }, finishedAt: nil,
                        webURL: nil)
    }

    private func snapshot(_ accountId: String, _ repository: CodeRepository, runs: [CodePipelineRun],
                          fetchedMinutesAgo: Double = 5) -> CodeHostRepositorySnapshot {
        CodeHostRepositorySnapshot(accountId: accountId, repository: repository, runs: runs, pullRequests: [], tags: [],
                                   tagsFirstSeenAt: [:], fetchedAt: now.addingTimeInterval(-fetchedMinutesAgo * 60))
    }

    private let app = CodeHostFixtures.repository(.github, path: "octo/app", id: "1")
    private let api = CodeHostFixtures.repository(.github, path: "octo/api", id: "2")
    private let web = CodeHostFixtures.repository(.gitlab, path: "group/web", id: "3")

    private func projectScope(_ items: Set<LinkedItemRef>) -> WidgetScope {
        .project(ProjectScope(projectId: UUID(), items: items))
    }

    // MARK: - Content: what it lists

    func testNoSyncedAccountReadsNoAccounts() {
        let content = RunningPipelinesContent.build(snapshots: [snapshot("gh", app, runs: [run("1", state: .running)])],
                                                    syncedAccountIds: [], scope: .everything)
        XCTAssertEqual(content, .noAccounts)
        XCTAssertTrue(content.runs.isEmpty)
    }

    func testListsOnlyRunningAndQueuedRuns() {
        let snapshots = [snapshot("gh", app, runs: [
            run("live", state: .running, startedMinutesAgo: 3),
            run("waiting", state: .queued),
            run("passed", state: .completed, conclusion: .succeeded, startedMinutesAgo: 30),
            run("broken", state: .completed, conclusion: .failed, startedMinutesAgo: 60)
        ])]

        let content = RunningPipelinesContent.build(snapshots: snapshots, syncedAccountIds: ["gh"], scope: .everything)

        XCTAssertEqual(content.runs.map(\.run.id), ["live", "waiting"])
        XCTAssertEqual(content.runs.first?.accountId, "gh")
        XCTAssertEqual(content.runs.first?.repository, app)
    }

    func testOnlyFinishedRunsReadIdleWithTheNewestCheck() {
        let snapshots = [
            snapshot("gh", app, runs: [run("done", state: .completed, conclusion: .succeeded)], fetchedMinutesAgo: 20),
            snapshot("gh", api, runs: [], fetchedMinutesAgo: 2)
        ]

        let content = RunningPipelinesContent.build(snapshots: snapshots, syncedAccountIds: ["gh"], scope: .everything)

        XCTAssertEqual(content, .idle(lastCheckedAt: now.addingTimeInterval(-2 * 60)))
    }

    func testNoSnapshotYetReadsIdleWithoutACheckTime() {
        let content = RunningPipelinesContent.build(snapshots: [], syncedAccountIds: ["gh"], scope: .everything)
        XCTAssertEqual(content, .idle(lastCheckedAt: nil))
    }

    func testLeavesOutAccountsTheSyncDoesNotCover() {
        let snapshots = [
            snapshot("gh", app, runs: [run("mine", state: .running)]),
            snapshot("gl", web, runs: [run("theirs", state: .running)])
        ]

        let content = RunningPipelinesContent.build(snapshots: snapshots, syncedAccountIds: ["gh"], scope: .everything)

        XCTAssertEqual(content.runs.map(\.run.id), ["mine"])
    }

    func testAProjectListsOnlyItsLinkedRepositories() {
        let snapshots = [
            snapshot("gh", app, runs: [run("app-run", state: .running)]),
            snapshot("gh", api, runs: [run("api-run", state: .running)]),
            snapshot("gl", web, runs: [run("web-run", state: .running)])
        ]
        let scope = projectScope([
            .repository(accountId: "gh", host: .github, path: "octo/app"),
            .repository(accountId: "gl", host: .gitlab, path: "group/web"),
            .appStoreApp(accountId: "asc", appId: "1")
        ])

        let content = RunningPipelinesContent.build(snapshots: snapshots, syncedAccountIds: ["gh", "gl"], scope: scope)

        XCTAssertEqual(Set(content.runs.map(\.run.id)), ["app-run", "web-run"])
    }

    func testAProjectWithoutRunningRepositoriesIsIdleWithItsOwnCheckTime() {
        let snapshots = [
            snapshot("gh", app, runs: [], fetchedMinutesAgo: 30),
            snapshot("gh", api, runs: [run("api-run", state: .running)], fetchedMinutesAgo: 1)
        ]
        let scope = projectScope([.repository(accountId: "gh", host: .github, path: "octo/app")])

        let content = RunningPipelinesContent.build(snapshots: snapshots, syncedAccountIds: ["gh"], scope: scope)

        XCTAssertEqual(content, .idle(lastCheckedAt: now.addingTimeInterval(-30 * 60)))
    }

    func testTheSameRepositoryThroughTwoAccountsListsItsRunsOnce() {
        let snapshots = [
            snapshot("gh", app, runs: [run("1", state: .running)]),
            snapshot("gh-work", app, runs: [run("1", state: .running)])
        ]

        let content = RunningPipelinesContent.build(snapshots: snapshots, syncedAccountIds: ["gh", "gh-work"], scope: .everything)

        XCTAssertEqual(content.runs.count, 1)
        XCTAssertEqual(content.runs.first?.accountId, "gh", "the first account in a stable order")
    }

    func testCarriesTheStoredStagesOfALiveRun() {
        let live = run("1", state: .running)
        var stored = snapshot("gh", app, runs: [live])
        let progress = CodePipelineRunProgress(runId: "1", segments: [.init(name: "Build", state: .running)],
                                               isStages: true, fetchedAt: now)
        stored.runProgress = ["1": progress]

        let content = RunningPipelinesContent.build(snapshots: [stored], syncedAccountIds: ["gh"], scope: .everything)

        XCTAssertEqual(content.runs.first?.progress, progress)
    }

    // MARK: - Content: order and sizes

    func testRunningComeBeforeQueuedThenTheMostRecentlyStarted() {
        let snapshots = [
            snapshot("gh", app, runs: [run("queued", state: .queued), run("old", state: .running, startedMinutesAgo: 40)]),
            snapshot("gh", api, runs: [run("new", state: .running, startedMinutesAgo: 2)])
        ]

        let content = RunningPipelinesContent.build(snapshots: snapshots, syncedAccountIds: ["gh"], scope: .everything)

        XCTAssertEqual(content.runs.map(\.run.id), ["new", "old", "queued"])
    }

    func testAQueuedRunWithAStageRunningCountsAsRunning() {
        let queuedButBusy = run("busy", state: .queued, startedMinutesAgo: 50)
        var stored = snapshot("gh", app, runs: [queuedButBusy, run("fresh", state: .queued, startedMinutesAgo: 1)])
        stored.runProgress = ["busy": CodePipelineRunProgress(runId: "busy", segments: [.init(name: "Test", state: .running)],
                                                              isStages: true, fetchedAt: now)]

        let content = RunningPipelinesContent.build(snapshots: [stored], syncedAccountIds: ["gh"], scope: .everything)

        XCTAssertEqual(content.runs.map(\.run.id), ["busy", "fresh"])
    }

    func testCompactShowsTheFirstRunAndCountsTheRest() {
        let runs = (1...6).map { run("r\($0)", state: .running, startedMinutesAgo: Double($0)) }
        let content = RunningPipelinesContent.build(snapshots: [snapshot("gh", app, runs: runs)],
                                                    syncedAccountIds: ["gh"], scope: .everything)

        XCTAssertEqual(content.visibleRuns(size: .compact).map(\.run.id), ["r1"])
        XCTAssertEqual(content.hiddenCount(size: .compact), 5)
    }

    func testExpandedShowsUpToFourRunsAndCountsTheRest() {
        let runs = (1...6).map { run("r\($0)", state: .running, startedMinutesAgo: Double($0)) }
        let content = RunningPipelinesContent.build(snapshots: [snapshot("gh", app, runs: runs)],
                                                    syncedAccountIds: ["gh"], scope: .everything)

        XCTAssertEqual(content.visibleRuns(size: .expanded).map(\.run.id), ["r1", "r2", "r3", "r4"])
        XCTAssertEqual(content.hiddenCount(size: .expanded), 2)
    }

    func testFewRunsHideNothing() {
        let content = RunningPipelinesContent.build(snapshots: [snapshot("gh", app, runs: [run("1", state: .running)])],
                                                    syncedAccountIds: ["gh"], scope: .everything)
        XCTAssertEqual(content.hiddenCount(size: .expanded), 0)
        XCTAssertEqual(content.hiddenCount(size: .compact), 0)
        XCTAssertEqual(RunningPipelinesContent.idle(lastCheckedAt: nil).hiddenCount(size: .compact), 0)
    }

    // MARK: - Widget

    private func makeSUT(scope: WidgetScope = .everything, flags: FeatureFlags? = nil,
                         refresher: SpyRunsRefresher) -> RunningPipelinesWidget {
        RunningPipelinesWidget(configuration: HomeWidgetConfiguration(kind: .runningPipelines), storage: storage,
                               scope: scope, featureFlags: flags ?? flagsOn, liveRefresher: refresher)
    }

    private func save(_ snapshot: CodeHostRepositorySnapshot) async throws {
        try await storage.save(snapshot, id: snapshot.storageId)
    }

    func testLoadReadsTheStoredRunsOfTheSyncedAccounts() async throws {
        try await storage.save(github, id: github.id)
        try await save(snapshot("gh", app, runs: [run("live", state: .running), run("done", state: .completed, conclusion: .failed)]))
        let sut = makeSUT(refresher: SpyRunsRefresher())

        await sut.load()

        XCTAssertEqual(sut.content.runs.map(\.run.id), ["live"])
        XCTAssertTrue(sut.hasLoaded)
        XCTAssertFalse(sut.isLoading)
    }

    func testWithoutACodeHostAccountTheWidgetAsksToConnectOne() async throws {
        try await storage.save(AccountModel(id: "asc", name: "ASC", providerType: .apple), id: "asc")
        let sut = makeSUT(refresher: SpyRunsRefresher())

        await sut.load()

        XCTAssertEqual(sut.content, .noAccounts)
    }

    func testWithTheCodeHostFlagsOffTheAccountsDoNotCount() async throws {
        try await storage.save(github, id: github.id)
        try await save(snapshot("gh", app, runs: [run("live", state: .running)]))
        let sut = makeSUT(flags: .testing([.today: true]), refresher: SpyRunsRefresher())

        await sut.load()

        XCTAssertEqual(sut.content, .noAccounts)
    }

    func testPollsOnlyWhileVisibleAndSomethingRuns() async throws {
        try await storage.save(github, id: github.id)
        try await save(snapshot("gh", app, runs: [run("live", state: .running)]))
        let refresher = SpyRunsRefresher()
        let sut = makeSUT(refresher: refresher)

        await sut.load()
        XCTAssertEqual(refresher.starts, 0, "not on screen yet")

        sut.setVisible(true)
        XCTAssertEqual(refresher.starts, 1)

        sut.setVisible(false)
        XCTAssertEqual(refresher.stops, 1)
        XCTAssertFalse(refresher.isRunning)
    }

    func testAVisibleWidgetStartsPollingWhenARunShowsUp() async throws {
        try await storage.save(github, id: github.id)
        try await save(snapshot("gh", app, runs: []))
        let refresher = SpyRunsRefresher()
        let sut = makeSUT(refresher: refresher)
        sut.setVisible(true)

        await sut.load()
        XCTAssertEqual(refresher.starts, 0, "nothing live: nothing to poll")

        try await save(snapshot("gh", app, runs: [run("live", state: .running)]))
        await sut.load()
        XCTAssertEqual(refresher.starts, 1)
    }

    func testARefresherChangeReloadsTheWidget() async throws {
        try await storage.save(github, id: github.id)
        try await save(snapshot("gh", app, runs: [run("live", state: .running)]))
        let refresher = SpyRunsRefresher()
        let sut = makeSUT(refresher: refresher)
        sut.setVisible(true)
        await sut.load()

        // The poll stored the run's end.
        try await save(snapshot("gh", app, runs: [run("live", state: .completed, conclusion: .succeeded)]))
        await refresher.onChange?()

        XCTAssertTrue(sut.content.runs.isEmpty)
    }

    func testTheRegistryBuildsTheWidgetWithItsScope() {
        let scope = projectScope([.repository(accountId: "gh", host: .github, path: "octo/app")])
        let widget = HomeWidgetRegistry.make(for: HomeWidgetConfiguration(kind: .runningPipelines), storage: storage,
                                             scope: scope, featureFlags: flagsOn)
        XCTAssertEqual((widget as? RunningPipelinesWidget)?.scope, scope)
    }

    // MARK: - Kind and gating

    func testTheKindIsOfferedOnTheHomeAndOnProjectsWithRepositories() {
        let kind = HomeWidgetKind.runningPipelines
        XCTAssertFalse(kind.isProjectOnly)
        XCTAssertFalse(kind.requiresFirebaseProject)
        XCTAssertEqual(kind.supportedSizes, [.compact, .expanded])
        XCTAssertTrue(WidgetScope.everything.canFeed(kind))
        XCTAssertTrue(projectScope([.repository(accountId: "az", host: .azureDevOps, path: "o/p/r")]).canFeed(kind))
        XCTAssertFalse(projectScope([.appStoreApp(accountId: "asc", appId: "1")]).canFeed(kind))
    }

    func testTheKindNeedsTodayAndACodeHostFlag() {
        let kind = HomeWidgetKind.runningPipelines
        XCTAssertTrue(kind.isAvailable(featureFlags: flagsOn))
        XCTAssertTrue(kind.isAvailable(featureFlags: .testing([.today: true, .azureDevOpsAccounts: true])))
        XCTAssertFalse(kind.isAvailable(featureFlags: .testing([.today: true])), "no code host flag")
        XCTAssertFalse(kind.isAvailable(featureFlags: .testing([.githubAccounts: true])), "today OFF: nothing synced")
        XCTAssertTrue(HomeWidgetKind.inReview.isAvailable(featureFlags: .testing([:])), "the other kinds are always offered")
    }

    func testTheHomeGalleryFollowsTheFlags() {
        let off = HomeViewModel(storage: storage, keychain: MockKeyStorable(), preferences: MockKeyStorable(),
                                syncService: .shared, featureFlags: .testing([:]))
        XCTAssertFalse(off.availableWidgetKinds().contains(.runningPipelines))
        off.addWidget(.runningPipelines)
        XCTAssertTrue(off.uiState.widgets.isEmpty, "can't be added with the flags OFF")

        let on = HomeViewModel(storage: storage, keychain: MockKeyStorable(), preferences: MockKeyStorable(),
                               syncService: .shared, featureFlags: flagsOn)
        XCTAssertTrue(on.availableWidgetKinds().contains(.runningPipelines))
        on.addWidget(.runningPipelines)
        XCTAssertEqual(on.uiState.widgets.map(\.kind), [.runningPipelines])
        XCTAssertFalse(on.availableWidgetKinds().contains(.runningPipelines), "one per Home")
    }

    func testASavedWidgetGoesAwayWhenItsFlagsTurnOff() {
        let preferences = MockKeyStorable()
        preferences.setObject([HomeWidgetConfiguration(kind: .inReview), HomeWidgetConfiguration(kind: .runningPipelines)],
                              forKey: HomeViewModel.widgetsStorageKey)

        let on = HomeViewModel(storage: storage, keychain: MockKeyStorable(), preferences: preferences,
                               syncService: .shared, featureFlags: flagsOn)
        XCTAssertEqual(on.uiState.widgets.map(\.kind), [.inReview, .runningPipelines])

        let off = HomeViewModel(storage: storage, keychain: MockKeyStorable(), preferences: preferences,
                                syncService: .shared, featureFlags: .testing([:]))
        XCTAssertEqual(off.uiState.widgets.map(\.kind), [.inReview])
    }

    func testTheRowTapHasItsOwnAnalyticsButton() {
        XCTAssertEqual(AnalyticsButton.widgetPipelineRun.rawValue, "widget_pipeline_run")
        XCTAssertEqual(Set(AnalyticsButton.allCases.map(\.rawValue)).count, AnalyticsButton.allCases.count)
    }
}

// MARK: - Spy

@MainActor
private final class SpyRunsRefresher: TodayLiveRefreshing {
    var isRunning = false
    private(set) var starts = 0
    private(set) var stops = 0
    private(set) var onChange: (@MainActor () async -> Void)?

    func start(onChange: @escaping @MainActor () async -> Void) {
        starts += 1
        isRunning = true
        self.onChange = onChange
    }

    func stop() {
        stops += 1
        isRunning = false
    }
}
