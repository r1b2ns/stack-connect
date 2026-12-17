import XCTest
@testable import StackConnect

/// A Now widget's full list (plan `now-tab.md` §4.1, task A5).
@MainActor
final class NowWidgetListViewModelTests: XCTestCase {

    private typealias F = TodayFixtures

    private var storage: MockPersistentStorable!
    private var analytics: MockAnalyticsTracker!
    private var provider: StubTodayProvider!

    override func setUp() async throws {
        storage = MockPersistentStorable()
        analytics = MockAnalyticsTracker()
        provider = StubTodayProvider()
        try await storage.save(F.account(), id: "acc")
    }

    private func makeSUT(_ kind: NowWidgetKind, newSince: Date? = nil) -> NowWidgetListViewModel {
        NowWidgetListViewModel(kind: kind, newSince: newSince, storage: storage, providers: [provider],
                               analytics: analytics, now: { F.now })
    }

    /// In Now's order (priority, then newest), so Now's first items are the
    /// list's first items.
    func testEveryItemOfTheWidgetInNowsOrderNotLimited() async {
        provider.cards = (0..<9).map { F.card("l\($0)", section: .live, priority: $0 % 3, minutesAgo: Double(9 - $0)) }
            + [F.card("a", section: .attention)]
        let sut = makeSUT(.live)

        await sut.load()

        XCTAssertTrue(sut.uiState.hasLoaded)
        XCTAssertEqual(sut.uiState.items.map(\.id), ["l8", "l5", "l2", "l7", "l4", "l1", "l6", "l3", "l0"],
                       "All 9, priority then newest, only Live")
    }

    func testTheListFollowsNowsDedupeRules() async {
        provider.cards = [F.card("att", section: .attention, dedupeKey: "k"), F.card("act", section: .activity, dedupeKey: "k"),
                          F.card("other", section: .activity)]
        let sut = makeSUT(.activity)

        await sut.load()

        XCTAssertEqual(sut.uiState.items.map(\.id), ["other"], "An item in Needs attention is not repeated")
    }

    func testAnEmptyList() async {
        let sut = makeSUT(.attention)

        await sut.load()

        XCTAssertTrue(sut.uiState.hasLoaded)
        XCTAssertTrue(sut.uiState.isEmpty)
    }

    func testNewMarksFollowNowsPreviousOpening() async {
        provider.cards = [F.card("fresh", section: .activity, minutesAgo: 5), F.card("old", section: .activity, minutesAgo: 120)]
        let sut = makeSUT(.activity, newSince: F.now.addingTimeInterval(-3600))

        await sut.load()

        XCTAssertEqual(sut.uiState.items.map(\.isNew), [true, false])
    }

    func testTheScreenIsTrackedWithItsKind() {
        let sut = makeSUT(.attention)

        sut.appeared()

        let event = analytics.trackedEvents.first { $0.name == AnalyticsEventName.screenView }
        XCTAssertEqual(event?.parameters["screen_name"], .string("now_widget_list"))
        XCTAssertEqual(event?.parameters["kind"], .string("attention"))
    }

    func testOpeningAnItemTracksItAndMarksItSeen() async throws {
        provider.cards = [F.card("fresh", section: .activity, minutesAgo: 5)]
        let sut = makeSUT(.activity, newSince: F.now.addingTimeInterval(-3600))
        await sut.load()
        let item = try XCTUnwrap(sut.uiState.items.first)

        let destination = sut.open(item)

        XCTAssertEqual(destination, .none)
        XCTAssertEqual(sut.uiState.items.first?.isNew, false)
        let event = try XCTUnwrap(analytics.actions(of: .todayCardOpened).first)
        XCTAssertEqual(event.parameters["screen_name"], .string("now_widget_list"))
        XCTAssertEqual(event.parameters["section"], .string("activity"))
    }
}
