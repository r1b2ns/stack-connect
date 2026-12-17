import XCTest
@testable import StackConnect

/// Now's widgets group their items by account when they come from two
/// accounts or more (one header per account, first-appearance order).
@MainActor
final class NowAccountGroupingTests: XCTestCase {

    private typealias F = TodayFixtures

    private let directory = NowAccountDirectory(accounts: [
        "a": F.account("a", name: "Northwind"),
        "b": F.account("b", name: "Acme", provider: .googlePlay),
        "c": F.account("c", name: "Solo", provider: .github)
    ])

    private struct Item: Equatable {
        let id: Int
        let accountId: String?
    }

    private func sections(_ items: [Item]) -> [NowAccountSection<Item>] {
        directory.sections(items, accountId: \.accountId)
    }

    // MARK: Helper

    func testNothingToGroupGivesNoSection() {
        XCTAssertTrue(sections([]).isEmpty)
    }

    func testItemsOfOneAccountShowWithoutAHeader() {
        let items = [Item(id: 1, accountId: "a"), Item(id: 2, accountId: "a")]

        let result = sections(items)

        XCTAssertEqual(result.count, 1)
        XCTAssertNil(result[0].label, "One account: nothing to tell apart")
        XCTAssertEqual(result[0].items, items)
    }

    func testOneKnownAccountAndUnknownItemsStayUngrouped() {
        let items = [Item(id: 1, accountId: "a"), Item(id: 2, accountId: nil), Item(id: 3, accountId: "gone")]

        let result = sections(items)

        XCTAssertEqual(result.count, 1)
        XCTAssertNil(result[0].label)
        XCTAssertEqual(result[0].items, items)
    }

    func testTwoAccountsAreGroupedInFirstAppearanceOrderKeepingTheItemsOrder() {
        let items = [Item(id: 1, accountId: "b"), Item(id: 2, accountId: "a"), Item(id: 3, accountId: "b"), Item(id: 4, accountId: "a")]

        let result = sections(items)

        XCTAssertEqual(result.map(\.accountId), ["b", "a"])
        XCTAssertEqual(result.map(\.id), ["account.b", "account.a"])
        XCTAssertEqual(result[0].label, NowAccountLabel(name: "Acme", provider: .googlePlay))
        XCTAssertEqual(result[1].label, NowAccountLabel(name: "Northwind", provider: .apple))
        XCTAssertEqual(result[0].items.map(\.id), [1, 3])
        XCTAssertEqual(result[1].items.map(\.id), [2, 4])
    }

    func testUnknownAccountItemsShareOneHeaderlessSectionWhereTheFirstOfThemAppears() {
        let items = [Item(id: 1, accountId: "a"), Item(id: 2, accountId: nil), Item(id: 3, accountId: "c"),
                     Item(id: 4, accountId: "gone"), Item(id: 5, accountId: "a")]

        let result = sections(items)

        XCTAssertEqual(result.map(\.id), ["account.a", "unknown", "account.c"])
        XCTAssertNil(result[1].label)
        XCTAssertNil(result[1].accountId)
        XCTAssertEqual(result[1].items.map(\.id), [2, 4])
        XCTAssertEqual(result[0].items.map(\.id), [1, 5])
    }

    func testTheEmptyDirectoryNeverGroups() {
        let items = [Item(id: 1, accountId: "a"), Item(id: 2, accountId: "b")]

        let result = NowAccountDirectory.empty.sections(items, accountId: \.accountId)

        XCTAssertEqual(result.count, 1)
        XCTAssertNil(result[0].label, "The gallery's previews: no directory, no headers")
    }

    /// A widget caps its items first, then groups the shown ones: an account
    /// whose items are all past the cap gets no section.
    func testTheCapComesBeforeTheGrouping() {
        let rows = ["a", "a", "a", "a", "b"].enumerated().map { F.releaseRow("r\($0.offset)", accountId: $0.element) }
        let shown = Array(rows.prefix(NowWidgetLayout.listItemLimit))

        let result = directory.sections(shown, accountId: \.accountId)

        XCTAssertEqual(NowWidgetLayout.listItemLimit, 4)
        XCTAssertEqual(result.count, 1, "Only account a is shown")
        XCTAssertNil(result[0].label)
        XCTAssertEqual(result[0].items.map(\.id), shown.map(\.id))
    }

