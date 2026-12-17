import XCTest
@testable import StackConnect

/// Beta feedback (plan `now-tab.md` §6.2, D2): rows from the TestFlight
/// snapshot, newest first, old ones out, each opening the feedback detail;
/// the snapshot keeps the feedback and still reads older snapshots.
@MainActor
final class NowBetaFeedbackTests: XCTestCase {

    private typealias F = TodayFixtures

    private var storage: MockPersistentStorable!
    private let asc = TodayFixtures.account("asc", provider: .apple)

    override func setUp() async throws {
        storage = MockPersistentStorable()
    }

    private func app(_ id: String, name: String = "Orbit", archived: Bool = false) -> AppModel {
        AppModel(id: id, name: name, bundleId: "com.northwind.\(id)", platform: "IOS", accountId: asc.id, isArchived: archived)
    }

    private func save(_ app: AppModel, feedback: [BetaFeedbackModel]?) async throws {
        try await storage.save(app, id: app.id)
        let summary = TestFlightSummary(latestBuild: nil, groupCount: 1, externalGroupCount: 0, testerCount: 3, latestFeedback: feedback)
        await ServiceSnapshotCache<TestFlightSummary>(storage: storage)
            .save(summary, key: ServiceSnapshotKey.testFlight(accountId: app.accountId, appId: app.id), accountId: app.accountId, at: F.now)
    }

    private func read() async -> [NowWidgetRow] {
        await NowBetaFeedbackReader(storage: storage).rows(context: TodayContext(now: F.now, accounts: [asc.id: asc]))
    }

    // MARK: Reader

    func testTheLatestFeedbackOfEveryAppShowsNewestFirstAndOpensItsDetail() async throws {
        let crash = BetaFeedbackModel.stub(id: "c1", kind: .crash, hoursAgo: 5)
        let shot = BetaFeedbackModel.stub(id: "s1", kind: .screenshot, hoursAgo: 1)
        let other = BetaFeedbackModel.stub(id: "c2", kind: .crash, hoursAgo: 3)
        try await save(app("1"), feedback: [crash, shot])
        try await save(app("2", name: "Kids"), feedback: [other])

        let rows = await read()

        XCTAssertEqual(rows.map(\.id), ["feedback.asc.1.s1", "feedback.asc.2.c2", "feedback.asc.1.c1"])
        XCTAssertEqual(rows.first?.destination, .betaFeedback(shot, appId: "1", accountId: "asc"))
        XCTAssertEqual(rows.map(\.accountId), ["asc", "asc", "asc"], "The row's account (grouping by account)")
        guard case .betaFeedback(let item)? = rows.first?.content else { return XCTFail("Expected a feedback row") }
        XCTAssertEqual(item.appName, "Orbit")
        XCTAssertEqual(item.platform, .iOS)
        for row in rows {
            XCTAssertNotEqual(row.destination, .none)
        }
    }

    func testOldFeedbackArchivedAppsAndSnapshotsWithoutFeedbackShowNothing() async throws {
        try await save(app("1"), feedback: [.stub(id: "old", hoursAgo: 31 * 24)])
        try await save(app("2", archived: true), feedback: [.stub(id: "a", hoursAgo: 1)])
        try await save(app("3"), feedback: nil)

        let rows = await read()

        XCTAssertTrue(rows.isEmpty)
    }

    func testTheSameFeedbackThroughTwoAccountsShowsOnce() {
        let feedback = BetaFeedbackModel.stub(id: "c1", hoursAgo: 1)
        let rows = NowBetaFeedbackReader.rows([(app("1"), [feedback]), (app("1"), [feedback])], now: F.now)
        XCTAssertEqual(rows.count, 1)
    }

    // MARK: Snapshot

