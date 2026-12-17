import StackCore
import XCTest
@testable import StackConnect

/// Realtime (plan `now-tab.md` §6.2, D3) and the target picker every Growth
/// widget shares: the projects it can pin, the widget's number and title,
/// its taps, the refresh of the pinned projects and Add → pick → pinned.
@MainActor
final class NowRealtimeWidgetTests: XCTestCase {

    private typealias F = TodayFixtures

    private var storage: MockPersistentStorable!
    private var analytics: MockAnalyticsTracker!
    private var refresher: MockFirebaseAnalyticsWidgetRefresher!
    private let firebase = TodayFixtures.account("fb", name: "Northwind", provider: .firebase)

    override func setUp() async throws {
        storage = MockPersistentStorable()
        analytics = MockAnalyticsTracker()
        refresher = MockFirebaseAnalyticsWidgetRefresher()
        try await storage.save(firebase, id: firebase.id)
    }

    private func project(_ id: String, name: String, realtime: Int? = nil, perMinute: [Int] = []) -> FirebaseAnalyticsWidgetProject {
        let metrics = FirebaseAnalyticsWidgetMetrics(updatedAt: F.now, realtimeTotal: realtime, realtimePerMinute: perMinute,
                                                     dau: nil, wau: nil, mau: nil, dauSeries: [], crashFreeRate: nil)
        return FirebaseAnalyticsWidgetProject(accountId: firebase.id, projectId: id, displayName: name, accountName: "Northwind",
                                              metrics: realtime == nil ? nil : metrics)
    }

    private func data(_ projects: [FirebaseAnalyticsWidgetProject]) -> NowWidgetData {
        let snapshot = FirebaseAnalyticsWidgetSnapshot(generatedAt: F.now, firebaseAccountCount: 1, projects: projects)
        var data = NowWidgetData(connectedProviders: [.firebase])
        data.firebaseProjects = NowFirebaseProjectsReader(snapshot: { snapshot }).projects(context: TodayContext(now: F.now, accounts: [firebase.id: firebase]))
        return data
    }

    private func makeNow(_ data: NowWidgetData, layout: [NowWidgetConfiguration]) async throws -> TodayViewModel {
        try await storage.save(NowWidgetLayout(widgets: layout), id: NowWidgetLayoutStore.storageId)
        let refresher = self.refresher!
        let sut = TodayViewModel(storage: storage, providers: [StubTodayProvider()], sync: MockTodaySync(),
                                 connectivity: MockConnectivityProviding(online: true), analytics: analytics,
                                 widgetDataReader: StubNowWidgetDataReader(data), firebaseRefresher: { refresher },
                                 now: { F.now }, syncChangeDebounce: .milliseconds(1))
        await sut.appeared()
        return sut
    }

    private func pinned(_ id: String) -> NowWidgetConfiguration {
        NowWidgetConfiguration(kind: .realtime, target: .firebaseProject(accountId: "fb", projectId: id))
    }

    // MARK: Projects

    func testTheProjectsOfStoredFirebaseAccountsByName() {
        let other = FirebaseAnalyticsWidgetProject(accountId: "gone", projectId: "x", displayName: "Alpha")
        let snapshot = FirebaseAnalyticsWidgetSnapshot(generatedAt: F.now, firebaseAccountCount: 1,
                                                       projects: [project("t", name: "Trailhead"), project("m", name: "Mosaic"), other])

        let projects = NowFirebaseProjectsReader(snapshot: { snapshot })
            .projects(context: TodayContext(now: F.now, accounts: [firebase.id: firebase]))

        XCTAssertEqual(projects.map(\.name), ["Mosaic", "Trailhead"], "A project of an account no longer stored is left out")
        XCTAssertTrue(NowFirebaseProjectsReader(snapshot: { snapshot }).projects(context: TodayContext(now: F.now, accounts: [:])).isEmpty)
    }

    func testTheWidgetShowsItsPinnedProject() {
        let data = data([project("t", name: "Trailhead", realtime: 128), project("m", name: "Mosaic", realtime: 5)])

        guard case .realtime(let shown)? = data.body(for: pinned("t")) else { return XCTFail("Expected a Realtime body") }
        XCTAssertEqual(shown.name, "Trailhead")
        XCTAssertEqual(shown.metrics?.realtimeTotal, 128)
        XCTAssertEqual(data.body(for: pinned("t"))?.targetName, "Trailhead")

        let gone = data.body(for: pinned("deleted"))
        XCTAssertEqual(gone?.isEmpty, true, "A project that is gone shows the empty text")
        XCTAssertEqual(data.body(for: NowWidgetConfiguration(kind: .realtime))?.targetName, "Mosaic",
                       "Unpinned (the gallery's preview): the first project with numbers")
    }

    // MARK: Now

