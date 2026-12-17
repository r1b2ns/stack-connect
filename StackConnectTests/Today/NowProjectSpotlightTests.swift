import XCTest
@testable import StackConnect

/// Project spotlight (plan `now-tab.md` §6.2, D6): one project's current
/// version, CI/CD and reviews, built from Now's own data filtered by the
/// project's items; its taps, its gallery entry (only with the projects
/// feature on and a project) and its project picker.
@MainActor
final class NowProjectSpotlightTests: XCTestCase {

    private typealias F = TodayFixtures

    private var storage: MockPersistentStorable!
    private var analytics: MockAnalyticsTracker!

    private let repository = CodeHostFixtures.repository(.github, path: "acme/orbit-ios")
    private let other = CodeHostFixtures.repository(.github, path: "acme/web", id: "2")
    private lazy var project = StackProject(name: "Orbit", items: [
        .appStoreApp(accountId: "acc", appId: "r1"),
        .googlePlayApp(accountId: "gp", packageName: "com.acme.orbit"),
        .repository(accountId: "gh", host: .github, path: "acme/orbit-ios")
    ])

    override func setUp() async throws {
        storage = MockPersistentStorable()
        analytics = MockAnalyticsTracker()
    }

    // MARK: Fixtures

    private func run(_ id: String, _ conclusion: CodePipelineConclusion?, state: CodePipelineState = .completed,
                     workflow: String = "ci", minutesAgo: Double = 30) -> CodePipelineRun {
        var run = CodeHostFixtures.run(conclusion, state: state)
        run = CodePipelineRun(id: id, name: run.name, branch: "main", commitSHA: run.commitSHA, state: state, conclusion: conclusion,
                              rawStatus: run.rawStatus, startedAt: F.now.addingTimeInterval(-minutesAgo * 60),
                              finishedAt: state == .completed ? F.now.addingTimeInterval(-(minutesAgo - 5) * 60) : nil, webURL: nil)
        run.workflowId = workflow
        return run
    }

    private func snapshot(_ repository: CodeRepository, runs: [CodePipelineRun]) -> CodeHostRepositorySnapshot {
        CodeHostRepositorySnapshot(accountId: "gh", repository: repository, runs: runs, pullRequests: [], tags: [],
                                   tagsFirstSeenAt: [:], fetchedAt: F.now)
    }

    private func review(_ id: String, appId: String, provider: ProviderType = .apple, rating: Int, replied: Bool = false) -> DashboardReview {
        var model = CustomerReviewModel(id: id, rating: rating, body: "Body", createdDate: F.now)
        model.appId = appId
        if replied { model.responseBody = "Thanks" ; model.responseId = "resp.\(id)" }
        let app = AppModel(id: appId, name: "Orbit", bundleId: "com.acme.\(appId)", platform: "IOS", accountId: "acc")
        return DashboardReview(review: model, provider: provider, accountId: "acc", appId: appId, appName: "Orbit", iconUrl: nil,
                               platform: .iOS, target: .appStore(app), account: nil)
    }

    private var app: AppModel {
        AppModel(id: "r1", name: "Orbit", bundleId: "com.acme.orbit", platform: "IOS", accountId: "acc")
    }

    private func spotlight(snapshots: [CodeHostRepositorySnapshot] = [], reviews: [DashboardReview] = [],
                           radar: [NowWidgetRow] = [F.releaseRow("r1"), F.releaseRow("r9")]) -> NowProjectSpotlight {
        NowProjectSpotlightReader.spotlight(project, releaseRadar: radar, apps: [app], snapshots: snapshots, reviews: reviews, now: F.now)
    }

    private func data(_ spotlights: [NowProjectSpotlight], enabled: Bool = true) -> NowWidgetData {
        var data = NowWidgetData(connectedProviders: [.apple])
        data.projects = spotlights
        data.projectsEnabled = enabled
        return data
    }

    // MARK: Rows

    func testTheVersionRowKeepsOnlyTheProjectsAppsAndOpensTheProject() throws {
        let row = try XCTUnwrap(spotlight().rows.first)

        guard case .projectFact(.version(let releases)) = row.content else { return XCTFail("Expected the version row") }
        XCTAssertEqual(releases.map(\.entry.appId), ["r1"], "r9 is not in the project")
        XCTAssertEqual(row.destination, .project(id: project.id))
    }

