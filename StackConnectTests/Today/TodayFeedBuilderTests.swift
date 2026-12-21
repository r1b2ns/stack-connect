import XCTest
@testable import StackConnect

/// Every assembly rule of plan `today.md` §9.
final class TodayFeedBuilderTests: XCTestCase {

    private typealias F = TodayFixtures

    // MARK: Rule 1 — section order

    func testSectionsComeInScreenOrder() {
        let cards = [
            F.card("r", section: .reviews), F.card("a", section: .activity), F.card("n", section: .numbers),
            F.card("x", section: .attention), F.card("l", section: .live)
        ]

        let feed = TodayFeedBuilder.build(F.input(cards))

        XCTAssertEqual(feed.sections.map(\.section), [.live, .attention, .numbers, .activity, .reviews])
    }

    // MARK: Rule 2 — limits

    func testEachWidgetShowsAtMostFourItemsAndKeepsTheFullList() {
        var cards: [TodayCard] = []
        for section in TodaySection.allCases {
            for index in 0..<10 { cards.append(F.card("\(section).\(index)", section: section, minutesAgo: Double(index))) }
        }

        let feed = TodayFeedBuilder.build(F.input(cards))

        for section in [TodaySection.live, .attention, .activity, .reviews] {
            XCTAssertEqual(feed.section(section)?.cards.count, 4, "\(section): the widget shows 4")
            XCTAssertEqual(feed.section(section)?.allCards.count, 10, "\(section): the builder keeps the full list")
            XCTAssertEqual(feed.section(section)?.total, 10, "\(section): See all · 10")
            XCTAssertEqual(feed.section(section)?.hiddenCount, 6)
        }
        XCTAssertEqual(feed.section(.numbers)?.cards.count, 6, "The numbers grid keeps its 6 tiles")
    }

    func testTheWidgetShowsTheFirstItemsOfTheFullListInTheSameOrder() throws {
        let cards = (0..<7).map { F.card("l\($0)", section: .live, minutesAgo: Double($0)) }

        let live = try XCTUnwrap(TodayFeedBuilder.build(F.input(cards)).section(.live))

        XCTAssertEqual(live.allCards.map(\.id), ["l0", "l1", "l2", "l3", "l4", "l5", "l6"], "Newest first")
        XCTAssertEqual(live.ids, Array(live.allCards.map(\.id).prefix(4)))
    }

    func testEveryListWidgetOffersSeeAllAndNumbersDoesNot() {
        let cards = TodaySection.allCases.flatMap { section in (0..<6).map { F.card("\(section).\($0)", section: section) } }

        let feed = TodayFeedBuilder.build(F.input(cards))

        for section in [TodaySection.live, .attention, .activity, .reviews] {
            XCTAssertEqual(feed.section(section)?.canSeeAll, true, "\(section)")
        }
        XCTAssertEqual(feed.section(.numbers)?.canSeeAll, false, "A summary widget has no See all")
    }

    func testSeeAllShowsTheTotalEvenWhenEverythingFits() {
        let feed = TodayFeedBuilder.build(F.input((0..<3).map { F.card("a\($0)", section: .activity) }))

        XCTAssertEqual(feed.section(.activity)?.canSeeAll, true)
        XCTAssertEqual(feed.section(.activity)?.total, 3)
        XCTAssertEqual(feed.section(.activity)?.hiddenCount, 0)
    }

    // MARK: Rule 3 — priority, then newest

    func testCardsSortByPriorityThenNewest() {
        let cards = [
            F.card("old-low", section: .live, priority: 1, minutesAgo: 50),
            F.card("new-low", section: .live, priority: 1, minutesAgo: 5),
            F.card("old-high", section: .live, priority: 9, minutesAgo: 500)
        ]

        let feed = TodayFeedBuilder.build(F.input(cards))

        XCTAssertEqual(feed.section(.live)?.ids, ["old-high", "new-low", "old-low"])
    }

    func testTheLimitKeepsTheMostImportantCards() {
        let cards = (0..<5).map { F.card("low\($0)", section: .attention, priority: 1) } + [F.card("top", section: .attention, priority: 99, minutesAgo: 9999)]

        let feed = TodayFeedBuilder.build(F.input(cards))

        XCTAssertEqual(feed.section(.attention)?.ids.first, "top")
    }

    // MARK: Rule 4 — empty sections

