import XCTest
@testable import StackConnect

/// Now's edit mode (plan `now-tab.md` §4, task C1): entering and leaving,
/// removing a widget only after the user confirms, nothing navigating or
/// dismissing while editing, and the events.
@MainActor
final class NowEditModeTests: XCTestCase {

    private typealias F = TodayFixtures

    private var storage: MockPersistentStorable!
    private var analytics: MockAnalyticsTracker!
    private var provider: StubTodayProvider!

    override func setUp() async throws {
        storage = MockPersistentStorable()
        analytics = MockAnalyticsTracker()
        provider = StubTodayProvider()
        try await storage.save(F.account(), id: "acc")
        provider.cards = TodaySection.allCases.map { F.card("\($0)", section: $0) }
    }

    private func makeSUT() -> TodayViewModel {
        TodayViewModel(storage: storage, providers: [provider], sync: MockTodaySync(),
                       connectivity: MockConnectivityProviding(online: true), analytics: analytics,
                       now: { F.now }, syncChangeDebounce: .milliseconds(1))
    }

    private func loadedSUT() async -> TodayViewModel {
        let sut = makeSUT()
        await sut.appeared()
        return sut
    }

    private func storedKinds() async -> [NowWidgetKind]? {
        try? await storage.fetch(NowWidgetLayout.self, id: NowWidgetLayoutStore.storageId)?.kinds
    }

