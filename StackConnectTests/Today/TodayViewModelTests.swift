import Combine
import XCTest
@testable import StackConnect

/// `TodayViewModel`: stored data → feed, read state, sync, analytics.
@MainActor
final class TodayViewModelTests: XCTestCase {

    private typealias F = TodayFixtures

    private var storage: MockPersistentStorable!
    private var sync: MockTodaySync!
    private var analytics: MockAnalyticsTracker!
    private var provider: StubTodayProvider!

    override func setUp() async throws {
        storage = MockPersistentStorable()
        sync = MockTodaySync()
        analytics = MockAnalyticsTracker()
        provider = StubTodayProvider()
    }

    private func makeSUT(online: Bool = true, now: Date = F.now, debounce: DispatchQueue.SchedulerTimeType.Stride = .milliseconds(1)) -> TodayViewModel {
        TodayViewModel(
            storage: storage,
            providers: [provider],
            sync: sync,
            connectivity: MockConnectivityProviding(online: online),
            analytics: analytics,
            now: { now },
            syncChangeDebounce: debounce
        )
    }

    private func saveAccount(_ account: AccountModel) async throws {
        try await storage.save(account, id: account.id)
    }

    // MARK: - Loading

    func testNoAccountShowsTheExplainingCard() async {
        let sut = makeSUT()

        await sut.appeared()

        XCTAssertTrue(sut.uiState.hasLoaded)
        XCTAssertTrue(sut.uiState.feed.showsNoAccountsCard)
    }

    func testTheProvidersCardsBuildTheFeed() async throws {
        try await saveAccount(F.account())
        provider.cards = [F.card("l", section: .live), F.card("n", section: .numbers)]
        let sut = makeSUT()

        await sut.appeared()

        XCTAssertEqual(sut.uiState.feed.sections.map(\.section), [.live, .numbers])
        XCTAssertEqual(provider.lastContext?.accounts.keys.sorted(), ["acc"])
        XCTAssertEqual(provider.lastContext?.now, F.now)
    }

    func testAFailedAccountGetsItsRow() async throws {
        try await saveAccount(F.account())
        try await storage.save(SyncMetadata(accountId: "acc", lastSyncedAt: F.now, lastError: "401", appsSynced: 0), id: "sync.account.acc")
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(sut.uiState.feed.failedAccounts.map(\.id), ["acc"])
    }

    func testAnAccountSyncingForTheFirstTimeShowsASkeleton() async throws {
        try await saveAccount(F.account())
        sync.state.isSyncing = true
        sync.state.accountsInProgress = ["acc"]
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(sut.uiState.feed.loadingAccounts.map(\.id), ["acc"])
    }

    func testOfflineShowsTheAgeOfTheLastSync() async throws {
        try await saveAccount(F.account())
        try await storage.save(SyncMetadata(accountId: "acc", lastSyncedAt: F.now.addingTimeInterval(-600), lastError: nil, appsSynced: 2), id: "sync.account.acc")
        let sut = makeSUT(online: false)

        await sut.load()

        XCTAssertEqual(sut.uiState.feed.freshness, .updated(minutesAgo: 10))
    }

    func testAFinishedSyncReloadsTheFeed() async throws {
        try await saveAccount(F.account())
        let sut = makeSUT()
        await sut.load()
        XCTAssertTrue(sut.uiState.feed.isQuiet)

        provider.cards = [F.card("l", section: .live)]
        sync.state.lastSyncedAt = F.now

        let reloaded = expectation(description: "reloaded")
        let cancellable = sut.$uiState
            .first { $0.feed.section(.live) != nil }
            .sink { _ in reloaded.fulfill() }
        await fulfillment(of: [reloaded], timeout: 2)
        cancellable.cancel()
    }

    // MARK: - Read state

    func testAppearingRecordsTheOpeningAndKeepsTheBaselineForNewMarks() async throws {
        try await saveAccount(F.account())
        let previous = F.now.addingTimeInterval(-3600)
        try await storage.save(TodayReadState(lastOpenedAt: previous), id: TodayReadStateStore.storageId)
        provider.cards = [F.card("fresh", section: .live, minutesAgo: 5)]
        let sut = makeSUT()

        await sut.appeared()

        XCTAssertEqual(sut.uiState.feed.section(.live)?.cards.first?.isNew, true, "New since the previous opening")
        let stored = try await storage.fetch(TodayReadState.self, id: TodayReadStateStore.storageId)
        XCTAssertEqual(stored?.lastOpenedAt, F.now, "The opening is saved")
    }