    func testTheCIRowCountsTheProjectsRepositoriesAndOpensTheFailingOne() throws {
        let failing = snapshot(repository, runs: [run("1", .failed), run("2", nil, state: .running), run("3", .succeeded, workflow: "lint")])
        let notInProject = snapshot(other, runs: [run("4", .failed)])
        let rows = spotlight(snapshots: [notInProject, failing]).rows

        let ci = try XCTUnwrap(rows.first { $0.id.hasSuffix(".pipelines") })
        XCTAssertEqual(ci.content, .projectFact(.pipelines(running: 1, failed: 1, passed: 1, repositories: 1)))
        XCTAssertEqual(ci.destination, .codeRuns(repository, accountId: "gh"))
    }

    func testALaterSuccessReplacesAFailure() throws {
        let fixed = snapshot(repository, runs: [run("1", .failed, minutesAgo: 60), run("2", .succeeded, minutesAgo: 20)])
        let ci = try XCTUnwrap(spotlight(snapshots: [fixed]).rows.first { $0.id.hasSuffix(".pipelines") })

        XCTAssertEqual(ci.content, .projectFact(.pipelines(running: 0, failed: 0, passed: 1, repositories: 1)))
    }

    func testTheReviewsRowAveragesTheProjectsReviewsAndOpensTheAppsRatings() throws {
        let rows = spotlight(reviews: [review("a", appId: "r1", rating: 5), review("b", appId: "r1", rating: 4, replied: true),
                                       review("c", appId: "other", rating: 1)]).rows

        let reviews = try XCTUnwrap(rows.last)
        XCTAssertEqual(reviews.content, .projectFact(.reviews(average: 4.5, count: 2, unreplied: 1)))
        XCTAssertEqual(reviews.destination, .ratingsReviews(appId: "r1", bundleId: "com.acme.orbit", appName: "Orbit", accountId: "acc"))
    }

    func testWithoutRepositoryOrAppTheirRowsAreLeftOut() {
        let empty = StackProject(name: "Empty")
        let rows = NowProjectSpotlightReader.spotlight(empty, releaseRadar: [], apps: [], snapshots: [], reviews: [], now: F.now).rows

        XCTAssertEqual(rows.map(\.id), ["project.\(empty.id.uuidString).version"])
    }

    func testReviewsOfAGooglePlayOnlyProjectOpenAllReviews() {
        XCTAssertEqual(NowProjectSpotlightReader.reviewsDestination(items: [.googlePlayApp(accountId: "gp", packageName: "p")], apps: [app]),
                       .allReviews)
    }

    func testEveryRowOpensAScreen() {
        let rows = spotlight(snapshots: [snapshot(repository, runs: [run("1", .failed)])], reviews: [review("a", appId: "r1", rating: 5)]).rows
        XCTAssertEqual(rows.count, 3)
        for row in rows {
            XCTAssertNotEqual(row.destination, .none, row.id)
        }
    }

    // MARK: Body and targets

    func testTheWidgetShowsItsPinnedProjectAndNothingWithTheFeatureOff() {
        let first = spotlight()
        let second = NowProjectSpotlight(id: UUID(), name: "Mosaic", rows: first.rows)
        let data = data([first, second])

        let pinned = NowWidgetConfiguration(kind: .projectSpotlight, target: .project(id: second.id))
        XCTAssertEqual(data.body(for: pinned)?.targetName, "Mosaic")
        XCTAssertEqual(data.body(for: NowWidgetConfiguration(kind: .projectSpotlight))?.targetName, "Orbit", "Unpinned: the first project")
        XCTAssertEqual(data.body(for: NowWidgetConfiguration(kind: .projectSpotlight, target: .project(id: UUID())))?.isEmpty, true,
                       "A deleted project shows the empty text")
        XCTAssertEqual(data.targets(for: .projectSpotlight).map(\.name), ["Orbit", "Mosaic"])

        let off = self.data([first], enabled: false)
        XCTAssertNil(off.body(for: pinned))
        XCTAssertTrue(off.targets(for: .projectSpotlight).isEmpty)
    }

    func testTheReaderReadsNothingWithTheFeatureOff() async throws {
        let store = StackProjectStore(storage: storage, notificationCenter: NotificationCenter())
        try await store.create(name: "Orbit", items: [])
        let context = TodayContext(now: F.now, accounts: [:])

        let off = await NowProjectSpotlightReader(storage: storage, featureFlags: .testing([.projects: false]))
            .spotlights(context: context, releaseRadar: [], codeHost: .empty, reviews: [])
        let on = await NowProjectSpotlightReader(storage: storage, featureFlags: .testing([.projects: true]))
            .spotlights(context: context, releaseRadar: [], codeHost: .empty, reviews: [])

        XCTAssertTrue(off.isEmpty)
        XCTAssertEqual(on.map(\.name), ["Orbit"])
    }

    // MARK: Gallery

