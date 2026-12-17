import XCTest
@testable import StackConnect

/// The Release radar widget on Now, its full list and its gallery entry
/// (plan `now-tab.md` §6.2, D1): 4 rows then See all, every tap navigates and
/// is tracked, the new destinations push their routes.
@MainActor
final class NowReleaseRadarWidgetTests: XCTestCase {

    private typealias F = TodayFixtures

    private var storage: MockPersistentStorable!
    private var analytics: MockAnalyticsTracker!
    private var reader: StubNowWidgetDataReader!

    override func setUp() async throws {
        storage = MockPersistentStorable()
        analytics = MockAnalyticsTracker()
        try await storage.save(F.account(), id: "acc")
        var data = NowWidgetData(connectedProviders: [.apple])
        data.releaseRadar = (0..<6).map { F.releaseRow("r\($0)", destination: .allReviews) }
        reader = StubNowWidgetDataReader(data)
    }

    private func makeNow(layout: [NowWidgetKind] = [.releaseRadar]) async throws -> TodayViewModel {
        try await storage.save(NowWidgetLayout(widgets: layout.map { NowWidgetConfiguration(kind: $0) }), id: NowWidgetLayoutStore.storageId)
        let sut = TodayViewModel(storage: storage, providers: [StubTodayProvider()], sync: MockTodaySync(),
                                 connectivity: MockConnectivityProviding(online: true), analytics: analytics,
                                 widgetDataReader: reader, now: { F.now }, syncChangeDebounce: .milliseconds(1))
        await sut.appeared()
        return sut
    }

    // MARK: Now

    func testTheWidgetShowsItsRowsAndSeeAllCountsThemAll() async throws {
        let sut = try await makeNow()

        let widget = try XCTUnwrap(sut.uiState.widgets.first)
        XCTAssertEqual(widget.kind, .releaseRadar)
        XCTAssertEqual(widget.body.rows.count, 6, "The widget shows 4; See all counts every row")
        XCTAssertEqual(widget.body.total, 6)
        XCTAssertEqual(Array(widget.body.rows.prefix(NowWidgetLayout.listItemLimit)).count, 4)
    }

    func testWithoutRowsTheWidgetHidesBrowsingAndShowsEmptyInEditMode() async throws {
        reader.data.releaseRadar = []
        let sut = try await makeNow(layout: [.live, .releaseRadar])

        XCTAssertTrue(sut.uiState.widgets.isEmpty)
        sut.enterEditMode()
        XCTAssertEqual(sut.uiState.widgets.map(\.kind), [.live, .releaseRadar])
        XCTAssertTrue(sut.uiState.widgets.allSatisfy(\.isEmpty))
    }

