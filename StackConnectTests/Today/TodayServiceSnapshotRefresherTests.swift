import XCTest
import APIProviderFirebase
import StackCore
@testable import StackConnect

/// `TodayServiceSnapshotRefresher`: Today's TestFlight, downloads and Remote
/// Config snapshots are fetched when missing or stale, with bounded cost.
@MainActor
final class TodayServiceSnapshotRefresherTests: XCTestCase {

    private typealias Sut = TodayServiceSnapshotRefresher

    private let apple = AccountModel(id: "asc", name: "Northwind", providerType: .apple)
    private let firebase = AccountModel(id: "fb", name: "Northwind Firebase", providerType: .firebase)
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private var storage: MockPersistentStorable!
    private var testFlight: SpyTestFlightFetcher!
    private var downloads: SpyDownloadsFetcher!
    private var remoteConfig: SpyRemoteConfigFetcher!
    private var firebaseSnapshot: FirebaseAnalyticsWidgetSnapshot?
    private var clock: Date!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        testFlight = SpyTestFlightFetcher()
        downloads = SpyDownloadsFetcher()
        remoteConfig = SpyRemoteConfigFetcher()
        firebaseSnapshot = nil
        clock = start
    }

    private func makeSUT() -> Sut {
        let snapshot = firebaseSnapshot
        return Sut(
            storage: storage,
            keychain: MockKeyStorable(),
            testFlight: testFlight,
            downloads: downloads,
            remoteConfig: remoteConfig,
            snapshot: { snapshot },
            now: { [unowned self] in self.clock }
        )
    }

    private func save(_ account: AccountModel) async throws {
        try await storage.save(account, id: account.id)
    }

    private func saveApp(_ id: String, _ name: String, accountId: String = "asc", archived: Bool = false) async throws {
        let app = AppModel(id: id, name: name, bundleId: "com.northwind.\(id)", platform: "IOS", accountId: accountId, isArchived: archived)
        try await storage.save(app, id: app.id)
    }

    private func project(_ id: String, dau: Int?) -> FirebaseAnalyticsWidgetProject {
        let metrics = dau.map {
            FirebaseAnalyticsWidgetMetrics(updatedAt: start, realtimeTotal: nil, realtimePerMinute: [], dau: $0,
                                           wau: nil, mau: nil, dauSeries: [], crashFreeRate: nil)
        }
        return FirebaseAnalyticsWidgetProject(accountId: firebase.id, projectId: id, displayName: id, metrics: metrics)
    }

    // MARK: - What is fetched

    func testMissingSnapshotsAreFetchedAndStoredUnderTheirKeys() async throws {
        try await save(apple)
        try await save(firebase)
        try await saveApp("a1", "Trailhead")
        firebaseSnapshot = FirebaseAnalyticsWidgetSnapshot(generatedAt: start, firebaseAccountCount: 1, projects: [project("trailhead", dau: 10)])

        let wrote = await makeSUT().refreshStale()

        XCTAssertTrue(wrote)
        XCTAssertEqual(testFlight.appIds, ["a1"])
        XCTAssertEqual(downloads.calls.map(\.appId), ["a1"])
        XCTAssertEqual(downloads.calls.map(\.period), [.week])
        XCTAssertEqual(remoteConfig.projectIds, ["trailhead"])
        let keys = Set(try await storage.fetchAll(ServiceSnapshotEntry.self).map(\.key))
        XCTAssertEqual(keys, [
            ServiceSnapshotKey.testFlight(accountId: "asc", appId: "a1"),
            ServiceSnapshotKey.downloads(accountId: "asc", appId: "a1", period: .week),
            ServiceSnapshotKey.remoteConfig(accountId: "fb", projectId: "trailhead")
        ])
        let stored = await ServiceSnapshotCache<TestFlightSummary>(storage: storage)
            .load(key: ServiceSnapshotKey.testFlight(accountId: "asc", appId: "a1"))
        XCTAssertEqual(stored?.value, SpyTestFlightFetcher.summary)
        XCTAssertEqual(stored?.fetchedAt, start)
    }

    func testNothingIsFetchedWithoutAccounts() async throws {
        try await saveApp("a1", "Trailhead")
        firebaseSnapshot = FirebaseAnalyticsWidgetSnapshot(generatedAt: start, firebaseAccountCount: 1, projects: [project("trailhead", dau: 10)])

        let wrote = await makeSUT().refreshStale()

        XCTAssertFalse(wrote)
        XCTAssertTrue(testFlight.appIds.isEmpty)
        XCTAssertTrue(downloads.calls.isEmpty)
        XCTAssertTrue(remoteConfig.projectIds.isEmpty)
    }

    func testArchivedAppsAndOtherProvidersAppsAreSkipped() async throws {
        try await save(apple)
        let play = AccountModel(id: "play", name: "Play", providerType: .googlePlay)
        try await save(play)
        try await saveApp("a1", "Trailhead")
        try await saveApp("a2", "Old", archived: true)
        try await saveApp("p1", "Trailhead Android", accountId: "play")

        await makeSUT().refreshStale()

        XCTAssertEqual(testFlight.appIds, ["a1"])
        XCTAssertEqual(downloads.calls.map(\.appId), ["a1"])
    }

    func testTestFlightIsSkippedWhenTheAccountCannotViewIt() async throws {
        var limited = apple
        limited.origin = .imported
        limited.rules = AccountRules(apps: [.view], analytics: [.view])
        try await save(limited)
        try await saveApp("a1", "Trailhead")

        await makeSUT().refreshStale()

        XCTAssertTrue(testFlight.appIds.isEmpty)
        XCTAssertEqual(downloads.calls.map(\.appId), ["a1"], "Downloads don't need TestFlight access")
    }

    func testRemoteConfigTargetsOnlyStoredFirebaseAccountsBusiestFirst() async throws {
        try await save(firebase)
        let stranger = FirebaseAnalyticsWidgetProject(accountId: "gone", projectId: "orphan", displayName: "orphan")
        firebaseSnapshot = FirebaseAnalyticsWidgetSnapshot(generatedAt: start, firebaseAccountCount: 1, projects: [
            project("quiet", dau: 5), project("busy", dau: 500), project("unknown", dau: nil), stranger
        ])

        let jobs = await makeSUT().staleJobs()

        XCTAssertEqual(jobs.map(\.key), [
            ServiceSnapshotKey.remoteConfig(accountId: "fb", projectId: "busy"),
            ServiceSnapshotKey.remoteConfig(accountId: "fb", projectId: "quiet"),
            ServiceSnapshotKey.remoteConfig(accountId: "fb", projectId: "unknown")
        ])
    }

    func testTheProjectsNowPinsComeFirstAndAreNeverCutByTheCap() async throws {
        try await save(firebase)
        firebaseSnapshot = FirebaseAnalyticsWidgetSnapshot(generatedAt: start, firebaseAccountCount: 1,
                                                           projects: (0..<(Sut.maxItemsPerKind + 2)).map { project("p\($0)", dau: 1_000 - $0) }
                                                               + [project("pinned", dau: nil)])
        let sut = makeSUT()

        _ = await sut.refreshStale(prioritizing: [FirebaseAnalyticsWidgetProject.id(accountId: "fb", projectId: "pinned")])

        XCTAssertTrue(remoteConfig.projectIds.contains("pinned"), "The quietest project, but pinned")
        XCTAssertEqual(remoteConfig.projectIds.count, Sut.maxItemsPerKind)
    }

    func testJobsAreOrderedTestFlightThenDownloadsThenRemoteConfigAndAppsByName() async throws {
        try await save(apple)
        try await save(firebase)
        try await saveApp("z", "Zephyr")
        try await saveApp("a", "amperia")
        firebaseSnapshot = FirebaseAnalyticsWidgetSnapshot(generatedAt: start, firebaseAccountCount: 1, projects: [project("p", dau: 1)])

        let jobs = await makeSUT().staleJobs()

        XCTAssertEqual(jobs.map(\.key), [
            ServiceSnapshotKey.testFlight(accountId: "asc", appId: "a"),
            ServiceSnapshotKey.testFlight(accountId: "asc", appId: "z"),
            ServiceSnapshotKey.downloads(accountId: "asc", appId: "a", period: .week),
            ServiceSnapshotKey.downloads(accountId: "asc", appId: "z", period: .week),
            ServiceSnapshotKey.remoteConfig(accountId: "fb", projectId: "p")
        ])
    }

    func testAtMostMaxItemsPerKind() async throws {
        try await save(apple)
        for index in 0..<(Sut.maxItemsPerKind + 5) {
            try await saveApp(String(format: "app%02d", index), String(format: "App %02d", index))
        }

        await makeSUT().refreshStale()

        XCTAssertEqual(testFlight.appIds.count, Sut.maxItemsPerKind)
        XCTAssertEqual(downloads.calls.count, Sut.maxItemsPerKind)
        XCTAssertEqual(Set(testFlight.appIds), Set((0..<Sut.maxItemsPerKind).map { String(format: "app%02d", $0) }))
    }

    // MARK: - Freshness

    func testFreshSnapshotsAreNotFetchedAgainAndStaleOnesAre() async throws {
        try await save(apple)
        try await saveApp("a1", "Trailhead")
        let sut = makeSUT()
        await sut.refreshStale()

        // 10 minutes later: everything is still fresh.
        clock = start.addingTimeInterval(10 * 60)
        let wroteFresh = await sut.refreshStale()
        XCTAssertFalse(wroteFresh)
        XCTAssertEqual(testFlight.appIds.count, 1)
        XCTAssertEqual(downloads.calls.count, 1)

        // 16 minutes later: TestFlight is stale, the downloads (6 h) are not.
        clock = start.addingTimeInterval(Sut.testFlightMaxAge + 60)
        let wroteStale = await sut.refreshStale()
        XCTAssertTrue(wroteStale)
        XCTAssertEqual(testFlight.appIds.count, 2)
        XCTAssertEqual(downloads.calls.count, 1)

        // After 6 hours the downloads are asked again.
        clock = start.addingTimeInterval(Sut.downloadsMaxAge + 60)
        await sut.refreshStale()
        XCTAssertEqual(downloads.calls.count, 2)
    }

    func testAFreshEntryWrittenByAnotherScreenIsReused() async throws {
        try await save(apple)
        try await saveApp("a1", "Trailhead")
        await ServiceSnapshotCache<TestFlightSummary>(storage: storage).save(
            SpyTestFlightFetcher.summary, key: ServiceSnapshotKey.testFlight(accountId: "asc", appId: "a1"),
            accountId: "asc", at: start.addingTimeInterval(-60)
        )

        await makeSUT().refreshStale()

        XCTAssertTrue(testFlight.appIds.isEmpty)
    }

    // MARK: - Failures

    func testAFailureIsNotRetriedWithinTheRetryIntervalAndKeepsTheCachedValue() async throws {
        try await save(apple)
        try await saveApp("a1", "Trailhead")
        let key = ServiceSnapshotKey.testFlight(accountId: "asc", appId: "a1")
        let old = TestFlightSummary(latestBuild: nil, groupCount: 9, externalGroupCount: 0, testerCount: nil)
        await ServiceSnapshotCache<TestFlightSummary>(storage: storage).save(old, key: key, accountId: "asc",
                                                                             at: start.addingTimeInterval(-3600))
        testFlight.error = ServiceSnapshotError.noCredentials
        let sut = makeSUT()

        await sut.refreshStale()
        clock = start.addingTimeInterval(Sut.retryInterval - 60)
        await sut.refreshStale()

        XCTAssertEqual(testFlight.appIds.count, 1, "Not retried within the retry interval")
        let cached = await ServiceSnapshotCache<TestFlightSummary>(storage: storage).load(key: key)
        XCTAssertEqual(cached?.value, old)

        clock = start.addingTimeInterval(Sut.retryInterval + 60)
        await sut.refreshStale()
        XCTAssertEqual(testFlight.appIds.count, 2, "Retried after it")
    }

    func testOnlyFailuresMeanNothingWasWritten() async throws {
        try await save(apple)
        try await saveApp("a1", "Trailhead")
        testFlight.error = ServiceSnapshotError.noCredentials
        downloads.error = ServiceSnapshotError.noCredentials

        let wrote = await makeSUT().refreshStale()

        XCTAssertFalse(wrote)
        let entries = try await storage.fetchAll(ServiceSnapshotEntry.self)
        XCTAssertTrue(entries.isEmpty)
    }

    // MARK: - Concurrency

    func testRunKeepsAtMostLimitJobsInFlight() async {
        let tracker = InFlightTracker()
        let jobs = (0..<10).map { index in
            Sut.Job(key: "k\(index)") {
                tracker.begin()
                try? await Task.sleep(for: .milliseconds(5))
                tracker.end()
                return index == 3
            }
        }

        let wrote = await Sut.run(jobs, limit: 3)

        XCTAssertTrue(wrote)
        XCTAssertEqual(tracker.finished, 10)
        XCTAssertLessThanOrEqual(tracker.peak, 3)
        XCTAssertGreaterThan(tracker.peak, 1, "Jobs run concurrently")
    }

    func testAPassWhileOneRunsReturnsAtOnce() async throws {
        try await save(apple)
        try await saveApp("a1", "Trailhead")
        testFlight.delay = .milliseconds(50)
        let sut = makeSUT()

        async let first = sut.refreshStale()
        try await Task.sleep(for: .milliseconds(10))
        let second = await sut.refreshStale()
        let firstResult = await first

        XCTAssertFalse(second)
        XCTAssertTrue(firstResult)
        XCTAssertEqual(testFlight.appIds.count, 1)
    }

    // MARK: - Parsing helpers

    func testFirstTimeDownloadsSumsOnlyFirstTimeRows() {
        let content = AnalyticsReportContent(
            headers: ["Date", "App Name", "Download Type", "Territory", "Counts"],
            rows: [
                ["2026-12-01", "Trailhead", "First-time download", "US", "1,200"],
                ["2026-12-01", "Trailhead", "Redownload", "US", "300"],
                ["2026-12-01", "Trailhead", "First-time download", "BR", "45"],
                ["2026-12-01", "Trailhead", "Auto-update", "US", "999"]
            ],
            rowCount: 4
        )

        XCTAssertEqual(AnalyticsReportsDownloadsService.firstTimeDownloads(in: content), 1_245)
    }

    func testFirstTimeDownloadsWithoutATypeColumnSumsEveryRow() {
        let content = AnalyticsReportContent(headers: ["Date", "Counts"], rows: [["d", "3"], ["d", "4"]], rowCount: 2)

        XCTAssertEqual(AnalyticsReportsDownloadsService.firstTimeDownloads(in: content), 7)
    }

    func testRemoteConfigSummaryCountsGroupedParameters() {
        let parameter = RemoteConfigParameter(defaultValue: RemoteConfigParameterValue(value: "1"), valueType: .number)
        let template = RemoteConfigTemplate(
            conditions: [RemoteConfigCondition(name: "ios")],
            parameters: ["top": parameter],
            parameterGroups: ["G": RemoteConfigParameterGroup(description: nil, parameters: ["a": parameter, "b": parameter])]
        )

        let summary = RemoteConfigSummary(template: template)

        XCTAssertEqual(summary.parameterCount, 3)
        XCTAssertEqual(summary.conditionCount, 1)
    }
}