    func testEmptySectionsAreNotShown() {
        let feed = TodayFeedBuilder.build(F.input([F.card("n", section: .numbers)]))

        XCTAssertEqual(feed.sections.map(\.section), [.numbers])
        XCTAssertNil(feed.section(.live))
    }

    func testNoCardsWithAccountsIsTheQuietState() {
        let feed = TodayFeedBuilder.build(F.input([]))

        XCTAssertTrue(feed.sections.isEmpty)
        XCTAssertFalse(feed.showsNoAccountsCard)
        XCTAssertTrue(feed.isQuiet)
        XCTAssertTrue(feed.summary.isQuiet)
    }

    // MARK: Rule 6 — dedupe

    func testTheSameEventFromTwoPathsShowsOnce() {
        let cards = [
            F.card("app.path", section: .live, priority: 5, dedupeKey: "release.1"),
            F.card("project.path", section: .live, priority: 5, dedupeKey: "release.1")
        ]

        let feed = TodayFeedBuilder.build(F.input(cards))

        XCTAssertEqual(feed.section(.live)?.cards.count, 1)
    }

    func testAnAttentionItemIsNotRepeatedInActivity() {
        let cards = [
            F.card("activity.copy", section: .activity, priority: 50, dedupeKey: "build.7"),
            F.card("attention.item", section: .attention, priority: 1, dedupeKey: "build.7")
        ]

        let feed = TodayFeedBuilder.build(F.input(cards))

        XCTAssertEqual(feed.section(.attention)?.ids, ["attention.item"])
        XCTAssertNil(feed.section(.activity))
    }

    func testAnAttentionReviewIsNotRepeatedInNewReviews() {
        let cards = [
            F.card("review.new", section: .reviews, dedupeKey: "review.9"),
            F.card("review.low", section: .attention, dedupeKey: "review.9")
        ]

        let feed = TodayFeedBuilder.build(F.input(cards))

        XCTAssertEqual(feed.section(.attention)?.ids, ["review.low"])
        XCTAssertNil(feed.section(.reviews))
    }

    func testCardsWithTheSameIdShowOnce() {
        let cards = [F.card("same", section: .live), F.card("same", section: .live)]

        XCTAssertEqual(TodayFeedBuilder.build(F.input(cards)).section(.live)?.cards.count, 1)
    }

    func testCardsWithoutADedupeKeyAreNeverMerged() {
        let cards = [F.card("a", section: .live), F.card("b", section: .live)]

        XCTAssertEqual(TodayFeedBuilder.build(F.input(cards)).section(.live)?.cards.count, 2)
    }

    // MARK: Rule 7 — new and seen

    func testCardsAfterTheLastOpeningAreNew() {
        let readState = TodayReadState(lastOpenedAt: F.now.addingTimeInterval(-30 * 60))
        let cards = [F.card("after", section: .live, minutesAgo: 5), F.card("before", section: .live, minutesAgo: 60)]

        let feed = TodayFeedBuilder.build(F.input(cards, readState: readState))

        let marks = Dictionary(uniqueKeysWithValues: (feed.section(.live)?.cards ?? []).map { ($0.id, $0.isNew) })
        XCTAssertEqual(marks["after"], true)
        XCTAssertEqual(marks["before"], false)
        XCTAssertEqual(feed.summary.newCount, 1)
    }

    func testAnOpenedCardIsNoLongerNew() {
        var readState = TodayReadState(lastOpenedAt: F.now.addingTimeInterval(-30 * 60))
        readState.markSeen("after")

        let feed = TodayFeedBuilder.build(F.input([F.card("after", section: .live, minutesAgo: 5)], readState: readState))

        XCTAssertEqual(feed.section(.live)?.cards.first?.isNew, false)
    }

    func testNothingIsNewBeforeTheFirstOpening() {
        let feed = TodayFeedBuilder.build(F.input([F.card("x", section: .live, minutesAgo: 1)]))

        XCTAssertEqual(feed.section(.live)?.cards.first?.isNew, false)
    }

    func testNumbersAreNeverNew() {
        let readState = TodayReadState(lastOpenedAt: F.now.addingTimeInterval(-3600))

        let feed = TodayFeedBuilder.build(F.input([F.card("n", section: .numbers, minutesAgo: 1)], readState: readState))

        XCTAssertEqual(feed.section(.numbers)?.cards.first?.isNew, false)
    }

    // MARK: Rule 8 — no accounts