    func testOnlyTheListKindsAndTheFeedListsAreGrouped() {
        let grouped: Set<NowWidgetKind> = [.live, .attention, .activity, .reviews, .releaseRadar, .betaFeedback, .expirations,
                                           .pipelinesHealth, .pullRequests]
        for kind in NowWidgetKind.allCases {
            XCTAssertEqual(kind.groupsByAccount, grouped.contains(kind), "\(kind)")
        }
    }

    // MARK: ViewModels

    func testTheFullListGroupsItsRowsByAccount() async throws {
        let storage = MockPersistentStorable()
        try await storage.save(F.account("a", name: "Northwind"), id: "a")
        try await storage.save(F.account("b", name: "Acme"), id: "b")
        var data = NowWidgetData(connectedProviders: [.apple])
        data.releaseRadar = [F.releaseRow("1", accountId: "a"), F.releaseRow("2", accountId: "b"), F.releaseRow("3", accountId: "a")]
        let sut = NowWidgetListViewModel(kind: .releaseRadar, newSince: nil, storage: storage, providers: [],
                                         widgetDataReader: StubNowWidgetDataReader(data), analytics: MockAnalyticsTracker(),
                                         now: { F.now })

        await sut.load()

        let sections = sut.uiState.rowSections
        XCTAssertEqual(sections.map(\.label?.name), ["Northwind", "Acme"])
        XCTAssertEqual(sections.map { $0.items.map(\.id) }, [["release.1", "release.3"], ["release.2"]])
    }

    func testTheFullListGroupsItsCardsByAccountButNotTheNumbers() async throws {
        let storage = MockPersistentStorable()
        try await storage.save(F.account("a", name: "Northwind"), id: "a")
        try await storage.save(F.account("b", name: "Acme"), id: "b")
        let provider = StubTodayProvider()
        provider.cards = [F.card("l1", section: .live, minutesAgo: 1, accountId: "a"),
                          F.card("l2", section: .live, minutesAgo: 2, accountId: "b"),
                          F.card("n1", section: .numbers, accountId: "a"),
                          F.card("n2", section: .numbers, accountId: "b")]
        let live = NowWidgetListViewModel(kind: .live, newSince: nil, storage: storage, providers: [provider],
                                          analytics: MockAnalyticsTracker(), now: { F.now })
        let numbers = NowWidgetListViewModel(kind: .numbers, newSince: nil, storage: storage, providers: [provider],
                                             analytics: MockAnalyticsTracker(), now: { F.now })

        await live.load()
        await numbers.load()

        XCTAssertEqual(live.uiState.itemSections.map(\.accountId), ["a", "b"])
        XCTAssertEqual(numbers.uiState.itemSections.count, 1)
        XCTAssertNil(numbers.uiState.itemSections.first?.label, "Numbers stays one grid of totals")
    }

    func testNowBuildsTheAccountDirectoryFromTheStoredAccounts() async throws {
        let storage = MockPersistentStorable()
        try await storage.save(F.account("a", name: "Northwind"), id: "a")
        try await storage.save(F.account("b", name: "Acme", provider: .googlePlay), id: "b")
        let sut = TodayViewModel(storage: storage, providers: [StubTodayProvider()], sync: MockTodaySync(),
                                 connectivity: MockConnectivityProviding(online: true), analytics: MockAnalyticsTracker(),
                                 widgetDataReader: StubNowWidgetDataReader(NowWidgetData()), now: { F.now },
                                 syncChangeDebounce: .milliseconds(1))

        await sut.appeared()

        XCTAssertEqual(sut.uiState.accountDirectory.label(for: "a"), NowAccountLabel(name: "Northwind", provider: .apple))
        XCTAssertEqual(sut.uiState.accountDirectory.label(for: "b"), NowAccountLabel(name: "Acme", provider: .googlePlay))
        XCTAssertNil(sut.uiState.accountDirectory.label(for: nil))
    }
}
