import XCTest
@testable import StackConnect

/// Every tap navigates (plan `now-tab.md` §4.2, task B4): widget headers,
/// metric tiles and cards of the five current widgets open a screen, never
/// `.none`; each new destination resolves to its `HomeRoute`; taps are
/// tracked as `now_widget_tap`.
@MainActor
final class NowWidgetNavigationTests: XCTestCase {

    private typealias F = TodayFixtures

    private var storage: MockPersistentStorable!
    private var analytics: MockAnalyticsTracker!
    private var provider: StubTodayProvider!

    override func setUp() async throws {
        storage = MockPersistentStorable()
        analytics = MockAnalyticsTracker()
        provider = StubTodayProvider()
    }

    private func makeNow() -> TodayViewModel {
        TodayViewModel(storage: storage, providers: [provider], sync: MockTodaySync(),
                       connectivity: MockConnectivityProviding(online: true), analytics: analytics,
                       now: { F.now }, syncChangeDebounce: .milliseconds(1))
    }

    // MARK: Headers

    func testEveryWidgetHeaderOpensAScreen() {
        let sut = makeNow()
        let available = NowWidgetKind.allCases.filter(\.isAvailable)
        XCTAssertEqual(Set(available), [.live, .attention, .numbers, .activity, .reviews, .releaseRadar, .betaFeedback, .realtime, .stability, .remoteConfig, .projectSpotlight, .pipelinesHealth, .pullRequests, .expirations])

        for kind in available {
            XCTAssertNotEqual(sut.openHeader(kind), .none, "\(kind) header opens nothing")
        }
        XCTAssertEqual(sut.openHeader(.live), .nowWidgetList(.live, newSince: nil))
        XCTAssertEqual(sut.openHeader(.attention), .nowWidgetList(.attention, newSince: nil))
        XCTAssertEqual(sut.openHeader(.activity), .nowWidgetList(.activity, newSince: nil))
        XCTAssertEqual(sut.openHeader(.reviews), .allReviews, "Like its See all (Q9)")
        XCTAssertEqual(sut.openHeader(.numbers), .allApps, "No per-app numbers screen yet (Q14)")
    }

