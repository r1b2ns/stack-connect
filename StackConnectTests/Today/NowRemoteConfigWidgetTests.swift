import StackCore
import XCTest
@testable import StackConnect

/// Remote Config (plan `now-tab.md` §6.2, D5): the pinned project's active
/// template from the Remote Config snapshot; every tap opens the Remote
/// Config screen (Q12 default: no version history); the pinned projects are
/// first in line for the snapshot refresh.
@MainActor
final class NowRemoteConfigWidgetTests: XCTestCase {

    private typealias F = TodayFixtures

    private var storage: MockPersistentStorable!
    private let firebase = TodayFixtures.account("fb", name: "Northwind", provider: .firebase)
    private let pinned = NowWidgetConfiguration(kind: .remoteConfig, target: .firebaseProject(accountId: "fb", projectId: "t"))

    override func setUp() async throws {
        storage = MockPersistentStorable()
        try await storage.save(firebase, id: firebase.id)
    }

    private var snapshot: FirebaseAnalyticsWidgetSnapshot {
        FirebaseAnalyticsWidgetSnapshot(generatedAt: F.now, firebaseAccountCount: 1, projects: [
            FirebaseAnalyticsWidgetProject(accountId: "fb", projectId: "t", displayName: "Trailhead"),
            FirebaseAnalyticsWidgetProject(accountId: "fb", projectId: "m", displayName: "Mosaic")
        ])
    }

    private let summary = RemoteConfigSummary(versionNumber: "42", updateTime: TodayFixtures.now.addingTimeInterval(-7200),
                                              updatedBy: "ana@example.com", parameterCount: 12, conditionCount: 3)

    private func saveSummary(projectId: String = "t") async {
        await ServiceSnapshotCache<RemoteConfigSummary>(storage: storage)
            .save(summary, key: ServiceSnapshotKey.remoteConfig(accountId: "fb", projectId: projectId), accountId: "fb", at: F.now)
    }

    private func read() async -> NowWidgetData {
        let snapshot = self.snapshot
        return await NowWidgetDataReader(storage: storage, snapshot: { snapshot })
            .read(context: TodayContext(now: F.now, accounts: [firebase.id: firebase]))
    }

    func testThePinnedProjectShowsItsActiveTemplate() async {
        await saveSummary()

        let data = await read()

        guard case .remoteConfig(let project)? = data.body(for: pinned) else { return XCTFail("Expected a Remote Config body") }
        XCTAssertEqual(project.remoteConfig, summary)
        XCTAssertEqual(data.body(for: pinned)?.targetName, "Trailhead")
        XCTAssertEqual(NowRemoteConfigCopy.version(summary), "Version 42")
        XCTAssertNil(data.firebaseProjects.first { $0.target.projectId == "m" }?.remoteConfig)
    }

    func testWithoutATemplateTheWidgetIsEmpty() async {
        let data = await read()

        XCTAssertEqual(data.body(for: pinned)?.isEmpty, true)
        XCTAssertNil(data.body(for: NowWidgetConfiguration(kind: .remoteConfig))?.targetName, "No preview without a template")
    }

    func testEveryTapOpensRemoteConfigAndIsTracked() async throws {
        await saveSummary()
        let data = await read()
        let analytics = MockAnalyticsTracker()
        try await storage.save(NowWidgetLayout(widgets: [pinned]), id: NowWidgetLayoutStore.storageId)
        let sut = TodayViewModel(storage: storage, providers: [StubTodayProvider()], sync: MockTodaySync(),
                                 connectivity: MockConnectivityProviding(online: true), analytics: analytics,
                                 widgetDataReader: StubNowWidgetDataReader(data), firebaseRefresher: { MockFirebaseAnalyticsWidgetRefresher() },
                                 now: { F.now }, syncChangeDebounce: .milliseconds(1))
        await sut.appeared()
        let widget = try XCTUnwrap(sut.uiState.widgets.first)
        let target = HomeWidgetFirebaseTarget(accountId: "fb", projectId: "t", displayName: "Trailhead")

        XCTAssertEqual(sut.openHeader(widget), .remoteConfig(target))
        XCTAssertEqual(sut.openSummary(widget, element: .row), .remoteConfig(target), "Only the active version (Q12)")
        let events = analytics.actions(of: .nowWidgetTap)
        XCTAssertEqual(events.map { $0.parameters[AnalyticsParameterKey.element] }, [.string("header"), .string("row")])
        XCTAssertTrue(events.allSatisfy { $0.parameters[AnalyticsParameterKey.destination] == .string("remote_config") })
    }

    func testThePinnedProjectsComeFirstForTheSnapshotRefresh() async throws {
        try await storage.save(NowWidgetLayout(widgets: [pinned]), id: NowWidgetLayoutStore.storageId)
        let spy = SpyPrioritizingRefresher()
        let sut = TodayViewModel(storage: storage, providers: [StubTodayProvider()], sync: MockTodaySync(),
                                 connectivity: MockConnectivityProviding(online: true), analytics: MockAnalyticsTracker(),
                                 serviceSnapshots: spy, widgetDataReader: StubNowWidgetDataReader(),
                                 firebaseRefresher: { MockFirebaseAnalyticsWidgetRefresher() },
                                 now: { F.now }, syncChangeDebounce: .milliseconds(1))

        await sut.appeared()

        XCTAssertEqual(spy.priorities.last, [FirebaseAnalyticsWidgetProject.id(accountId: "fb", projectId: "t")])
    }

    func testTheGalleryOffersItUnderGrowth() async throws {
        await saveSummary()
        let sections = NowWidgetsViewModel.sections(layout: .makeDefault(), feed: .empty, data: await read())

        let growth = try XCTUnwrap(sections.first { $0.group == .growth })
        XCTAssertEqual(growth.entries.map(\.kind), [.realtime, .stability, .remoteConfig])
        XCTAssertEqual(growth.entries.last?.preview?.targetName, "Trailhead")
        XCTAssertEqual(growth.entries.last?.action, .add)
    }
}

/// Records the projects Now asks to refresh first.
@MainActor
private final class SpyPrioritizingRefresher: TodayServiceSnapshotRefreshing {
    private(set) var priorities: [Set<String>] = []

    func refreshStale() async -> Bool { false }

    func refreshStale(prioritizing firebaseProjectIds: Set<String>) async -> Bool {
        priorities.append(firebaseProjectIds)
        return false
    }
}