// MARK: - Today reloads after a refresh

@MainActor
final class TodayServiceSnapshotReloadTests: XCTestCase {

    func testTodayRebuildsTheFeedWhenASnapshotWasWritten() async throws {
        let provider = StubTodayProvider()
        let refresher = SpySnapshotRefresher(result: true)
        let sut = try await makeSUT(provider: provider, refresher: refresher)

        await sut.appeared()

        XCTAssertEqual(refresher.calls, 1)
        XCTAssertEqual(provider.callCount, 2, "Loaded, then rebuilt with the new snapshots")
    }

    func testTodayDoesNotRebuildWhenNothingWasWritten() async throws {
        let provider = StubTodayProvider()
        let refresher = SpySnapshotRefresher(result: false)
        let sut = try await makeSUT(provider: provider, refresher: refresher)

        await sut.appeared()

        XCTAssertEqual(refresher.calls, 1)
        XCTAssertEqual(provider.callCount, 1)
    }

    func testPullToRefreshAlsoRefreshesTheSnapshots() async throws {
        let refresher = SpySnapshotRefresher(result: false)
        let sut = try await makeSUT(provider: StubTodayProvider(), refresher: refresher)

        await sut.refresh()

        XCTAssertEqual(refresher.calls, 1)
    }

    private func makeSUT(provider: StubTodayProvider, refresher: SpySnapshotRefresher) async throws -> TodayViewModel {
        let storage = MockPersistentStorable()
        let account = TodayFixtures.account()
        try await storage.save(account, id: account.id)
        return TodayViewModel(
            storage: storage,
            providers: [provider],
            sync: MockTodaySync(),
            connectivity: MockConnectivityProviding(online: true),
            analytics: MockAnalyticsTracker(),
            serviceSnapshots: refresher,
            now: { TodayFixtures.now },
            syncChangeDebounce: .milliseconds(1)
        )
    }
}