    func testAHeaderTapIsTracked() throws {
        let sut = makeNow()

        sut.openHeader(.numbers)

        let event = try XCTUnwrap(analytics.actions(of: .nowWidgetTap).first)
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.widget], .string("numbers"))
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.element], .string("header"))
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.destination], .string("all_apps_and_accounts"))
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.screenName], .string("today"))
    }

    func testACardAndSeeAllTapAreTracked() async throws {
        try await storage.save(F.account(), id: "acc")
        var card = F.card("r", section: .attention)
        card.destination = .allReviews
        provider.cards = [card]
        let sut = makeNow()
        await sut.appeared()

        sut.open(try XCTUnwrap(sut.uiState.feed.section(.attention)?.cards.first))
        sut.seeAll(.attention)

        let events = analytics.actions(of: .nowWidgetTap)
        XCTAssertEqual(events.map { $0.parameters[AnalyticsParameterKey.element] }, [.string("metric"), .string("see_all")])
        XCTAssertEqual(events.first?.parameters[AnalyticsParameterKey.widget], .string("attention"))
        XCTAssertEqual(events.first?.parameters[AnalyticsParameterKey.destination], .string("all_reviews"))
        XCTAssertEqual(events.last?.parameters[AnalyticsParameterKey.destination], .string("now_widget_list"))
    }

    func testTheFullListTracksItsTapsOnItsScreen() async throws {
        try await storage.save(F.account(), id: "acc")
        var card = F.card("l", section: .live)
        card.destination = .accountsList
        provider.cards = [card]
        let list = NowWidgetListViewModel(kind: .live, newSince: nil, storage: storage, providers: [provider],
                                          analytics: analytics, now: { F.now })
        await list.load()

        list.open(try XCTUnwrap(list.uiState.items.first))

        let event = try XCTUnwrap(analytics.actions(of: .nowWidgetTap).first)
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.screenName], .string("now_widget_list"))
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.widget], .string("live"))
    }

    func testElementsAndRoutesAreFixedSnakeCaseValues() {
        let target = HomeWidgetFirebaseTarget(accountId: "fb", projectId: "p", displayName: "P")
        let destinations: [TodayDestination] = [
            .allReviews, .accountsList, .allApps, .allActivity(newSince: nil), .nowWidgetList(.live, newSince: nil),
            .analytics(target), .remoteConfig(target), .growthMetrics(target),
            .codeRepositories(accountIds: ["a"]), .codeRepositories(accountIds: ["a", "b"]),
            .testFlight(appId: "1", accountId: "a"), .project(id: UUID()),
            .codeRuns(CodeHostFixtures.repository(), accountId: "a"),
            .ratingsReviews(appId: "1", bundleId: "b", appName: "A", accountId: "a"),
            .profile(ProvisioningProfileModel(id: "p", name: "P", profileType: "IOS_APP_STORE", profileState: "ACTIVE", platform: nil,
                                              uuid: nil, bundleId: nil, createdDate: nil, expirationDate: nil), accountId: "a")
        ]
        let raws = destinations.map(\.analyticsRoute) + NowWidgetElement.allCases.map(\.rawValue)
        for raw in raws {
            XCTAssertNotNil(raw.range(of: "^[a-z][a-z_]*$", options: .regularExpression), raw)
        }
        XCTAssertEqual(TodayDestination.codeRepositories(accountIds: ["a", "b"]).analyticsRoute, "accounts_list")
    }

    // MARK: Routes

    private func routes(for destination: TodayDestination, expecting count: Int = 1) async -> [HomeRoute] {
        var routes: [HomeRoute] = []
        let coordinator = HomeCoordinator(routeHandler: { routes.append($0) })
        coordinator.open(destination, storage: storage)
        for _ in 0..<100 where routes.count < count {
            try? await Task.sleep(for: .milliseconds(10))
        }
        return routes
    }

    func testAllAppsPushesAllAppsAndAccounts() async {
        let routes = await routes(for: .allApps)
        XCTAssertEqual(routes, [.allAppsAndAccounts])
    }

    func testTheCodeNumbersOpenTheAccountsRepositoriesOrTheAccountsList() async throws {
        let account = F.account("gh", provider: .github)
        try await storage.save(account, id: account.id)

        let one = await routes(for: .codeRepositories(accountIds: ["gh"]))
        guard case .codeRepositoryList(let opened)? = one.first else { return XCTFail("Expected the repository list, got \(one)") }
        XCTAssertEqual(opened.id, "gh")

        let many = await routes(for: .codeRepositories(accountIds: ["gh", "gl"]))
        XCTAssertEqual(many, [.accountsList])
    }

    func testActiveUsersOpenGrowthMetricsOrTheAnalyticsDashboardWithoutAGrowthProject() async throws {
        let account = F.account("fb", provider: .firebase)
        try await storage.save(account, id: account.id)
        let target = HomeWidgetFirebaseTarget(accountId: "fb", projectId: "trailhead", displayName: "Trailhead")

        let fallback = await routes(for: .growthMetrics(target))
        guard case .analyticsDashboard(let project, _)? = fallback.first else { return XCTFail("Expected the dashboard, got \(fallback)") }
        XCTAssertEqual(project.projectId, "trailhead")

        let growth = GrowthProject(origin: RecordOrigin(accountId: "fb", provider: .firebase, externalId: "trailhead"),
                                   name: "Trailhead", apps: [], region: nil, details: nil)
        try await GrowthRepository(storage: storage).saveProjects([growth], scope: GrowthScope(account: account))

        let metrics = await routes(for: .growthMetrics(target))
        guard case .growthMetrics(let opened, let openedAccount)? = metrics.first else { return XCTFail("Expected Growth metrics, got \(metrics)") }
        XCTAssertEqual(opened.origin.externalId, "trailhead")
        XCTAssertEqual(openedAccount.id, "fb")
    }
}