    func testOnNowTheTitleNamesTheProjectAndEveryTapOpensItsDashboard() async throws {
        let sut = try await makeNow(data([project("t", name: "Trailhead", realtime: 128)]), layout: [pinned("t")])
        let widget = try XCTUnwrap(sut.uiState.widgets.first)
        let target = HomeWidgetFirebaseTarget(accountId: "fb", projectId: "t", displayName: "Trailhead", accountName: "Northwind")

        XCTAssertEqual(widget.subtitle, "Trailhead")
        XCTAssertEqual(sut.openHeader(widget), .analytics(target))
        XCTAssertEqual(sut.openSummary(widget, element: .heroValue), .analytics(target))

        let events = analytics.actions(of: .nowWidgetTap)
        XCTAssertEqual(events.map { $0.parameters[AnalyticsParameterKey.element] }, [.string("header"), .string("hero_value")])
        XCTAssertEqual(events.first?.parameters[AnalyticsParameterKey.widget], .string("realtime"))
        XCTAssertEqual(events.first?.parameters[AnalyticsParameterKey.destination], .string("analytics_dashboard"))

        sut.enterEditMode()
        XCTAssertEqual(sut.openHeader(widget), .none)
        XCTAssertEqual(sut.openSummary(widget, element: .heroValue), .none)
    }

    func testAProjectWithoutNumbersIsHiddenBrowsingAndEmptyInEditMode() async throws {
        let sut = try await makeNow(data([project("t", name: "Trailhead")]), layout: [pinned("t")])

        XCTAssertTrue(sut.uiState.widgets.isEmpty)
        sut.enterEditMode()
        XCTAssertEqual(sut.uiState.widgets.first?.isEmpty, true)
    }

    func testTheProjectsNowPinsAreRefreshed() async throws {
        let sut = try await makeNow(data([project("t", name: "Trailhead", realtime: 1)]),
                                    layout: [pinned("t"), NowWidgetConfiguration(kind: .live)])

        await sut.refreshPinnedFirebaseProjects()

        XCTAssertEqual(refresher.refreshCalls.last?.map(\.projectId), ["t"])
    }

    func testNothingPinnedRefreshesNothing() async throws {
        let sut = try await makeNow(data([project("t", name: "Trailhead", realtime: 1)]), layout: [NowWidgetConfiguration(kind: .live)])

        await sut.refreshPinnedFirebaseProjects()

        XCTAssertTrue(refresher.refreshCalls.isEmpty)
    }

    // MARK: Gallery and target picker

    func testAddAsksForTheProjectAndPinsIt() async throws {
        let now = try await makeNow(data([project("t", name: "Trailhead", realtime: 1), project("m", name: "Mosaic")]), layout: [pinned("t")])
        let gallery = NowWidgetsViewModel(source: .toolbar, editor: now, analytics: analytics)
        let entry = try XCTUnwrap(gallery.uiState.sections.first { $0.group == .growth }?.entries.first { $0.kind == .realtime })
        XCTAssertEqual(entry.action, .add, "Mosaic is still free")

        gallery.add(.realtime)

        let request = try XCTUnwrap(gallery.uiState.targetRequest)
        XCTAssertEqual(request.choices.map(\.option.name), ["Mosaic", "Trailhead"])
        XCTAssertEqual(request.choices.map(\.isOnNow), [false, true], "One widget per project")
        XCTAssertEqual(now.uiState.layout.widgets.count, 1, "Nothing added before a project is picked")

        gallery.add(.realtime, target: .firebaseProject(accountId: "fb", projectId: "m"))

        XCTAssertNil(gallery.uiState.targetRequest)
        XCTAssertEqual(now.uiState.layout.widgets.map(\.target), [.firebaseProject(accountId: "fb", projectId: "t"),
                                                                  .firebaseProject(accountId: "fb", projectId: "m")])
        XCTAssertEqual(analytics.actions(of: .nowWidgetAdded).last?.parameters[AnalyticsParameterKey.kind], .string("realtime"))
        let after = try XCTUnwrap(gallery.uiState.sections.flatMap(\.entries).first { $0.kind == .realtime })
        XCTAssertEqual(after.action, .remove, "Every project is pinned")
    }

    func testCancellingThePickerAddsNothing() async throws {
        let now = try await makeNow(data([project("t", name: "Trailhead", realtime: 1)]), layout: [])
        let gallery = NowWidgetsViewModel(source: .toolbar, editor: now, analytics: analytics)

        gallery.add(.realtime)
        gallery.cancelTargetPicker()

        XCTAssertNil(gallery.uiState.targetRequest)
        XCTAssertTrue(now.uiState.layout.widgets.isEmpty)
        XCTAssertTrue(analytics.actions(of: .nowWidgetAdded).isEmpty)
    }

    func testWithoutFirebaseTheGalleryOffersToConnectIt() throws {
        let sections = NowWidgetsViewModel.sections(layout: .makeDefault(), feed: .empty, data: NowWidgetData(connectedProviders: [.apple]))
        let entry = try XCTUnwrap(sections.flatMap(\.entries).first { $0.kind == .realtime })
        XCTAssertEqual(entry.action, .connect)
        XCTAssertEqual(entry.connect?.wizardEntry, .kind(.provider(.firebase)))
    }
}
