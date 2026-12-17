import StackCore
import XCTest
@testable import StackConnect

/// Stability (plan `now-tab.md` §6.2, D4): the pinned project's crash-free
/// users and its worst versions; the number, the rows and the title open the
/// Analytics dashboard (Q13 default).
@MainActor
final class NowStabilityWidgetTests: XCTestCase {

    private typealias F = TodayFixtures

    private let firebase = TodayFixtures.account("fb", name: "Northwind", provider: .firebase)

    private func project(crashFree: Double?, versions: [FirebaseVersionStabilityRow] = []) -> FirebaseAnalyticsWidgetProject {
        let metrics = crashFree.map {
            FirebaseAnalyticsWidgetMetrics(updatedAt: F.now, realtimeTotal: nil, realtimePerMinute: [], dau: nil, wau: nil,
                                           mau: nil, dauSeries: [], crashFreeRate: $0)
        }
        let stability = versions.isEmpty ? nil : FirebaseVersionStability(fetchedAt: F.now, current: versions, previous: [])
        return FirebaseAnalyticsWidgetProject(accountId: firebase.id, projectId: "t", displayName: "Trailhead",
                                              metrics: metrics, versionStability: stability)
    }

    private func data(_ project: FirebaseAnalyticsWidgetProject) -> NowWidgetData {
        let snapshot = FirebaseAnalyticsWidgetSnapshot(generatedAt: F.now, firebaseAccountCount: 1, projects: [project])
        var data = NowWidgetData(connectedProviders: [.firebase])
        data.firebaseProjects = NowFirebaseProjectsReader(snapshot: { snapshot })
            .projects(context: TodayContext(now: F.now, accounts: [firebase.id: firebase]))
        return data
    }

    private func row(_ version: String, _ platform: String = "iOS", users: Int = 500, rate: Double?) -> FirebaseVersionStabilityRow {
        FirebaseVersionStabilityRow(appVersion: version, platform: platform, activeUsers: users, crashFreeRate: rate)
    }

    private let pinned = NowWidgetConfiguration(kind: .stability, target: .firebaseProject(accountId: "fb", projectId: "t"))

    func testTheWorstVersionsComeFirstAndSmallOnesAreLeftOut() throws {
        let data = data(project(crashFree: 0.992, versions: [
            row("2.6.1", rate: 0.996), row("2.6.1", "Android", rate: 0.978), row("2.6.0", rate: 0.994),
            row("2.5.0", users: 10, rate: 0.5), row("2.4.0", rate: nil), row("2.3.0", rate: 0.999)
        ]))

        guard case .stability(let shown)? = data.body(for: pinned) else { return XCTFail("Expected a Stability body") }
        XCTAssertEqual(shown.metrics?.crashFreeRate, 0.992)
        XCTAssertEqual(shown.worstVersions.map(NowStabilityCopy.versionLabel), ["Android 2.6.1", "iOS 2.6.0", "iOS 2.6.1"],
                       "At most 3; a version with a handful of users or no rate is left out")
        XCTAssertEqual(data.body(for: pinned)?.targetName, "Trailhead")
    }

    func testWithoutNumbersTheWidgetIsEmpty() {
        XCTAssertEqual(data(project(crashFree: nil)).body(for: pinned)?.isEmpty, true)
        XCTAssertEqual(data(project(crashFree: nil, versions: [row("1.0", rate: 0.9)])).body(for: pinned)?.isEmpty, false,
                       "Versions alone are something to show")
    }

    func testTheLevelColours() {
        XCTAssertEqual(NowStabilityCopy.tint(0.996), .green)
        XCTAssertEqual(NowStabilityCopy.tint(0.985), .orange)
        XCTAssertEqual(NowStabilityCopy.tint(0.95), .red)
    }

    func testEveryTapOpensTheAnalyticsDashboardAndIsTracked() async throws {
        let storage = MockPersistentStorable()
        let analytics = MockAnalyticsTracker()
        try await storage.save(firebase, id: firebase.id)
        try await storage.save(NowWidgetLayout(widgets: [pinned]), id: NowWidgetLayoutStore.storageId)
        let sut = TodayViewModel(storage: storage, providers: [StubTodayProvider()], sync: MockTodaySync(),
                                 connectivity: MockConnectivityProviding(online: true), analytics: analytics,
                                 widgetDataReader: StubNowWidgetDataReader(data(project(crashFree: 0.99, versions: [row("2.6.1", rate: 0.97)]))),
                                 firebaseRefresher: { MockFirebaseAnalyticsWidgetRefresher() },
                                 now: { F.now }, syncChangeDebounce: .milliseconds(1))
        await sut.appeared()
        let widget = try XCTUnwrap(sut.uiState.widgets.first)
        let target = HomeWidgetFirebaseTarget(accountId: "fb", projectId: "t", displayName: "Trailhead")

        XCTAssertEqual(sut.openHeader(widget), .analytics(target))
        XCTAssertEqual(sut.openSummary(widget, element: .heroValue), .analytics(target))
        XCTAssertEqual(sut.openSummary(widget, element: .heroRow), .analytics(target), "No crashes-by-version screen yet (Q13)")

        let events = analytics.actions(of: .nowWidgetTap)
        XCTAssertEqual(events.map { $0.parameters[AnalyticsParameterKey.element] },
                       [.string("header"), .string("hero_value"), .string("hero_row")])
        XCTAssertTrue(events.allSatisfy { $0.parameters[AnalyticsParameterKey.widget] == .string("stability") })
    }

    func testTheGalleryOffersItUnderGrowthWithThePicker() throws {
        let sections = NowWidgetsViewModel.sections(layout: .makeDefault(), feed: .empty, data: data(project(crashFree: 0.99)))
        let growth = try XCTUnwrap(sections.first { $0.group == .growth })
        XCTAssertEqual(growth.entries.map(\.kind), [.realtime, .stability, .remoteConfig])
        let entry = try XCTUnwrap(growth.entries.first { $0.kind == .stability })
        XCTAssertEqual(entry.action, .add)
        XCTAssertEqual(entry.preview?.targetName, "Trailhead")
        XCTAssertEqual(data(project(crashFree: 0.99)).targets(for: .stability).map(\.name), ["Trailhead"])
    }
}