    private func waitForStoredKinds(_ kinds: [NowWidgetKind], file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<100 {
            if await storedKinds() == kinds { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Stored layout is \(String(describing: await storedKinds())), expected \(kinds)", file: file, line: line)
    }

    private func widgetId(_ kind: NowWidgetKind, in sut: TodayViewModel) throws -> UUID {
        try XCTUnwrap(sut.uiState.layout.widgets.first { $0.kind == kind }?.id)
    }

    // MARK: Mode

    func testALongPressEntersEditModeAndOKLeavesIt() async {
        let sut = await loadedSUT()
        XCTAssertEqual(sut.uiState.mode, .browsing)

        sut.enterEditMode()
        XCTAssertTrue(sut.uiState.isEditing)

        sut.exitEditMode()
        XCTAssertEqual(sut.uiState.mode, .browsing)

        XCTAssertEqual(analytics.actions(of: .nowEditModeEntered).count, 1)
        XCTAssertEqual(analytics.actions(of: .nowEditModeEntered).first?.parameters["source"], .string("long_press"))
        XCTAssertEqual(analytics.actions(of: .nowEditModeEntered).first?.parameters["screen_name"], .string("today"))
        XCTAssertEqual(analytics.actions(of: .nowEditModeExited).first?.parameters["changes"], .int(0))
    }

    func testEnteringOrLeavingTwiceSendsOneEvent() async {
        let sut = await loadedSUT()

        sut.enterEditMode()
        sut.enterEditMode()
        sut.exitEditMode()
        sut.exitEditMode()

        XCTAssertEqual(analytics.actions(of: .nowEditModeEntered).count, 1)
        XCTAssertEqual(analytics.actions(of: .nowEditModeExited).count, 1)
    }

    func testTheExitCountsTheChangesOfThisSessionOnly() async throws {
        let sut = await loadedSUT()
        // A change outside edit mode is not counted.
        XCTAssertTrue(sut.moveWidget(id: try widgetId(.reviews, in: sut), to: 0))

        sut.enterEditMode()
        sut.confirmRemoval(NowWidgetRemoval(id: try widgetId(.numbers, in: sut), kind: .numbers, source: .editMode))
        XCTAssertTrue(sut.moveWidget(id: try widgetId(.live, in: sut), to: 0))
        XCTAssertTrue(sut.addWidget(.numbers, target: nil))
        XCTAssertFalse(sut.addWidget(.numbers, target: nil), "Nothing changed: not counted")
        sut.exitEditMode()

        XCTAssertEqual(analytics.actions(of: .nowEditModeExited).last?.parameters["changes"], .int(3))

        sut.enterEditMode()
        sut.exitEditMode()
        XCTAssertEqual(analytics.actions(of: .nowEditModeExited).last?.parameters["changes"], .int(0), "Reset on entry")
    }

    // MARK: Removal

    func testTheMinusOnlyAsksAndRemovesNothing() async throws {
        let sut = await loadedSUT()
        sut.enterEditMode()
        let id = try widgetId(.attention, in: sut)

        sut.askToRemoveWidget(id: id)

        XCTAssertEqual(sut.uiState.pendingRemoval, NowWidgetRemoval(id: id, kind: .attention, source: .editMode))
        XCTAssertEqual(sut.uiState.layout.kinds, NowWidgetLayout.defaultKinds, "Removed only after Remove")
        XCTAssertTrue(analytics.actions(of: .nowWidgetRemoved).isEmpty)
    }

    func testRemoveTakesTheWidgetOffSavesAndTracksIt() async throws {
        let sut = await loadedSUT()
        sut.enterEditMode()
        sut.askToRemoveWidget(id: try widgetId(.attention, in: sut))
        let removal = try XCTUnwrap(sut.uiState.pendingRemoval)

        sut.clearPendingRemoval() // SwiftUI closes the alert before the button's action runs.
        sut.confirmRemoval(removal)

        XCTAssertNil(sut.uiState.pendingRemoval)
        XCTAssertEqual(sut.uiState.layout.kinds, [.live, .numbers, .activity, .reviews])
        XCTAssertFalse(sut.uiState.widgets.contains { $0.kind == .attention })
        await waitForStoredKinds([.live, .numbers, .activity, .reviews])
        let event = try XCTUnwrap(analytics.actions(of: .nowWidgetRemoved).first)
        XCTAssertEqual(event.parameters["kind"], .string("attention"))
        XCTAssertEqual(event.parameters["source"], .string("edit_mode"))
        XCTAssertEqual(event.parameters["screen_name"], .string("today"))
    }

    func testCancelKeepsTheWidgetAndTracksIt() async throws {
        let sut = await loadedSUT()
        sut.enterEditMode()
        sut.askToRemoveWidget(id: try widgetId(.live, in: sut))
        let removal = try XCTUnwrap(sut.uiState.pendingRemoval)

        sut.clearPendingRemoval()
        sut.cancelRemoval(removal)

        XCTAssertNil(sut.uiState.pendingRemoval)
        XCTAssertEqual(sut.uiState.layout.kinds, NowWidgetLayout.defaultKinds)
        XCTAssertTrue(analytics.actions(of: .nowWidgetRemoved).isEmpty)
        let event = try XCTUnwrap(analytics.actions(of: .nowWidgetRemoveCancelled).first)
        XCTAssertEqual(event.parameters["kind"], .string("live"))
        XCTAssertEqual(event.parameters["source"], .string("edit_mode"))
        sut.exitEditMode()
        XCTAssertEqual(analytics.actions(of: .nowEditModeExited).first?.parameters["changes"], .int(0))
    }

    func testAskingForAWidgetNotOnNowAsksNothing() async {
        let sut = await loadedSUT()

        sut.askToRemoveWidget(id: UUID())

        XCTAssertNil(sut.uiState.pendingRemoval)
    }

    func testRemovingEveryWidgetShowsTheEmptyLayoutInsteadOfTheQuietCard() async throws {
        let sut = await loadedSUT()
        XCTAssertFalse(sut.uiState.showsEmptyLayout)
        sut.enterEditMode()

        for widget in sut.uiState.layout.widgets {
            sut.confirmRemoval(NowWidgetRemoval(id: widget.id, kind: widget.kind, source: .editMode))
        }

        XCTAssertTrue(sut.uiState.layout.widgets.isEmpty)
        XCTAssertTrue(sut.uiState.showsEmptyLayout)
        XCTAssertFalse(sut.uiState.isQuiet, "One empty state at a time")
    }

    // MARK: Empty widgets (regression: an empty widget was hidden in edit mode too)

    func testEditModeShowsEveryWidgetOfTheLayoutEvenWithoutCards() async throws {
        provider.cards = [F.card("live", section: .live)]
        let sut = await loadedSUT()
        XCTAssertEqual(sut.uiState.widgets.map(\.kind), [.live], "Browsing: a widget without cards is not shown")

        sut.enterEditMode()

        XCTAssertEqual(sut.uiState.widgets.map(\.kind), NowWidgetLayout.defaultKinds,
                       "Edit mode: every widget shows, so it can be moved or removed")
        XCTAssertEqual(sut.uiState.widgets.filter(\.isEmpty).map(\.kind), [.attention, .numbers, .activity, .reviews])
        XCTAssertFalse(sut.uiState.widgets.contains { $0.isEmpty && $0.section?.canSeeAll == true }, "An empty widget has no See all")

        sut.exitEditMode()
        XCTAssertEqual(sut.uiState.widgets.map(\.kind), [.live], "Back to browsing: the rule is the old one")
    }

    func testAnEmptyWidgetCanBeMovedAndRemovedInEditMode() async throws {
        provider.cards = [F.card("live", section: .live)]
        let sut = await loadedSUT()
        sut.enterEditMode()
        let reviews = try widgetId(.reviews, in: sut)

        XCTAssertTrue(sut.moveWidget(id: reviews, by: -1))
        XCTAssertEqual(sut.uiState.widgets.map(\.kind), [.live, .attention, .numbers, .reviews, .activity])
        sut.askToRemoveWidget(id: reviews)
        sut.confirmRemoval(try XCTUnwrap(sut.uiState.pendingRemoval))

        XCTAssertEqual(sut.uiState.widgets.map(\.kind), [.live, .attention, .numbers, .activity])
    }

    func testEveryWidgetEmptyInEditModeIsNotTheQuietState() async throws {
        provider.cards = []
        let sut = await loadedSUT()
        XCTAssertTrue(sut.uiState.isQuiet)

        sut.enterEditMode()

        XCTAssertFalse(sut.uiState.isQuiet, "The empty widgets show instead")
        XCTAssertEqual(sut.uiState.widgets.count, NowWidgetLayout.defaultKinds.count)
    }

    func testWithoutAccountsTheEmptyLayoutIsNotShown() async throws {
        storage = MockPersistentStorable()
        try await storage.save(NowWidgetLayout(widgets: []), id: NowWidgetLayoutStore.storageId)
        let sut = await loadedSUT()

        XCTAssertTrue(sut.uiState.feed.showsNoAccountsCard)
        XCTAssertFalse(sut.uiState.showsEmptyLayout, "The no-accounts card comes first")
    }

    // MARK: Nothing navigates or dismisses while editing

    func testTapsOpenNothingWhileEditing() async throws {
        let sut = await loadedSUT()
        let card = try XCTUnwrap(sut.uiState.feed.section(.live)?.cards.first)
        sut.enterEditMode()

        XCTAssertEqual(sut.open(card), .none)
        XCTAssertEqual(sut.seeAll(.live), .none)
        XCTAssertEqual(sut.openHeader(.live), .none)
        XCTAssertEqual(sut.openAllApps(), .none)
        XCTAssertTrue(analytics.actions(of: .todayCardOpened).isEmpty)
        XCTAssertTrue(analytics.actions(of: .nowWidgetSeeAll).isEmpty)
        XCTAssertTrue(analytics.actions(of: .nowWidgetTap).isEmpty)
        XCTAssertTrue(analytics.actions(of: .nowAllAppsOpened).isEmpty)

        sut.exitEditMode()
        sut.open(card)
        XCTAssertEqual(analytics.actions(of: .todayCardOpened).count, 1, "Back to browsing: taps open again")
    }

    func testSwipesDismissNothingWhileEditing() async throws {
        let sut = await loadedSUT()
        let card = try XCTUnwrap(sut.uiState.feed.section(.live)?.cards.first)
        sut.enterEditMode()

        sut.dismiss(card, method: .contextMenu)

        XCTAssertNil(sut.uiState.undo)
        XCTAssertNotNil(sut.uiState.feed.section(.live)?.cards.first { $0.id == card.id })
        XCTAssertTrue(analytics.actions(of: .nowCardDismissed).isEmpty)
    }
}
