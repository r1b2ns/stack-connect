import XCTest
@testable import StackConnect

/// All activity (plan `today.md` §8, board 5): every Activity card grouped
/// by day, the host filter (only the hosts the user has), the unread marks
/// after Today's previous opening, and opening a row.
@MainActor
final class TodayActivityViewModelTests: XCTestCase {

    private typealias F = TodayFixtures

    private var storage: MockPersistentStorable!
    private var analytics: MockAnalyticsTracker!
    private var provider: StubTodayProvider!
    private let flagsOn = FeatureFlags.testing([.today: true, .githubAccounts: true, .gitlabAccounts: true])

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    override func setUp() async throws {
        storage = MockPersistentStorable()
        analytics = MockAnalyticsTracker()
        provider = StubTodayProvider()
    }

    private func makeSUT(newSince: Date? = nil) -> TodayActivityViewModel {
        TodayActivityViewModel(newSince: newSince, storage: storage, providers: [provider], analytics: analytics,
                               featureFlags: flagsOn, calendar: calendar, now: { F.now })
    }

    private func save(_ accounts: AccountModel...) async throws {
        for account in accounts {
            try await storage.save(account, id: account.id)
        }
    }

    private func card(_ id: String, section: TodaySection = .activity, provider: ProviderType = .github,
                      hoursAgo: Double, dedupeKey: String? = nil) -> TodayCard {
        TodayCard(id: id, section: section, priority: 0, date: F.now.addingTimeInterval(-hoursAgo * 3600),
                  source: TodaySource(provider: provider, accountId: provider.rawValue), dedupeKey: dedupeKey,
                  content: .metric(TodayMetric(kind: .downloads, value: 1, scope: nil, sampleCount: nil)),
                  destination: .allReviews)
    }

    // MARK: - Loading

    func testEveryActivityCardGroupedByDayNewestFirst() async throws {
        try await save(F.account("gh", provider: .github))
        // F.now is 2027-01-15T08:00:00Z.
        provider.cards = (0..<9).map { card("a\($0)", hoursAgo: Double($0) * 3) }
            + [card("live", section: .live, hoursAgo: 0), card("old", hoursAgo: 60)]
        let sut = makeSUT()

        await sut.load()

        let days = sut.uiState.days
        XCTAssertTrue(sut.uiState.hasLoaded)
        XCTAssertEqual(days.map { $0.items.map(\.id) }, [["a0", "a1", "a2"], ["a3", "a4", "a5", "a6", "a7", "a8"], ["old"]],
                       "not limited to Today's 4; other sections left out")
        XCTAssertEqual(days.first?.day, calendar.startOfDay(for: F.now))
    }

    func testAnItemInNeedsAttentionIsNotRepeated() async throws {
        try await save(F.account("gh", provider: .github))
        provider.cards = [card("failed", section: .attention, hoursAgo: 1, dedupeKey: "run.x"),
                          card("finished", hoursAgo: 1, dedupeKey: "run.x"),
                          card("other", hoursAgo: 2)]
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(sut.uiState.days.flatMap(\.items).map(\.id), ["other"])
    }

    func testEmptyWithoutActivity() async throws {
        try await save(F.account())
        let sut = makeSUT()

        await sut.load()

        XCTAssertTrue(sut.uiState.isEmpty)
        XCTAssertTrue(sut.uiState.filters.isEmpty, "no code host account, no filter")
    }

    // MARK: - Filter

    func testTheFilterOffersOnlyTheHostsTheUserHasAndNarrowsTheRows() async throws {
        try await save(F.account("asc"), F.account("gh", provider: .github), F.account("gl", provider: .gitlab))
        provider.cards = [card("gh1", provider: .github, hoursAgo: 1), card("gl1", provider: .gitlab, hoursAgo: 2),
                          card("tf", provider: .apple, hoursAgo: 3)]
        let sut = makeSUT()
        await sut.load()
        XCTAssertEqual(sut.uiState.filters, [.all, .host(.github), .host(.gitlab)], "no Azure DevOps account")

        sut.select(.host(.gitlab))

        XCTAssertEqual(sut.uiState.days.flatMap(\.items).map(\.id), ["gl1"])
        let tap = try XCTUnwrap(analytics.taps(of: .activityHostFilter).first)
        XCTAssertEqual(tap.parameters[AnalyticsParameterKey.provider], .string("gitlab"))
        XCTAssertEqual(tap.parameters[AnalyticsParameterKey.screenName], .string("today_activity"))

        sut.select(.all)
        XCTAssertEqual(sut.uiState.days.flatMap(\.items).map(\.id), ["gh1", "gl1", "tf"])
    }

    func testAHostWhoseFlagIsOffIsNotOffered() async throws {
        try await save(F.account("gh", provider: .github), F.account("az", provider: .azureDevOps))
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(sut.uiState.filters, [.all, .host(.github)])
    }

    // MARK: - New and opening

    func testItemsAfterTodaysPreviousOpeningAreNewUntilOpened() async throws {
        try await save(F.account("gh", provider: .github))
        var stored = TodayReadState(lastOpenedAt: F.now)
        stored.markSeen("seen")
        try await storage.save(stored, id: TodayReadStateStore.storageId)
        provider.cards = [card("new", hoursAgo: 1), card("seen", hoursAgo: 1), card("before", hoursAgo: 5)]
        let sut = makeSUT(newSince: F.now.addingTimeInterval(-2 * 3600))
        await sut.load()

        let marks = Dictionary(uniqueKeysWithValues: sut.uiState.days.flatMap(\.items).map { ($0.id, $0.isNew) })
        XCTAssertEqual(marks, ["new": true, "seen": false, "before": false])

        let item = try XCTUnwrap(sut.uiState.days.first?.items.first { $0.id == "new" })
        let destination = sut.open(item)

        XCTAssertEqual(destination, .allReviews)
        XCTAssertEqual(sut.uiState.days.first?.items.first { $0.id == "new" }?.isNew, false)
        let event = try XCTUnwrap(analytics.actions(of: .todayCardOpened).first)
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.screenName], .string("today_activity"))
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.provider], .string("github"))
        let saved = expectation(description: "seen saved")
        Task {
            for _ in 0..<50 {
                if let stored = try? await storage.fetch(TodayReadState.self, id: TodayReadStateStore.storageId), stored.hasSeen("new") {
                    saved.fulfill()
                    return
                }
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        await fulfillment(of: [saved], timeout: 2)
    }

    func testWithoutAPreviousOpeningNothingIsNew() async throws {
        try await save(F.account("gh", provider: .github))
        provider.cards = [card("a", hoursAgo: 1)]
        let sut = makeSUT(newSince: nil)

        await sut.load()

        XCTAssertEqual(sut.uiState.days.first?.items.first?.isNew, false)
    }

    func testDayTitles() {
        let today = Date()
        XCTAssertEqual(TodayActivityCopy.dayTitle(today), "Today")
        XCTAssertEqual(TodayActivityCopy.dayTitle(today.addingTimeInterval(-24 * 3600)), "Yesterday")
        XCTAssertFalse(TodayActivityCopy.dayTitle(today.addingTimeInterval(-5 * 24 * 3600)).isEmpty)
    }
}