    func testARowTapReturnsItsDestinationAndIsTracked() async throws {
        let sut = try await makeNow()
        let row = try XCTUnwrap(sut.uiState.widgets.first?.body.rows.first)

        XCTAssertEqual(sut.open(row, in: .releaseRadar), .allReviews)

        let event = try XCTUnwrap(analytics.actions(of: .nowWidgetTap).first)
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.widget], .string("release_radar"))
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.element], .string("row"))
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.destination], .string("all_reviews"))
    }

    func testTheHeaderAndSeeAllOpenTheFullList() async throws {
        let sut = try await makeNow()

        XCTAssertEqual(sut.openHeader(.releaseRadar), .nowWidgetList(.releaseRadar, newSince: nil))
        XCTAssertEqual(sut.seeAll(.releaseRadar), .nowWidgetList(.releaseRadar, newSince: nil))
        let seeAll = try XCTUnwrap(analytics.actions(of: .nowWidgetSeeAll).first)
        XCTAssertEqual(seeAll.parameters[AnalyticsParameterKey.kind], .string("release_radar"))
        XCTAssertEqual(seeAll.parameters[AnalyticsParameterKey.total], .string("5-20"))
    }

    func testNothingOpensInEditMode() async throws {
        let sut = try await makeNow()
        let row = try XCTUnwrap(sut.uiState.widgets.first?.body.rows.first)
        sut.enterEditMode()

        XCTAssertEqual(sut.open(row, in: .releaseRadar), .none)
        XCTAssertTrue(analytics.actions(of: .nowWidgetTap).isEmpty)
    }

    // MARK: Full list

    func testTheFullListShowsEveryRowAndTracksItsTaps() async throws {
        let list = NowWidgetListViewModel(kind: .releaseRadar, newSince: nil, storage: storage, providers: [],
                                          widgetDataReader: reader, analytics: analytics, now: { F.now })
        await list.load()

        XCTAssertEqual(list.uiState.rows.count, 6)
        XCTAssertFalse(list.uiState.isEmpty)
        XCTAssertEqual(list.open(try XCTUnwrap(list.uiState.rows.first)), .allReviews)
        let event = try XCTUnwrap(analytics.actions(of: .nowWidgetTap).first)
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.screenName], .string("now_widget_list"))
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.element], .string("row"))
    }

    func testAnEmptyFullListIsEmpty() async {
        reader.data.releaseRadar = []
        let list = NowWidgetListViewModel(kind: .releaseRadar, newSince: nil, storage: storage, providers: [],
                                          widgetDataReader: reader, analytics: analytics, now: { F.now })
        await list.load()

        XCTAssertTrue(list.uiState.isEmpty)
    }

    // MARK: Gallery

    func testTheGalleryOffersItUnderStoresWithAPreview() throws {
        let sections = NowWidgetsViewModel.sections(layout: .makeDefault(), feed: .empty, data: reader.data)

        let stores = try XCTUnwrap(sections.first { $0.group == .stores })
        let entry = try XCTUnwrap(stores.entries.first { $0.kind == .releaseRadar })
        XCTAssertFalse(entry.isOnNow)
        XCTAssertNil(entry.connect)
        XCTAssertEqual(entry.preview?.total, 6)
    }

    func testWithoutAStoreAccountTheGalleryOffersToConnectOne() throws {
        let data = NowWidgetData(connectedProviders: [.firebase])
        let sections = NowWidgetsViewModel.sections(layout: .makeDefault(), feed: .empty, data: data)

        let entry = try XCTUnwrap(sections.flatMap(\.entries).first { $0.kind == .releaseRadar })
        XCTAssertEqual(entry.connect?.wizardEntry, .chooseKind, "Either store: the type step")
        XCTAssertEqual(NowWidgetConnect(kind: .betaFeedback, connected: [])?.wizardEntry, .kind(.provider(.apple)))
        XCTAssertNil(NowWidgetConnect(kind: .releaseRadar, connected: [.googlePlay]), "One store is enough")
        XCTAssertNil(NowWidgetConnect(kind: .live, connected: []), "Any account feeds Live")
    }

    // MARK: Routes

    private func routes(for destination: TodayDestination) async -> [HomeRoute] {
        var routes: [HomeRoute] = []
        let coordinator = HomeCoordinator(routeHandler: { routes.append($0) })
        coordinator.open(destination, storage: storage)
        for _ in 0..<100 where routes.isEmpty {
            try? await Task.sleep(for: .milliseconds(10))
        }
        return routes
    }

    func testTheReleaseDestinationsPushTheirRoutes() async throws {
        let play = F.account("play", provider: .googlePlay)
        try await storage.save(play, id: play.id)
        let version = AppStoreVersionModel(id: "v1", platform: .ios, appId: "1")
        let app = GooglePlayAppItem(id: "com.northwind", packageName: "com.northwind", title: "Trailhead", isManuallyAdded: false)
        let release = GooglePlayReleaseModel(name: "2.6.1", status: .inProgress, versionCodes: ["261"], userFraction: 0.2,
                                             releaseNotes: [], inAppUpdatePriority: nil)

        guard case .versionDetail(let openedVersion, let account)? = await routes(for: .appStoreVersion(version, accountId: "acc")).first else {
            return XCTFail("Expected the version detail")
        }
        XCTAssertEqual(openedVersion, version)
        XCTAssertEqual(account.id, "acc")

        guard case .submissions(let appId, let appName, _)? = await routes(for: .submissions(appId: "1", appName: "Orbit", accountId: "acc")).first else {
            return XCTFail("Expected the submissions")
        }
        XCTAssertEqual(appId, "1")
        XCTAssertEqual(appName, "Orbit")

        guard case .googlePlayReleaseDetail(let openedApp, _, let track, let openedRelease)? =
                await routes(for: .googlePlayRelease(app: app, track: "production", release: release, accountId: "play")).first else {
            return XCTFail("Expected the release detail")
        }
        XCTAssertEqual(openedApp, app)
        XCTAssertEqual(track, "production")
        XCTAssertEqual(openedRelease, release)

        guard case .googlePlayTracks(let tracksApp, _)? = await routes(for: .googlePlayTracks(app: app, accountId: "play")).first else {
            return XCTFail("Expected the tracks")
        }
        XCTAssertEqual(tracksApp, app)
    }

    func testTheReleaseRoutesAreFixedSnakeCaseValues() {
        let app = GooglePlayAppItem(id: "p", packageName: "p", title: nil, isManuallyAdded: false)
        let release = GooglePlayReleaseModel(name: nil, status: .completed, versionCodes: [], userFraction: nil, releaseNotes: [], inAppUpdatePriority: nil)
        XCTAssertEqual(TodayDestination.appStoreVersion(AppStoreVersionModel(id: "v", appId: "1"), accountId: "a").analyticsRoute, "version_detail")
        XCTAssertEqual(TodayDestination.submissions(appId: "1", appName: "A", accountId: "a").analyticsRoute, "submissions")
        XCTAssertEqual(TodayDestination.googlePlayRelease(app: app, track: "t", release: release, accountId: "a").analyticsRoute,
                       "google_play_release_detail")
        XCTAssertEqual(TodayDestination.googlePlayTracks(app: app, accountId: "a").analyticsRoute, "google_play_tracks")
    }
}
