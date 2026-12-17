import XCTest
@testable import StackConnect

/// Code review fixes, group 4: dismissing hides only the dismissed card,
/// the full list keeps Now's order, widgets without a body are reachable in
/// edit mode, the gallery asks which pinned widget to remove, Remote Config
/// has no list, a missing account says so, and taps share one swipe check.
@MainActor
final class NowBehaviourFixesTests: XCTestCase {

    private typealias F = TodayFixtures

    // MARK: Dismissal and dedupe

    func testDismissingAnAttentionCardShowsItsActivityTwin() {
        let attention = F.card("att", section: .attention, dedupeKey: "pr.1")
        let activity = F.card("act", section: .activity, dedupeKey: "pr.1")
        let readState = TodayReadState(dismissedCardIds: ["att"])

        let feed = TodayFeedBuilder.build(F.input([attention, activity], readState: readState))

        XCTAssertNil(feed.section(.attention))
        XCTAssertEqual(feed.section(.activity)?.ids, ["act"], "Only the dismissed card hides; Activity can't be dismissed")
    }

    func testWithoutDismissalTheAttentionCardStillWinsTheDedupe() {
        let attention = F.card("att", section: .attention, dedupeKey: "pr.1")
        let activity = F.card("act", section: .activity, dedupeKey: "pr.1")

        let feed = TodayFeedBuilder.build(F.input([attention, activity]))

        XCTAssertEqual(feed.section(.attention)?.ids, ["att"])
        XCTAssertNil(feed.section(.activity))
    }

    // MARK: Full list order

    func testTheFullListStartsWithNowsCards() async throws {
        let storage = MockPersistentStorable()
        try await storage.save(F.account(), id: "acc")
        let provider = StubTodayProvider()
        // A high priority card older than the others: date order would put
        // it last, Now puts it first.
        provider.cards = [F.card("old.urgent", section: .attention, priority: 9, minutesAgo: 300)]
            + (0..<5).map { F.card("a\($0)", section: .attention, minutesAgo: Double($0 + 1)) }
        let now = TodayViewModel(storage: storage, providers: [provider], sync: MockTodaySync(),
                                 connectivity: MockConnectivityProviding(online: true), analytics: MockAnalyticsTracker(),
                                 widgetDataReader: StubNowWidgetDataReader(), now: { F.now }, syncChangeDebounce: .milliseconds(1))
        await now.appeared()
        let list = NowWidgetListViewModel(kind: .attention, newSince: nil, storage: storage, providers: [provider],
                                          widgetDataReader: StubNowWidgetDataReader(), analytics: MockAnalyticsTracker(), now: { F.now })
        await list.load()

        let shown = try XCTUnwrap(now.uiState.feed.section(.attention)?.ids)
        XCTAssertEqual(shown.first, "old.urgent")
        XCTAssertEqual(Array(list.uiState.items.map(\.id).prefix(shown.count)), shown)
    }

    // MARK: Widgets without a body

    private func makeNow(layout: NowWidgetLayout, data: NowWidgetData) async throws -> TodayViewModel {
        let storage = MockPersistentStorable()
        try await storage.save(F.account(), id: "acc")
        try await storage.save(layout, id: NowWidgetLayoutStore.storageId)
        let provider = StubTodayProvider()
        provider.cards = [F.card("l0", section: .live)]
        let sut = TodayViewModel(storage: storage, providers: [provider], sync: MockTodaySync(),
                                 connectivity: MockConnectivityProviding(online: true), analytics: MockAnalyticsTracker(),
                                 widgetDataReader: StubNowWidgetDataReader(data), now: { F.now }, syncChangeDebounce: .milliseconds(1))
        await sut.appeared()
        return sut
    }

    func testASpotlightWithProjectsOffShowsOnlyInEditModeAndCanBeRemoved() async throws {
        let spotlight = NowWidgetConfiguration(kind: .projectSpotlight, target: .project(id: UUID()))
        let live = NowWidgetConfiguration(kind: .live)
        let sut = try await makeNow(layout: NowWidgetLayout(widgets: [live, spotlight]), data: NowWidgetData())

        XCTAssertEqual(sut.uiState.widgets.map(\.kind), [.live], "Hidden while browsing")

        sut.enterEditMode()
        XCTAssertEqual(sut.uiState.widgets.map(\.kind), [.live, .projectSpotlight], "Reachable in edit mode")
        XCTAssertEqual(sut.uiState.widgets.last?.body, .unavailable)
        XCTAssertTrue(sut.moveWidget(id: spotlight.id, by: -1))
        XCTAssertEqual(sut.uiState.layout.kinds, [.projectSpotlight, .live])
        sut.askToRemoveWidget(id: spotlight.id)
        sut.confirmRemoval(try XCTUnwrap(sut.uiState.pendingRemoval))
        XCTAssertEqual(sut.uiState.layout.kinds, [.live])
    }

