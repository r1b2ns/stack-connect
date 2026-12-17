import XCTest
@testable import StackConnect

/// Code review fixes, group 3: Now reads only its layout's kinds (every
/// kind while the gallery is open, one kind for a full list), stored
/// versions and tester counts are read concurrently, and live polling
/// stops once every live card is dismissed.
@MainActor
final class NowReaderPerformanceTests: XCTestCase {

    private typealias F = TodayFixtures

    // MARK: Kinds read

    func testOnlyTheSourcesOfTheKindsAskedAreRead() {
        let essentials = NowWidgetDataNeeds(kinds: Set(NowWidgetLayout.defaultKinds), projectsEnabled: true)
        XCTAssertFalse(essentials.apps)
        XCTAssertFalse(essentials.releaseRadar || essentials.betaFeedback || essentials.expirations
                       || essentials.firebaseProjects || essentials.codeHost || essentials.reviews || essentials.projects,
                       "The default layout reads no Phase D source")

        let radar = NowWidgetDataNeeds(kinds: [.releaseRadar], projectsEnabled: true)
        XCTAssertTrue(radar.releaseRadar)
        XCTAssertTrue(radar.apps)
        XCTAssertFalse(radar.codeHost)

        let spotlightOff = NowWidgetDataNeeds(kinds: [.projectSpotlight], projectsEnabled: false)
        XCTAssertFalse(spotlightOff.projects)
        XCTAssertFalse(spotlightOff.apps)

        let spotlight = NowWidgetDataNeeds(kinds: [.projectSpotlight], projectsEnabled: true)
        XCTAssertTrue(spotlight.projects && spotlight.releaseRadar && spotlight.codeHost && spotlight.reviews)

        XCTAssertTrue(NowWidgetDataNeeds(kinds: [.stability], projectsEnabled: false).firebaseProjects)
        XCTAssertTrue(NowWidgetDataNeeds(kinds: [.pullRequests], projectsEnabled: false).codeHost)
    }

    private func makeNow(reader: StubNowWidgetDataReader, provider: StubTodayProvider = StubTodayProvider(),
                         refresher: TodayLiveRefreshing? = nil) async throws -> TodayViewModel {
        let storage = MockPersistentStorable()
        try await storage.save(F.account(), id: "acc")
        return TodayViewModel(storage: storage, providers: [provider], sync: MockTodaySync(),
                              connectivity: MockConnectivityProviding(online: true), analytics: MockAnalyticsTracker(),
                              liveRefresher: refresher, widgetDataReader: reader, now: { F.now },
                              syncChangeDebounce: .milliseconds(1))
    }

    func testNowReadsItsLayoutsKindsAndEveryKindOnlyWhileTheGalleryIsOpen() async throws {
        let reader = StubNowWidgetDataReader()
        let sut = try await makeNow(reader: reader)
        await sut.appeared()
        XCTAssertEqual(reader.requestedKinds.last, Set(NowWidgetLayout.defaultKinds))

        await sut.galleryOpened()
        XCTAssertEqual(reader.requestedKinds.last, Set(NowWidgetKind.allCases))

        sut.galleryClosed()
        await sut.load()
        XCTAssertEqual(reader.requestedKinds.last, Set(NowWidgetLayout.defaultKinds))
    }

    func testAFullListReadsOnlyItsKind() async throws {
        let reader = StubNowWidgetDataReader()
        let storage = MockPersistentStorable()
        try await storage.save(F.account(), id: "acc")
        let list = NowWidgetListViewModel(kind: .releaseRadar, newSince: nil, storage: storage, providers: [],
                                          widgetDataReader: reader, analytics: MockAnalyticsTracker(), now: { F.now })

        await list.load()

        XCTAssertEqual(reader.requestedKinds, [[.releaseRadar]])
    }

    // MARK: Concurrent reads

    func testStoredVersionsAreAllRead() async throws {
        let storage = MockPersistentStorable()
        for index in 0..<10 {
            try await storage.save(AppStoreVersionModel(id: "v\(index)", appId: "a"), id: "version.v\(index)")
        }
        let ids = Set((0..<20).map { "v\($0)" })

        let versions = await NowReleaseRadarReader.versions(ids: ids, storage: storage)

        XCTAssertEqual(Set(versions.keys), Set((0..<10).map { "v\($0)" }), "Every stored one, none of the missing")
    }

    func testTesterCountsAreFetchedConcurrentlyWithABound() async {
        let groups = (0..<10).map { index in
            BetaGroupModel(id: "g\(index)", name: "G", isInternalGroup: false, hasAccessToAllBuilds: false,
                           isPublicLinkEnabled: false, isPublicLinkLimitEnabled: false, isFeedbackEnabled: false,
                           testerCount: index == 0 ? 5 : nil)
        }
        let probe = ConcurrencyProbe()

        let total = await TestFlightSummaryService.testerCount(groups: groups) { _ in
            await probe.enter()
            try? await Task.sleep(for: .milliseconds(20))
            await probe.leave()
            return 2
        }

        XCTAssertEqual(total, 5 + 9 * 2)
        let peak = await probe.peak
        XCTAssertGreaterThan(peak, 1, "Fetched concurrently")
        XCTAssertLessThanOrEqual(peak, TestFlightSummaryService.testerCountConcurrency)
    }

    func testFeedbackIsNilOnlyWhenBothRequestsFailed() {
        XCTAssertNil(TestFlightSummaryService.mergedFeedback(crashes: nil, screenshots: nil))
        XCTAssertEqual(TestFlightSummaryService.mergedFeedback(crashes: [], screenshots: nil), [])
    }

    // MARK: Live polling

    func testPollingStopsOnceEveryLiveCardIsDismissed() async throws {
        let refresher = SpyNowLiveRefresher()
        let provider = StubTodayProvider()
        let run = CodeHostFixtures.run(nil, state: .running).with(id: "live")
        let repository = CodeHostFixtures.repository(.github, path: "octo/hello")
        provider.cards = [TodayCard(
            id: "run", section: .live, priority: 1, date: F.now, source: TodaySource(provider: .github, accountId: "acc"),
            dedupeKey: nil, content: .pipelineRun(TodayPipelineRun(run: run, repository: repository, accountId: "acc")),
            destination: .none
        )]
        let sut = try await makeNow(reader: StubNowWidgetDataReader(), provider: provider, refresher: refresher)
        await sut.appeared()
        XCTAssertEqual(refresher.starts, 1)

        let card = try XCTUnwrap(sut.uiState.feed.section(.live)?.cards.first)
        sut.dismiss(card, method: .contextMenu)
        XCTAssertEqual(refresher.stops, 1, "Nothing live left on Now")

        await sut.load()
        XCTAssertEqual(refresher.starts, 1, "Not restarted for a dismissed run")

        sut.undoDismiss()
        XCTAssertEqual(refresher.starts, 2, "Undo brings the run and its polling back")
    }
}

private actor ConcurrencyProbe {
    private var current = 0
    private(set) var peak = 0

    func enter() {
        current += 1
        peak = max(peak, current)
    }

    func leave() {
        current -= 1
    }
}

@MainActor
private final class SpyNowLiveRefresher: TodayLiveRefreshing {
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
