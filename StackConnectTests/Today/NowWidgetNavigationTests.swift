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
        XCTAssertEqual(Set(available), Set(NowWidgetKind.allCases))

        for kind in available {
            XCTAssertNotEqual(sut.openHeader(kind), .none, "\(kind) header opens nothing")
        }
        XCTAssertEqual(sut.openHeader(.live), .nowWidgetList(.live, newSince: nil))
        XCTAssertEqual(sut.openHeader(.attention), .nowWidgetList(.attention, newSince: nil))
        XCTAssertEqual(sut.openHeader(.activity), .nowWidgetList(.activity, newSince: nil))
        XCTAssertEqual(sut.openHeader(.reviews), .allReviews, "Like its See all (Q9)")
        XCTAssertEqual(sut.openHeader(.numbers), .allApps, "No per-app numbers screen yet (Q14)")
    }

    /// Every element of every widget: a sample of each Phase D kind's content
    /// (rows, summary numbers, headers) opens a screen, never `.none`. The
    /// five section kinds' cards are walked by the providers' tests.
    func testEveryElementOfEveryWidgetOpensAScreen() throws {
        let data = Self.sampleData()
        for kind in NowWidgetKind.allCases where kind.section == nil {
            let body = try XCTUnwrap(data.body(for: NowWidgetConfiguration(kind: kind)), "\(kind) has no sample")
            XCTAssertFalse(body.isEmpty, "\(kind)'s sample is empty")
            for row in body.rows {
                XCTAssertNotEqual(row.destination, .none, "\(kind) row \(row.id) opens nothing")
            }
            if body.rows.isEmpty {
                // A summary: its title, number and rows open its main screen.
                XCTAssertNotNil(body.mainDestination, "\(kind)'s title and number open nothing")
            }
            if let main = body.mainDestination {
                XCTAssertNotEqual(main, .none, "\(kind)")
            }
        }
    }

    /// One sample of every Phase D kind's content.
    static func sampleData() -> NowWidgetData {
        let repository = CodeHostFixtures.repository(.github, path: "acme/orbit")
        var run = CodeHostFixtures.run(.failed)
        run.startedAt = F.now.addingTimeInterval(-600)
        run.finishedAt = F.now.addingTimeInterval(-300)
        let codeHost = NowCodeHostData(snapshots: [CodeHostRepositorySnapshot(
            accountId: "gh", repository: repository, runs: [run], pullRequests: [CodeHostFixtures.pull(1)], tags: [],
            tagsFirstSeenAt: [:], fetchedAt: F.now)])
        let profile = ProvisioningProfileModel(id: "p", name: "P", profileType: "IOS_APP_STORE", profileState: "ACTIVE", platform: "IOS",
                                               uuid: nil, bundleId: nil, createdDate: nil, expirationDate: F.now.addingTimeInterval(86_400))
        let signing = AppleSigningAssetsSnapshot(accountId: "acc", certificates: [], profiles: [profile], fetchedAt: F.now, attemptedAt: F.now)
        let app = AppModel(id: "r1", name: "Orbit", bundleId: "com.acme.orbit", platform: "IOS", accountId: "acc")
        let target = HomeWidgetFirebaseTarget(accountId: "fb", projectId: "t", displayName: "Trailhead")
        let metrics = FirebaseAnalyticsWidgetMetrics(updatedAt: F.now, realtimeTotal: 12, realtimePerMinute: [1, 2], dau: nil, wau: nil,
                                                     mau: nil, dauSeries: [], crashFreeRate: 0.99)
        let project = StackProject(name: "Orbit", items: [.appStoreApp(accountId: "acc", appId: "r1"),
                                                          .repository(accountId: "gh", host: .github, path: "acme/orbit")])

        var data = NowWidgetData(connectedProviders: [.apple, .github, .firebase])
        data.releaseRadar = [F.releaseRow("r1", destination: .allReviews)]
        data.betaFeedback = NowBetaFeedbackReader.rows([(app, [BetaFeedbackModel.stub(id: "f1", hoursAgo: 1)])], now: Date())
        data.pipelinesHealth = NowPipelinesHealthReader.rows(codeHost)
        data.pullRequests = NowPullRequestsReader.rows(codeHost)
        data.expirations = NowExpirationsReader.rows([signing], now: F.now, calendar: .current)
        data.ratings = NowRatingsSummary(ratings: [5, 4, 1])
        data.firebaseProjects = [NowFirebaseProject(
            target: target, metrics: metrics, versionStability: nil,
            remoteConfig: RemoteConfigSummary(versionNumber: "42", updateTime: F.now, updatedBy: nil, parameterCount: 1, conditionCount: 0)
        )]
        data.projectsEnabled = true
        data.projects = [NowProjectSpotlightReader.spotlight(project, releaseRadar: data.releaseRadar, apps: [app],
                                                             snapshots: codeHost.snapshots, reviews: [], now: F.now)]
        return data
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
            .allReviews, .accountsList, .allApps, .allActivity(newSince: nil), .nowWidgetList(.live, newSince: nil), .nowPipelineRuns,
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

    func testThePipelinesNumberPushesItsRunsList() async {
        let routes = await routes(for: .nowPipelineRuns)
        XCTAssertEqual(routes, [.nowPipelineRuns])
        XCTAssertEqual(TodayDestination.nowPipelineRuns.analyticsRoute, "now_pipeline_runs")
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