    func testTheGalleryOffersItOnlyWithTheFeatureOnAndAProject() {
        func offered(_ data: NowWidgetData) -> Bool {
            NowWidgetsViewModel.sections(layout: .makeDefault(), feed: .empty, data: data)
                .flatMap(\.entries).contains { $0.kind == .projectSpotlight }
        }
        XCTAssertTrue(offered(data([spotlight()])))
        XCTAssertFalse(offered(data([spotlight()], enabled: false)))
        XCTAssertFalse(offered(data([])))
        let section = NowWidgetsViewModel.sections(layout: .makeDefault(), feed: .empty, data: data([spotlight()])).last
        XCTAssertEqual(section?.group, .projects)
    }

    func testAddAsksForTheProjectAndPinsIt() async throws {
        let now = try await makeNow(data([spotlight()]), layout: [])
        let gallery = NowWidgetsViewModel(source: .toolbar, editor: now, analytics: analytics)

        gallery.add(.projectSpotlight)
        let request = try XCTUnwrap(gallery.uiState.targetRequest)
        XCTAssertEqual(request.choices.map(\.option.name), ["Orbit"])
        gallery.add(.projectSpotlight, target: .project(id: project.id))

        XCTAssertEqual(now.uiState.layout.widgets.map(\.target), [.project(id: project.id)])
        XCTAssertEqual(analytics.actions(of: .nowWidgetAdded).last?.parameters[AnalyticsParameterKey.kind], .string("project_spotlight"))
    }

    // MARK: Now

    private func makeNow(_ data: NowWidgetData, layout: [NowWidgetConfiguration]) async throws -> TodayViewModel {
        try await storage.save(NowWidgetLayout(widgets: layout), id: NowWidgetLayoutStore.storageId)
        let sut = TodayViewModel(storage: storage, providers: [StubTodayProvider()], sync: MockTodaySync(),
                                 connectivity: MockConnectivityProviding(online: true), analytics: analytics,
                                 widgetDataReader: StubNowWidgetDataReader(data), now: { F.now }, syncChangeDebounce: .milliseconds(1))
        await sut.appeared()
        return sut
    }

    func testOnNowTheTitleOpensTheProjectAndEachRowItsScreen() async throws {
        let shown = spotlight(snapshots: [snapshot(repository, runs: [run("1", .failed)])], reviews: [review("a", appId: "r1", rating: 5)])
        let sut = try await makeNow(data([shown]), layout: [NowWidgetConfiguration(kind: .projectSpotlight, target: .project(id: project.id))])
        let widget = try XCTUnwrap(sut.uiState.widgets.first)

        XCTAssertEqual(widget.subtitle, "Orbit")
        XCTAssertEqual(sut.openHeader(widget), .project(id: project.id))
        XCTAssertEqual(widget.body.rows.map { sut.open($0, in: widget.kind) }, shown.rows.map(\.destination))

        let events = analytics.actions(of: .nowWidgetTap)
        XCTAssertEqual(events.map { $0.parameters[AnalyticsParameterKey.destination] },
                       [.string("stack_project"), .string("stack_project"), .string("code_runs"), .string("ratings_reviews")])
        XCTAssertEqual(events.first?.parameters[AnalyticsParameterKey.widget], .string("project_spotlight"))

        sut.enterEditMode()
        XCTAssertEqual(sut.openHeader(widget), .none)
    }

    // MARK: Routes

    private func routes(for destination: TodayDestination) async -> [HomeRoute] {
        var routes: [HomeRoute] = []
        let coordinator = HomeCoordinator(routeHandler: { routes.append($0) })
        coordinator.open(destination, storage: storage)
        for _ in 0..<100 where routes.isEmpty {
            try? await Task.sleep(for: .milliseconds(10))
        }
        return routes
    }

    func testEachDestinationResolvesToItsRoute() async throws {
        try await storage.save(F.account("gh", provider: .github), id: "gh")
        try await storage.save(F.account("acc"), id: "acc")

        let opened = await routes(for: .project(id: project.id))
        XCTAssertEqual(opened, [.stackProject(id: project.id)])

        let runs = await routes(for: .codeRuns(repository, accountId: "gh"))
        guard case .codeRuns(let shownRepository, let account, _, _)? = runs.first else { return XCTFail("Expected the runs, got \(runs)") }
        XCTAssertEqual(shownRepository, repository)
        XCTAssertEqual(account.id, "gh")

        let ratings = await routes(for: .ratingsReviews(appId: "r1", bundleId: "b", appName: "Orbit", accountId: "acc"))
        guard case .ratingsReviews(let appId, _, _, _)? = ratings.first else { return XCTFail("Expected ratings, got \(ratings)") }
        XCTAssertEqual(appId, "r1")
    }
}