    func testOnlyBodilessWidgetsLeftIsAnEmptyNowNotAQuietOne() async throws {
        let spotlight = NowWidgetConfiguration(kind: .projectSpotlight, target: .project(id: UUID()))
        let sut = try await makeNow(layout: NowWidgetLayout(widgets: [spotlight]), data: NowWidgetData())

        XCTAssertTrue(sut.uiState.showsEmptyLayout)
        XCTAssertFalse(sut.uiState.isQuiet)
    }

    func testMoveDownStopsAtTheLastWidgetOnScreen() async throws {
        let live = NowWidgetConfiguration(kind: .live)
        // Empty, so hidden while browsing.
        let radar = NowWidgetConfiguration(kind: .releaseRadar)
        let sut = try await makeNow(layout: NowWidgetLayout(widgets: [live, radar]), data: NowWidgetData())

        XCTAssertEqual(sut.uiState.widgets.map(\.kind), [.live])
        XCTAssertFalse(sut.moveWidget(id: live.id, by: 1), "No hidden slot is passed")
        XCTAssertEqual(sut.uiState.layout.kinds, [.live, .releaseRadar])
    }

    // MARK: Gallery removal of pinned widgets

    func testRemovingAPinnedKindWithSeveralWidgetsAsksWhichOne() throws {
        let first = NowWidgetConfiguration(kind: .realtime, target: .firebaseProject(accountId: "fb", projectId: "p1"))
        let second = NowWidgetConfiguration(kind: .realtime, target: .firebaseProject(accountId: "fb", projectId: "p2"))
        let editor = FakeLayoutEditor(layout: NowWidgetLayout(widgets: [first, second]))
        let sut = NowWidgetsViewModel(source: .toolbar, editor: editor, analytics: MockAnalyticsTracker())

        sut.askToRemove(.realtime)

        XCTAssertNil(sut.uiState.pendingRemoval, "Not the first one blindly")
        let request = try XCTUnwrap(sut.uiState.targetRequest)
        XCTAssertEqual(request.purpose, .remove)
        XCTAssertEqual(request.choices.map(\.widgetId), [first.id, second.id])

        sut.pick(try XCTUnwrap(request.choices.last), in: request)
        XCTAssertNil(sut.uiState.targetRequest)
        sut.targetPickerDismissed()

        XCTAssertEqual(sut.uiState.pendingRemoval?.id, second.id)
    }

    func testRemovingAKindWithOneWidgetAsksToConfirmDirectly() {
        let only = NowWidgetConfiguration(kind: .realtime, target: .firebaseProject(accountId: "fb", projectId: "p1"))
        let editor = FakeLayoutEditor(layout: NowWidgetLayout(widgets: [only]))
        let sut = NowWidgetsViewModel(source: .toolbar, editor: editor, analytics: MockAnalyticsTracker())

        sut.askToRemove(.realtime)

        XCTAssertNil(sut.uiState.targetRequest)
        XCTAssertEqual(sut.uiState.pendingRemoval?.id, only.id)
    }

    // MARK: Remote Config

    func testRemoteConfigIsNotAList() {
        XCTAssertFalse(NowWidgetKind.remoteConfig.isList, "It shows one template in short: no See all")
    }

    // MARK: Missing account

    func testOpeningAnItemOfAMissingAccountTellsTheUser() async throws {
        var routes: [HomeRoute] = []
        let coordinator = HomeCoordinator(routeHandler: { routes.append($0) })

        coordinator.open(.testFlight(appId: "app", accountId: "gone"), storage: MockPersistentStorable())
        for _ in 0..<100 where coordinator.missingAccountNotice == nil {
            try await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertNotNil(coordinator.missingAccountNotice)
        XCTAssertTrue(routes.isEmpty)
    }

    // MARK: Swipe-aware taps

    func testATapRunsWithoutATrackerOrAnOpenSwipe() {
        var runs = 0
        let none: NowSwipeTracker? = nil
        none.perform { runs += 1 }
        let tracker: NowSwipeTracker? = NowSwipeTracker()
        tracker.perform { runs += 1 }

        XCTAssertEqual(runs, 2)
    }
}

// MARK: - Fakes

@MainActor
private final class FakeLayoutEditor: NowWidgetLayoutEditing {
    var widgetLayout: NowWidgetLayout
    var widgetFeed: TodayFeed = .empty
    var widgetData = NowWidgetData()

    init(layout: NowWidgetLayout) {
        widgetLayout = layout
    }

    func addWidget(_ kind: NowWidgetKind, target: NowWidgetTarget?) -> Bool {
        widgetLayout.add(kind, target: target)
    }

    func removeWidget(id: UUID) -> Bool {
        widgetLayout.remove(id: id)
    }

    func galleryOpened() async {}
    func galleryClosed() {}
}