    func testTheSnapshotKeepsTheFeedbackAndReadsOlderSnapshots() throws {
        let summary = TestFlightSummary(latestBuild: nil, groupCount: 1, externalGroupCount: 0, testerCount: nil,
                                        latestFeedback: [.stub(id: "c1", screenshots: [
                                            BetaFeedbackScreenshotModel(url: "https://example.com/1.png", width: 10, height: 20, expirationDate: F.now)
                                        ])])
        let decoded = try JSONDecoder().decode(TestFlightSummary.self, from: JSONEncoder().encode(summary))
        XCTAssertEqual(decoded, summary)

        let old = #"{"groupCount": 2, "externalGroupCount": 1}"#
        let legacy = try JSONDecoder().decode(TestFlightSummary.self, from: Data(old.utf8))
        XCTAssertNil(legacy.latestFeedback)
        XCTAssertEqual(legacy.groupCount, 2)
    }

    // MARK: Widget

    func testTheWidgetShowsTheRowsAndItsTapsAreTracked() async throws {
        try await storage.save(F.account(), id: "acc")
        try await storage.save(NowWidgetLayout(widgets: [NowWidgetConfiguration(kind: .betaFeedback)]), id: NowWidgetLayoutStore.storageId)
        let analytics = MockAnalyticsTracker()
        var data = NowWidgetData(connectedProviders: [.apple])
        let feedback = BetaFeedbackModel.stub(id: "c1", hoursAgo: 1)
        data.betaFeedback = NowBetaFeedbackReader.rows([(app("1"), [feedback])], now: F.now)
        let sut = TodayViewModel(storage: storage, providers: [StubTodayProvider()], sync: MockTodaySync(),
                                 connectivity: MockConnectivityProviding(online: true), analytics: analytics,
                                 widgetDataReader: StubNowWidgetDataReader(data), now: { F.now }, syncChangeDebounce: .milliseconds(1))
        await sut.appeared()

        let row = try XCTUnwrap(sut.uiState.widgets.first?.body.rows.first)
        XCTAssertEqual(sut.open(row, in: .betaFeedback), .betaFeedback(feedback, appId: "1", accountId: "asc"))
        XCTAssertEqual(sut.openHeader(.betaFeedback), .nowWidgetList(.betaFeedback, newSince: nil))
        let event = try XCTUnwrap(analytics.actions(of: .nowWidgetTap).first)
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.widget], .string("beta_feedback"))
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.destination], .string("test_flight_feedback_detail"))
    }

    func testTheGalleryOffersItUnderStoresOrToConnectAppStoreConnect() throws {
        let connected = NowWidgetsViewModel.sections(layout: .makeDefault(), feed: .empty, data: NowWidgetData(connectedProviders: [.apple]))
        XCTAssertEqual(connected.first { $0.group == .stores }?.entries.map(\.kind).contains(.betaFeedback), true)

        let playOnly = NowWidgetsViewModel.sections(layout: .makeDefault(), feed: .empty, data: NowWidgetData(connectedProviders: [.googlePlay]))
        let entry = try XCTUnwrap(playOnly.flatMap(\.entries).first { $0.kind == .betaFeedback })
        XCTAssertEqual(entry.connect?.wizardEntry, .kind(.provider(.apple)), "TestFlight is App Store Connect only")
    }

    func testTheFeedbackDestinationPushesItsDetail() async throws {
        try await storage.save(asc, id: asc.id)
        let feedback = BetaFeedbackModel.stub(id: "c1")
        var routes: [HomeRoute] = []
        let coordinator = HomeCoordinator(routeHandler: { routes.append($0) })

        coordinator.open(.betaFeedback(feedback, appId: "1", accountId: "asc"), storage: storage)
        for _ in 0..<100 where routes.isEmpty {
            try? await Task.sleep(for: .milliseconds(10))
        }

        guard case .testFlightFeedbackDetail(let opened, let appId, let account)? = routes.first else {
            return XCTFail("Expected the feedback detail, got \(routes)")
        }
        XCTAssertEqual(opened, feedback)
        XCTAssertEqual(appId, "1")
        XCTAssertEqual(account.id, "asc")
    }
}