    func testNoAccountsShowsOnlyTheExplainingCard() {
        let feed = TodayFeedBuilder.build(F.input([F.card("orphan", section: .live)], accounts: []))

        XCTAssertTrue(feed.showsNoAccountsCard)
        XCTAssertTrue(feed.sections.isEmpty)
        XCTAssertFalse(feed.isQuiet)
    }

    func testNoAccountCardWaitsForTheFirstAccountsRead() {
        var input = F.input([], accounts: [])
        input.hasLoadedAccounts = false

        XCTAssertFalse(TodayFeedBuilder.build(input).showsNoAccountsCard)
    }

    // MARK: Rule 9 — failed accounts; first load

    func testAFailedAccountGetsARowAndTheRestFillsIn() {
        let failed = TodayAccountState(id: "play", name: "Play", provider: .googlePlay, status: .failed)
        let accounts = [F.readyAccount(), failed]

        let feed = TodayFeedBuilder.build(F.input([F.card("l", section: .live)], accounts: accounts))

        XCTAssertEqual(feed.failedAccounts.map(\.id), ["play"])
        XCTAssertEqual(feed.section(.live)?.ids, ["l"])
    }

    func testAnAccountLoadingForTheFirstTimeGetsASkeleton() {
        let loading = TodayAccountState(id: "new", name: "New", provider: .apple, status: .firstLoad)

        let feed = TodayFeedBuilder.build(F.input([], accounts: [loading]))

        XCTAssertEqual(feed.loadingAccounts.map(\.id), ["new"])
        XCTAssertFalse(feed.isQuiet, "Loading is not quiet")
    }

    // MARK: Rule 10 — offline

    func testOfflineShowsTheAgeOfTheStoredData() {
        let feed = TodayFeedBuilder.build(F.input([], isOffline: true, lastUpdatedAt: F.now.addingTimeInterval(-25 * 60)))

        XCTAssertEqual(feed.freshness, .updated(minutesAgo: 25))
    }

    func testOnlineShowsNoAge() {
        let feed = TodayFeedBuilder.build(F.input([], isOffline: false, lastUpdatedAt: F.now.addingTimeInterval(-25 * 60)))

        XCTAssertNil(feed.freshness)
    }

    func testOfflineWithoutAnySyncShowsNoAge() {
        XCTAssertNil(TodayFeedBuilder.build(F.input([], isOffline: true, lastUpdatedAt: nil)).freshness)
    }

    // MARK: Summary

    func testTheSummaryCountsEveryLiveAndAttentionCardBeforeLimits() {
        let cards = (0..<6).map { F.card("l\($0)", section: .live) } + [F.card("x", section: .attention)]

        let summary = TodayFeedBuilder.build(F.input(cards)).summary

        XCTAssertEqual(summary.liveCount, 6)
        XCTAssertEqual(summary.attentionCount, 1)
        XCTAssertFalse(summary.isQuiet)
    }

    // MARK: Performance

    /// Accounts with many apps and repositories: thousands of cards, some
    /// reached by two paths, built well under a frame budget's worth of
    /// seconds (the build runs off the main actor anyway).
    func testAFeedOfManyAccountsBuildsQuickly() {
        var cards: [TodayCard] = []
        var accounts: [TodayAccountState] = []
        for account in 0..<60 {
            let accountId = "acc\(account)"
            accounts.append(TodayAccountState(id: accountId, name: "Account \(account)", provider: .apple, status: .ready))
            for index in 0..<80 {
                let section = TodaySection.allCases[index % TodaySection.allCases.count]
                cards.append(F.card("\(accountId).\(index)", section: section, priority: index % 7, minutesAgo: Double(index),
                                    accountId: accountId, dedupeKey: index.isMultiple(of: 10) ? "shared.\(index)" : nil))
            }
        }
        var readState = TodayReadState(lastOpenedAt: F.now.addingTimeInterval(-3600))
        for index in stride(from: 0, to: 400, by: 3) { readState.markSeen("acc1.\(index)") }
        let input = TodayFeedBuilder.Input(cards: cards, readState: readState, accounts: accounts, isOffline: false,
                                           lastUpdatedAt: nil, now: F.now)

        let clock = ContinuousClock()
        var feed: TodayFeed?
        let elapsed = clock.measure { feed = TodayFeedBuilder.build(input) }

        XCTAssertEqual(cards.count, 4800)
        XCTAssertEqual(feed?.section(.live)?.cards.count, 4, "Still cut at the limits")
        XCTAssertLessThan(elapsed, Duration.milliseconds(500), "Built in \(elapsed)")
    }
}

