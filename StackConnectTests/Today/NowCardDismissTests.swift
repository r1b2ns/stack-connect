import XCTest
@testable import StackConnect

/// Swipe to dismiss (plan `now-tab.md` §3.3, task B3): the view models write
/// the id, track `now_card_dismissed`, show the Undo toast; Undo restores
/// the card.
@MainActor
final class NowCardDismissTests: XCTestCase {

    private typealias F = TodayFixtures

    private var storage: MockPersistentStorable!
    private var analytics: MockAnalyticsTracker!
    private var provider: StubTodayProvider!

    override func setUp() async throws {
        storage = MockPersistentStorable()
        analytics = MockAnalyticsTracker()
        provider = StubTodayProvider()
        try await storage.save(F.account(), id: "acc")
        provider.cards = (0..<5).map { F.card("l\($0)", section: .live, minutesAgo: Double($0 + 1)) }
            + [F.card("att", section: .attention, provider: .github), F.card("act", section: .activity)]
    }

    private func makeNow() -> TodayViewModel {
        TodayViewModel(storage: storage, providers: [provider], sync: MockTodaySync(),
                       connectivity: MockConnectivityProviding(online: true), analytics: analytics,
                       now: { F.now }, syncChangeDebounce: .milliseconds(1))
    }

    private func makeList(_ kind: NowWidgetKind) -> NowWidgetListViewModel {
        NowWidgetListViewModel(kind: kind, newSince: nil, storage: storage, providers: [provider],
                               analytics: analytics, now: { F.now })
    }

    private func storedDismissed() async -> [String] {
        await TodayReadStateStore(storage: storage).load().dismissedCardIds
    }

    private func card(_ id: String, in sut: TodayViewModel) throws -> TodayFeedCard {
        try XCTUnwrap(sut.uiState.feed.sections.flatMap(\.allCards).first { $0.id == id })
    }

    // MARK: Now

    func testDismissingOnNowWritesTheIdTracksTheEventAndOffersUndo() async throws {
        let sut = makeNow()
        await sut.appeared()

        sut.dismiss(try card("att", in: sut), method: .contextMenu)
        await sut.pendingReadStateWrite?.value

        XCTAssertNil(sut.uiState.feed.section(.attention), "The card left Now")
        XCTAssertEqual(sut.uiState.undo?.cardId, "att")
        let stored = await storedDismissed()
        XCTAssertEqual(stored, ["att"])
        let event = try XCTUnwrap(analytics.actions(of: .nowCardDismissed).first)
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.widget], .string("attention"))
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.kind], .string("metric_downloads"))
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.provider], .string("github"))
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.method], .string("context_menu"))
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.screenName], .string("today"))
    }

    func testTheFifthLiveCardMovesUpAfterADismissal() async throws {
        let sut = makeNow()
        await sut.appeared()
        XCTAssertEqual(sut.uiState.feed.section(.live)?.ids, ["l0", "l1", "l2", "l3"])

        sut.dismiss(try card("l1", in: sut), method: .contextMenu)

        XCTAssertEqual(sut.uiState.feed.section(.live)?.ids, ["l0", "l2", "l3", "l4"])
    }

    func testUndoRestoresTheCardAndTheStoredIds() async throws {
        let sut = makeNow()
        await sut.appeared()
        sut.dismiss(try card("l0", in: sut), method: .voiceover)

        sut.undoDismiss()
        await sut.pendingReadStateWrite?.value

        XCTAssertNil(sut.uiState.undo)
        XCTAssertEqual(sut.uiState.feed.section(.live)?.ids.first, "l0")
        let stored = await storedDismissed()
        XCTAssertEqual(stored, [], "Undo removed the id")
    }

    func testTheToastExpiresOnlyForItsOwnDismissal() async throws {
        let sut = makeNow()
        await sut.appeared()
        sut.dismiss(try card("l0", in: sut), method: .contextMenu)
        let first = try XCTUnwrap(sut.uiState.undo)
        sut.dismiss(try card("l1", in: sut), method: .contextMenu)

        sut.expireUndo(first)
        XCTAssertEqual(sut.uiState.undo?.cardId, "l1", "A later dismissal keeps its toast")

        sut.expireUndo(try XCTUnwrap(sut.uiState.undo))
        XCTAssertNil(sut.uiState.undo)
    }

    func testOnlyLiveAndNeedsAttentionCardsCanBeDismissed() async throws {
        let sut = makeNow()
        await sut.appeared()

        sut.dismiss(try card("act", in: sut), method: .contextMenu)

        XCTAssertEqual(sut.uiState.feed.section(.activity)?.ids, ["act"])
        XCTAssertNil(sut.uiState.undo)
        XCTAssertTrue(analytics.actions(of: .nowCardDismissed).isEmpty)
    }

    // MARK: Full list

    func testDismissingOnTheFullListWritesTheIdAndNowDropsItToo() async throws {
        let list = makeList(.live)
        await list.load()
        XCTAssertTrue(list.uiState.isDismissible)

        let item = try XCTUnwrap(list.uiState.items.first { $0.id == "l4" })
        list.dismiss(item, method: .swipe)
        await list.pendingReadStateWrite?.value

        XCTAssertFalse(list.uiState.items.contains { $0.id == "l4" })
        XCTAssertEqual(list.uiState.undo?.cardId, "l4")
        let event = try XCTUnwrap(analytics.actions(of: .nowCardDismissed).first)
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.screenName], .string("now_widget_list"))
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.widget], .string("live"))

        let now = makeNow()
        await now.appeared()
        XCTAssertFalse(now.uiState.feed.section(.live)?.allCards.contains { $0.id == "l4" } ?? true)
    }

    func testUndoOnTheFullListRestoresTheItem() async throws {
        let list = makeList(.attention)
        await list.load()
        list.dismiss(try XCTUnwrap(list.uiState.items.first), method: .swipe)
        XCTAssertTrue(list.uiState.isEmpty)

        list.undoDismiss()
        await list.pendingReadStateWrite?.value

        XCTAssertEqual(list.uiState.items.map(\.id), ["att"])
        let stored = await storedDismissed()
        XCTAssertEqual(stored, [])
    }

    func testTheActivityListHasNoSwipeHelp() {
        XCTAssertFalse(makeList(.activity).uiState.isDismissible)
    }
}
