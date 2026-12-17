import XCTest
@testable import StackConnect

/// Dismissed cards (plan `now-tab.md` §3.1, task B2): stored in
/// `TodayReadState.dismissedCardIds`, filtered by the builder before the
/// 4-item cap, shared by Now and the full lists.
@MainActor
final class TodayDismissedCardsTests: XCTestCase {

    private typealias F = TodayFixtures

    private func feed(_ cards: [TodayCard], dismissed: [String]) -> TodayFeed {
        TodayFeedBuilder.build(F.input(cards, readState: TodayReadState(dismissedCardIds: dismissed)))
    }

    private func live(_ count: Int) -> [TodayCard] {
        (0..<count).map { F.card("l\($0)", section: .live, minutesAgo: Double($0 + 1)) }
    }

    // MARK: Builder

    func testADismissedCardNeverReturns() {
        let feed = feed(live(3), dismissed: ["l1"])

        XCTAssertEqual(feed.section(.live)?.ids, ["l0", "l2"])
        XCTAssertFalse(feed.section(.live)?.allCards.map(\.id).contains("l1") ?? true, "Not in the full list either")
        XCTAssertEqual(feed.summary.liveCount, 2, "Not counted")
    }

    func testTheFifthCardMovesUpWhenOneOfTheFirstFourIsDismissed() {
        let feed = feed(live(6), dismissed: ["l0"])

        let section = feed.section(.live)
        XCTAssertEqual(section?.ids, ["l1", "l2", "l3", "l4"], "Filtered before the 4-item cap")
        XCTAssertEqual(section?.total, 5)
    }

    func testANewEventOfTheSameObjectShows() {
        let rejected = F.card("today.asc.app.1.2.0.rejected", section: .attention)
        let feed = feed([rejected], dismissed: ["today.asc.app.1.2.0.inReview"])

        XCTAssertEqual(feed.section(.attention)?.ids, [rejected.id], "A new state has a new id")
    }

    func testDismissingEveryCardOfAWidgetEmptiesIt() {
        let feed = feed(live(2), dismissed: ["l0", "l1"])

        XCTAssertNil(feed.section(.live))
    }

    // MARK: Read state

    func testAStateSavedBeforeDismissingExistedStillLoads() throws {
        let old = #"{"lastOpenedAt": 800000000, "seenCardIds": ["a", "b"]}"#
        let state = try JSONDecoder().decode(TodayReadState.self, from: Data(old.utf8))

        XCTAssertEqual(state.lastOpenedAt, Date(timeIntervalSinceReferenceDate: 800_000_000))
        XCTAssertEqual(state.seenCardIds, ["a", "b"])
        XCTAssertEqual(state.dismissedCardIds, [])
    }

    func testDismissedIdsRoundTrip() throws {
        var state = TodayReadState(lastOpenedAt: F.now, seenCardIds: ["a"])
        state.dismiss("x")
        state.dismiss("y")

        let decoded = try JSONDecoder().decode(TodayReadState.self, from: JSONEncoder().encode(state))

        XCTAssertEqual(decoded, state)
        XCTAssertEqual(decoded.dismissedCardIds, ["x", "y"])
    }

    func testTheCapDropsTheOldestDismissedIds() {
        var state = TodayReadState()
        for index in 0..<(TodayReadState.dismissedCardIdsCap + 5) {
            state.dismiss("d\(index)")
        }

        XCTAssertEqual(state.dismissedCardIds.count, TodayReadState.dismissedCardIdsCap)
        XCTAssertEqual(state.dismissedCardIds.first, "d5", "The 5 oldest dropped")
        XCTAssertEqual(state.dismissedCardIds.last, "d\(TodayReadState.dismissedCardIdsCap + 4)")
        XCTAssertFalse(state.isDismissed("d0"))
    }

    func testUndismissShowsTheCardAgain() {
        var state = TodayReadState(dismissedCardIds: ["a", "b"])
        state.undismiss("a")

        XCTAssertEqual(state.dismissedCardIds, ["b"])
    }

    // MARK: Now and the full list share it

    func testNowAndTheFullListShareTheDismissedIds() async throws {
        let storage = MockPersistentStorable()
        let provider = StubTodayProvider()
        try await storage.save(F.account(), id: "acc")
        provider.cards = live(5)
        try await storage.save(TodayReadState(dismissedCardIds: ["l2"]), id: TodayReadStateStore.storageId)

        let now = TodayViewModel(storage: storage, providers: [provider], sync: MockTodaySync(),
                                 connectivity: MockConnectivityProviding(online: true), analytics: MockAnalyticsTracker(),
                                 now: { F.now }, syncChangeDebounce: .milliseconds(1))
        await now.appeared()
        XCTAssertEqual(now.uiState.feed.section(.live)?.ids, ["l0", "l1", "l3", "l4"])

        let list = NowWidgetListViewModel(kind: .live, newSince: nil, storage: storage, providers: [provider],
                                          analytics: MockAnalyticsTracker(), now: { F.now })
        await list.load()
        XCTAssertEqual(list.uiState.items.map(\.id), ["l0", "l1", "l3", "l4"])

        // Dismissed elsewhere (the full list), Now drops it when it comes back.
        var stored = await TodayReadStateStore(storage: storage).load()
        stored.dismiss("l0")
        await TodayReadStateStore(storage: storage).save(stored)
        await now.reappeared()
        XCTAssertEqual(now.uiState.feed.section(.live)?.ids, ["l1", "l3", "l4"])
    }
}