/// The account states behind the skeleton and failed rows.
final class TodayAccountStateResolverTests: XCTestCase {

    private typealias F = TodayFixtures

    func testStatesFollowTheStoredMetadataAndTheRunningSync() {
        let accounts = [F.account("ok", daysAgo: 3), F.account("new", daysAgo: 2), F.account("bad", daysAgo: 1), F.account("retrying", daysAgo: 0)]
        let metadata = [
            "ok": SyncMetadata(accountId: "ok", lastSyncedAt: F.now, lastError: nil, appsSynced: 3),
            "bad": SyncMetadata(accountId: "bad", lastSyncedAt: F.now, lastError: "401", appsSynced: 0),
            "retrying": SyncMetadata(accountId: "retrying", lastSyncedAt: F.now, lastError: "timeout", appsSynced: 0)
        ]

        let states = TodayAccountStateResolver.states(accounts: accounts, metadata: metadata, inProgress: ["new", "retrying"])

        XCTAssertEqual(states.map(\.id), ["ok", "new", "bad", "retrying"], "Oldest account first")
        XCTAssertEqual(states.map(\.status), [.ready, .firstLoad, .failed, .ready])
    }

    func testAnAccountNeverSyncedAndNotSyncingIsReady() {
        let states = TodayAccountStateResolver.states(accounts: [F.account("code", provider: .github)], metadata: [:], inProgress: [])

        XCTAssertEqual(states.first?.status, .ready, "Accounts the sync doesn't cover never show a skeleton forever")
    }

    func testAnAccountThatMustSignInAgainIsSignInRequiredNotFailedNorLoading() {
        let accounts = [F.account("restored", daysAgo: 1), F.account("expired", daysAgo: 0)]
        let metadata = ["expired": SyncMetadata(accountId: "expired", lastSyncedAt: F.now, lastError: "401", appsSynced: 0)]

        let states = TodayAccountStateResolver.states(
            accounts: accounts, metadata: metadata, inProgress: ["restored"],
            signInAccountIds: ["restored", "expired"], signInRequiredIds: ["restored", "expired"]
        )

        XCTAssertEqual(states.map(\.status), [.signInRequired, .signInRequired])
        let feed = TodayFeedBuilder.build(.init(cards: [], readState: TodayReadState(), accounts: states, now: F.now))
        XCTAssertEqual(feed.signInAccounts.map(\.id), ["restored", "expired"])
        XCTAssertTrue(feed.failedAccounts.isEmpty)
        XCTAssertTrue(feed.loadingAccounts.isEmpty)
    }
}

/// `TodayReadState` and its store.
final class TodayReadStateTests: XCTestCase {

    func testMarkSeenKeepsEachIdOnceAndTheNewestLast() {
        var state = TodayReadState()
        state.markSeen("a")
        state.markSeen("b")
        state.markSeen("a")

        XCTAssertTrue(state.hasSeen("a"))
        XCTAssertTrue(state.hasSeen("b"))
        XCTAssertFalse(state.hasSeen("c"))
        XCTAssertEqual(state.seenCardIds, ["b", "a"])
    }

    func testTheOldestSeenIdsAreDroppedPastTheCap() {
        var state = TodayReadState()
        for index in 0..<(TodayReadState.seenCardIdsCap + 3) { state.markSeen("card\(index)") }

        XCTAssertEqual(state.seenCardIds.count, TodayReadState.seenCardIdsCap)
        XCTAssertFalse(state.hasSeen("card0"))
        XCTAssertFalse(state.hasSeen("card2"))
        XCTAssertTrue(state.hasSeen("card3"))
    }

    func testTheStoreSavesUnderTodayReadState() async throws {
        let storage = MockPersistentStorable()
        let store = TodayReadStateStore(storage: storage)
        var state = TodayReadState(lastOpenedAt: TodayFixtures.now)
        state.markSeen("x")

        await store.save(state)

        let stored = try await storage.fetch(TodayReadState.self, id: "today.readState")
        XCTAssertEqual(stored, state)
        let loaded = await store.load()
        XCTAssertEqual(loaded, state)
    }

    func testAMissingStateLoadsEmpty() async {
        let loaded = await TodayReadStateStore(storage: MockPersistentStorable()).load()

        XCTAssertEqual(loaded, .empty)
    }
}