    func testOpeningACardMarksItSeenAndTracksIt() async throws {
        try await saveAccount(F.account())
        try await storage.save(TodayReadState(lastOpenedAt: F.now.addingTimeInterval(-3600)), id: TodayReadStateStore.storageId)
        provider.cards = [F.card("fresh", section: .attention, minutesAgo: 5, provider: .googlePlay)]
        let sut = makeSUT()
        await sut.appeared()
        let item = try XCTUnwrap(sut.uiState.feed.section(.attention)?.cards.first)

        let destination = sut.open(item)

        XCTAssertEqual(destination, .none)
        XCTAssertEqual(sut.uiState.feed.section(.attention)?.cards.first?.isNew, false)
        let event = try XCTUnwrap(analytics.actions(of: .todayCardOpened).first)
        XCTAssertEqual(event.parameters["screen_name"], .string("today"))
        XCTAssertEqual(event.parameters["kind"], .string("metric_downloads"))
        XCTAssertEqual(event.parameters["section"], .string("attention"))
        XCTAssertEqual(event.parameters["provider"], .string("googlePlay"))

        let saved = expectation(description: "seen id saved")
        Task {
            for _ in 0..<50 {
                if let stored = try? await storage.fetch(TodayReadState.self, id: TodayReadStateStore.storageId), stored.hasSeen("fresh") {
                    saved.fulfill()
                    return
                }
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        await fulfillment(of: [saved], timeout: 2)
    }

    func testComingBackReReadsTheCardsOpenedElsewhereAndKeepsTheOpening() async throws {
        try await saveAccount(F.account())
        let previous = F.now.addingTimeInterval(-3600)
        try await storage.save(TodayReadState(lastOpenedAt: previous), id: TodayReadStateStore.storageId)
        provider.cards = [F.card("fresh", section: .activity, minutesAgo: 5), F.card("other", section: .activity, minutesAgo: 6)]
        let sut = makeSUT()
        await sut.appeared()
        XCTAssertEqual(sut.uiState.feed.section(.activity)?.cards.map(\.isNew), [true, true])

        // All activity (or any pushed screen) opened "fresh" and saved it.
        var stored = await TodayReadStateStore(storage: storage).load()
        stored.markSeen("fresh")
        await TodayReadStateStore(storage: storage).save(stored)
        await sut.reappeared()

        let cards = try XCTUnwrap(sut.uiState.feed.section(.activity)?.cards)
        XCTAssertEqual(cards.first { $0.id == "fresh" }?.isNew, false, "Opened in All activity: no longer new")
        XCTAssertEqual(cards.first { $0.id == "other" }?.isNew, true, "The opening is kept: the rest stays new")
        XCTAssertEqual(sut.uiState.newSince, previous)
        let saved = try await storage.fetch(TodayReadState.self, id: TodayReadStateStore.storageId)
        XCTAssertEqual(saved?.lastOpenedAt, F.now, "Coming back is not a new opening")
    }

    // MARK: - Performance

    func testOverlappingLoadsShareOneBuildAndOneMoreWithTheNewestData() async throws {
        try await saveAccount(F.account())
        provider.delay = .milliseconds(100)
        let sut = makeSUT()

        let first = Task { await sut.load() }
        while provider.callCount == 0 { await Task.yield() }
        // Five more while the first build reads the providers.
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<5 {
                group.addTask { await sut.load() }
            }
        }
        await first.value

        XCTAssertEqual(sut.buildCount, 2, "One build in flight, then one more for every call that arrived meanwhile")
        XCTAssertEqual(provider.callCount, 2)
    }

    func testABurstOfSyncChangesRebuildsTheFeedOnce() async throws {
        try await saveAccount(F.account())
        let sut = makeSUT(debounce: .milliseconds(150))
        await sut.load()
        XCTAssertEqual(sut.buildCount, 1)

        // Many accounts starting and finishing one after the other.
        sync.state.isSyncing = true
        for index in 0..<8 {
            sync.state.accountsInProgress = Set((0...index).map { "acc\($0)" })
        }
        sync.state.accountsInProgress = []
        sync.state.isSyncing = false
        sync.state.lastSyncedAt = F.now

        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(sut.buildCount, 2, "One rebuild for the whole burst")
    }

    // MARK: - See all

    func testSeeAllOpensTheWidgetsFullListWithTheNewMarkAndTracksTheTotal() async throws {
        try await saveAccount(F.account())
        let previous = F.now.addingTimeInterval(-3600)
        try await storage.save(TodayReadState(lastOpenedAt: previous), id: TodayReadStateStore.storageId)
        provider.cards = (0..<7).map { F.card("a\($0)", section: .activity) }
        let sut = makeSUT()
        await sut.appeared()
        XCTAssertEqual(sut.uiState.feed.section(.activity)?.cards.count, 4, "The widget shows 4")
        XCTAssertEqual(sut.uiState.feed.section(.activity)?.total, 7)

        let destination = sut.seeAll(.activity)

        XCTAssertEqual(destination, .nowWidgetList(.activity, newSince: previous), "what is new there is what Now marks new")
        XCTAssertEqual(sut.uiState.feed.section(.activity)?.cards.count, 4, "Now itself stays cut")
        let event = try XCTUnwrap(analytics.actions(of: .nowWidgetSeeAll).first)
        XCTAssertEqual(event.parameters["kind"], .string("activity"))
        XCTAssertEqual(event.parameters["total"], .string("5-20"))
        XCTAssertEqual(event.parameters["screen_name"], .string("today"))
    }

    func testNewReviewsSeeAllKeepsOpeningAllReviews() async throws {
        try await saveAccount(F.account())
        provider.cards = (0..<2).map { F.card("r\($0)", section: .reviews) }
        let sut = makeSUT()
        await sut.appeared()

        XCTAssertEqual(sut.seeAll(.reviews), .allReviews, "Q9 default")
        XCTAssertEqual(analytics.actions(of: .nowWidgetSeeAll).first?.parameters["total"], .string("1-4"))
    }

    func testTheTotalBuckets() {
        XCTAssertEqual([1, 4, 5, 20, 21, 500].map { NowWidgetTotalBucket(total: $0).rawValue },
                       ["1-4", "1-4", "5-20", "5-20", "21+", "21+"])
    }

    func testTheFullListDestinationPushesItsRoute() {
        var routes: [HomeRoute] = []
        let coordinator = HomeCoordinator(routeHandler: { routes.append($0) })

        coordinator.open(.nowWidgetList(.live, newSince: F.now), storage: nil)

        XCTAssertEqual(routes, [.nowWidgetList(kind: .live, newSince: F.now)])
    }

    // MARK: - Widget layout

    private func storedLayout() async -> NowWidgetLayout? {
        try? await storage.fetch(NowWidgetLayout.self, id: NowWidgetLayoutStore.storageId)
    }

    /// Waits for the layout save that follows a change (saved off the call).
    private func waitForStoredLayout(_ kinds: [NowWidgetKind], file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<100 {
            if await storedLayout()?.kinds == kinds { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Stored layout is \(String(describing: await storedLayout()?.kinds)), expected \(kinds)", file: file, line: line)
    }

    func testWithoutAStoredLayoutTheWidgetsFollowTheDefaultOrder() async throws {
        try await saveAccount(F.account())
        provider.cards = TodaySection.allCases.map { F.card("\($0)", section: $0) }
        let sut = makeSUT()

        await sut.appeared()

        XCTAssertEqual(sut.uiState.widgets.map(\.kind), [.live, .attention, .numbers, .activity, .reviews])
    }

    func testTheWidgetsFollowTheStoredLayoutAndARemovedKindIsNotRendered() async throws {
        try await saveAccount(F.account())
        try await storage.save(NowWidgetLayout(widgets: [NowWidgetConfiguration(kind: .reviews), NowWidgetConfiguration(kind: .live)]),
                               id: NowWidgetLayoutStore.storageId)
        provider.cards = [F.card("l", section: .live), F.card("n", section: .numbers), F.card("r", section: .reviews)]
        let sut = makeSUT()

        await sut.appeared()

        XCTAssertEqual(sut.uiState.widgets.map(\.kind), [.reviews, .live], "Live is not pinned; Numbers was removed")
        XCTAssertNotNil(sut.uiState.feed.section(.numbers), "The feed still builds it")
    }

    func testAWidgetWithoutCardsIsNotShownAndNothingLeftIsQuiet() async throws {
        try await saveAccount(F.account())
        try await storage.save(NowWidgetLayout(widgets: [NowWidgetConfiguration(kind: .attention)]), id: NowWidgetLayoutStore.storageId)
        provider.cards = [F.card("l", section: .live)]
        let sut = makeSUT()

        await sut.appeared()

        XCTAssertTrue(sut.uiState.widgets.isEmpty)
        XCTAssertTrue(sut.uiState.isQuiet)
    }

    func testAddRemoveAndMoveChangeTheLayoutAndSaveIt() async throws {
        try await saveAccount(F.account())
        let sut = makeSUT()
        await sut.appeared()
        let live = try XCTUnwrap(sut.uiState.layout.widgets.first)

        XCTAssertTrue(sut.removeWidget(id: live.id))
        XCTAssertEqual(sut.uiState.layout.kinds, [.attention, .numbers, .activity, .reviews])
        await waitForStoredLayout([.attention, .numbers, .activity, .reviews])

        XCTAssertTrue(sut.addWidget(.live, target: nil))
        XCTAssertEqual(sut.uiState.layout.kinds, [.attention, .numbers, .activity, .reviews, .live])
        await waitForStoredLayout([.attention, .numbers, .activity, .reviews, .live])

        let added = try XCTUnwrap(sut.uiState.layout.widgets.last)
        XCTAssertTrue(sut.moveWidget(id: added.id, to: 0))
        XCTAssertEqual(sut.uiState.layout.kinds, [.live, .attention, .numbers, .activity, .reviews])
        await waitForStoredLayout([.live, .attention, .numbers, .activity, .reviews])
    }

    func testAddingADuplicateChangesNothing() async throws {
        let sut = makeSUT()
        await sut.appeared()

        XCTAssertFalse(sut.addWidget(.live, target: nil), "Already on Now")
        XCTAssertEqual(sut.uiState.layout.kinds, NowWidgetLayout.defaultKinds)
    }

    /// The layout can't change before the stored one is read: an edit on
    /// the default would overwrite the user's stored layout.
    func testNoChangeIsAcceptedBeforeTheStoredLayoutIsRead() async throws {
        let sut = makeSUT()
        let first = try XCTUnwrap(sut.uiState.layout.widgets.first)
        XCTAssertFalse(sut.removeWidget(id: first.id))

        await sut.load()

        XCTAssertEqual(sut.uiState.layout.kinds, NowWidgetLayout.defaultKinds)
        XCTAssertTrue(sut.removeWidget(id: try XCTUnwrap(sut.uiState.layout.widgets.first).id))
    }

    // MARK: - All apps and accounts

    func testAllAppsOpensTheAccountsListAndTracksIt() {
        let sut = makeSUT()

        let destination = sut.openAllApps()

        XCTAssertEqual(destination, .accountsList, "The same screen as Settings › Accounts")
        let event = try? XCTUnwrap(analytics.actions(of: .nowAllAppsOpened).first)
        XCTAssertEqual(event?.parameters["screen_name"], .string("today"))
        XCTAssertEqual(analytics.actions(of: .nowAllAppsOpened).count, 1)
    }

    func testTheAccountsListDestinationPushesTheAccountsListRoute() {
        var routes: [HomeRoute] = []
        let coordinator = HomeCoordinator(routeHandler: { routes.append($0) })

        coordinator.open(.accountsList, storage: nil)

        XCTAssertEqual(routes, [.accountsList])
    }

    // MARK: - Sync

    func testPullToRefreshRunsAManualSyncAndTracksIt() async throws {
        try await saveAccount(F.account())
        let sut = makeSUT()

        await sut.refresh()

        XCTAssertEqual(sync.triggers, [.manual])
        XCTAssertEqual(sync.screens, [.today])
        XCTAssertEqual(analytics.actions(of: .refresh).first?.parameters["screen_name"], .string("today"))
        XCTAssertFalse(sut.uiState.isRefreshing)
    }

    func testTryAgainRunsAManualSync() {
        let sut = makeSUT()

        sut.retry()

        XCTAssertEqual(sync.triggers, [.manual])
    }
}

// MARK: - Test doubles

@MainActor
final class MockTodaySync: TodaySyncControlling {
    @Published var state = SyncState()
    private(set) var triggers: [SyncTrigger?] = []
    private(set) var screens: [AnalyticsScreen?] = []

    var syncState: SyncState { state }
    var syncStatePublisher: AnyPublisher<SyncState, Never> { $state.eraseToAnyPublisher() }

    func syncAll(mode: SyncMode, trigger: SyncTrigger?, screen: AnalyticsScreen?) -> Task<Void, Never> {
        triggers.append(trigger)
        screens.append(screen)
        return Task {}
    }
}

@MainActor
final class StubTodayProvider: TodayCardProviding {
    var cards: [TodayCard] = []
    /// How long each call takes (a slow provider).
    var delay: Duration?
    private(set) var lastContext: TodayContext?
    private(set) var callCount = 0

    func cards(context: TodayContext) async -> [TodayCard] {
        lastContext = context
        callCount += 1
        if let delay { try? await Task.sleep(for: delay) }
        return cards
    }
}