// MARK: - Test doubles

@MainActor
private final class SpySnapshotRefresher: TodayServiceSnapshotRefreshing {
    let result: Bool
    private(set) var calls = 0

    init(result: Bool) { self.result = result }

    func refreshStale() async -> Bool {
        calls += 1
        return result
    }
}

@MainActor
private final class SpyTestFlightFetcher: TestFlightSummaryFetching {
    static let summary = TestFlightSummary(latestBuild: nil, groupCount: 2, externalGroupCount: 1, testerCount: 24)
    var error: Error?
    var delay: Duration?
    private(set) var appIds: [String] = []

    func summary(appId: String, account: AccountModel) async throws -> TestFlightSummary {
        appIds.append(appId)
        if let delay { try? await Task.sleep(for: delay) }
        if let error { throw error }
        return Self.summary
    }
}

@MainActor
private final class SpyDownloadsFetcher: AppStoreDownloadsFetching {
    var error: Error?
    private(set) var calls: [(appId: String, period: DownloadsPeriod)] = []

    func downloads(appId: String, account: AccountModel, period: DownloadsPeriod) async throws -> AppStoreDownloadsResult {
        calls.append((appId, period))
        if let error { throw error }
        return .units(42, processingDate: "2026-12-01")
    }
}

@MainActor
private final class SpyRemoteConfigFetcher: RemoteConfigSummaryFetching {
    private(set) var projectIds: [String] = []

    func summary(projectId: String, account: AccountModel) async throws -> RemoteConfigSummary {
        projectIds.append(projectId)
        return RemoteConfigSummary(versionNumber: "7", updateTime: nil, updatedBy: nil, parameterCount: 3, conditionCount: 1)
    }
}

@MainActor
private final class InFlightTracker {
    private(set) var current = 0
    private(set) var peak = 0
    private(set) var finished = 0

    func begin() {
        current += 1
        peak = max(peak, current)
    }

    func end() {
        current -= 1
        finished += 1
    }
}
