import XCTest
import StackCore
@testable import StackConnect

@MainActor
final class ProjectHomeViewModelTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var store: MockProjectStore!
    private var refresher: MockFirebaseAnalyticsWidgetRefresher!
    private var analytics: MockAnalyticsTracker!
    private var center: NotificationCenter!

    private let asc = AccountModel(id: "asc", name: "Acme Inc.", providerType: .apple)
    private let play = AccountModel(id: "play", name: "Acme Play", providerType: .googlePlay)
    private let firebase = AccountModel(id: "fb", name: "Acme Firebase", providerType: .firebase)

    private let iosApp = LinkedItemRef.appStoreApp(accountId: "asc", appId: "1")
    private let otherIOSApp = LinkedItemRef.appStoreApp(accountId: "asc", appId: "2")
    private let playApp = LinkedItemRef.googlePlayApp(accountId: "play", packageName: "com.acme")
    private let fbProd = LinkedItemRef.firebaseProject(accountId: "fb", projectId: "acme-prod")
    private let fbStaging = LinkedItemRef.firebaseProject(accountId: "fb", projectId: "acme-staging")

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        store = MockProjectStore()
        refresher = MockFirebaseAnalyticsWidgetRefresher()
        analytics = MockAnalyticsTracker()
        center = NotificationCenter()
        for account in [asc, play, firebase] {
            try await ProjectTestFixtures.seed(account, in: storage)
        }
        try await ProjectTestFixtures.seedApp(id: "1", name: "Stack", account: asc, state: .readyForSale, version: "1.4.0", in: storage)
        try await ProjectTestFixtures.seedApp(id: "2", name: "Other", account: asc, state: .inReview, version: "2.0", in: storage)
        try await ProjectTestFixtures.seedPlayApps([ProjectTestFixtures.playApp("com.acme", title: "Acme Android")], account: play, in: storage)
        refresher.snapshot = FirebaseAnalyticsWidgetSnapshot(generatedAt: Date(), firebaseAccountCount: 1, projects: [
            FirebaseAnalyticsWidgetProject(accountId: "fb", projectId: "acme-prod", displayName: "Acme Prod", accountName: "Acme Firebase"),
            FirebaseAnalyticsWidgetProject(accountId: "fb", projectId: "unrelated", displayName: "Unrelated", accountName: "Acme Firebase")
        ])
    }

    override func tearDown() async throws {
        storage = nil
        store = nil
        refresher = nil
        analytics = nil
        center = nil
        try await super.tearDown()
    }

    private func makeProject(_ items: [LinkedItemRef], dashboard: [HomeWidgetConfiguration]? = nil) -> ProjectModel {
        ProjectModel(
            name: "Stack Connect",
            colorKey: .indigo,
            links: items.map { ProjectLink(item: $0) },
            dashboard: dashboard ?? ProjectDashboardDefaults.configurations(for: items)
        )
    }

    private func makeSUT(_ project: ProjectModel?, featureFlags: FeatureFlags = .shared) async -> ProjectHomeViewModel {
        if let project { await store.seed(project) }
        return ProjectHomeViewModel(
            projectId: project?.id ?? UUID(),
            store: store,
            storage: storage,
            firebaseWidgets: refresher,
            analytics: analytics,
            featureFlags: featureFlags,
            notificationCenter: center
        )
    }

    /// Waits for a change driven by a notification (delivered on the main queue).
    private func eventually(_ condition: () -> Bool, timeout: TimeInterval = 2, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(condition(), "Condition not met in time", file: file, line: line)
    }

    private func storedDashboard(_ id: UUID) async throws -> [HomeWidgetConfiguration]? {
        try await store.project(id: id)?.dashboard
    }

    // MARK: - Load

    func testLoadBuildsTheDashboardWithTheProjectsScope() async {
        let project = makeProject([iosApp, playApp, fbProd])
        let sut = await makeSUT(project)

        await sut.load()

        XCTAssertTrue(sut.uiState.hasLoaded)
        XCTAssertEqual(sut.uiState.title, "Stack Connect")
        XCTAssertEqual(sut.uiState.widgets.map(\.kind), [.currentRelease, .inReview, .awaitingRelease, .recentReviews, .firebaseStability])
        XCTAssertEqual(sut.uiState.dashboardRows(columns: 2).map { $0.widgets.map(\.kind) },
                       [[.currentRelease], [.inReview, .awaitingRelease], [.recentReviews], [.firebaseStability]])
        XCTAssertEqual(sut.uiState.dashboardRows(columns: 1).map { $0.widgets.map(\.kind) },
                       [[.currentRelease], [.inReview], [.awaitingRelease], [.recentReviews], [.firebaseStability]],
                       "Compact width: every widget alone, full width")
        let scope = WidgetScope.project(ProjectScope(project: project))
        XCTAssertEqual((sut.uiState.widgets[0] as? CurrentReleaseWidget)?.scope, scope)
        XCTAssertEqual((sut.uiState.widgets[1] as? InReviewWidget)?.scope, scope)
        XCTAssertEqual((sut.uiState.widgets[4] as? FirebaseStabilityHomeWidget)?.scope, scope)
        XCTAssertEqual((sut.uiState.widgets[0] as? CurrentReleaseWidget)?.summary.latestVersion, "1.4.0",
                       "Current Release reads the project's apps")
        XCTAssertFalse(sut.uiState.showsEmptyDashboard)
    }

    func testTheScopedInReviewWidgetIgnoresAppsOutsideTheProject() async {
        let sut = await makeSUT(makeProject([iosApp], dashboard: [HomeWidgetConfiguration(kind: .inReview)]))

        await sut.load()

        let widget = sut.uiState.widgets.first as? InReviewWidget
        XCTAssertEqual(widget?.entries.count, 0, "\"Other\" is in review but not in the project")
    }

    func testLoadRefreshesTheFirebaseProjectTheDashboardShows() async {
        let sut = await makeSUT(makeProject([iosApp, fbProd]))

        await sut.load()

        XCTAssertEqual(refresher.refreshCalls.last?.map(\.projectId), ["acme-prod"])
        XCTAssertEqual(refresher.refreshCalls.last?.first?.displayName, "Acme Prod")
    }

    func testAProjectWithoutFirebaseRefreshesNothing() async {
        let sut = await makeSUT(makeProject([iosApp]))

        await sut.load()

        XCTAssertTrue(refresher.refreshCalls.isEmpty)
    }

    func testCrashesByReleaseRefreshesEveryFirebaseProjectOfTheProject() async {
        let sut = await makeSUT(makeProject([iosApp, fbProd, fbStaging], dashboard: [HomeWidgetConfiguration(kind: .crashesByRelease)]))

        await sut.load()

        XCTAssertEqual(refresher.refreshCalls.last?.map(\.projectId), ["acme-prod", "acme-staging"])
        XCTAssertEqual((sut.uiState.widgets.first as? CrashesByReleaseWidget)?.projects.map(\.name), ["Acme Prod", "acme-staging"])
    }

    func testTheProjectAppsWidgetOnlyTakesTheExpandedSize() async throws {
        let sut = await makeSUT(makeProject([iosApp, playApp], dashboard: []))
        await sut.load()

        sut.addWidget(.projectApps)
        let widget = try XCTUnwrap(sut.uiState.widgets.first)
        XCTAssertEqual(widget.configuration.size, .expanded)

        sut.setWidgetSize(id: widget.id, to: .compact)
        XCTAssertEqual(sut.uiState.widgets.first?.configuration.size, .expanded, "Project Apps has no compact layout")
    }

    func testAnEmptyDashboardShowsTheEmptyState() async {
        let sut = await makeSUT(makeProject([iosApp], dashboard: []))

        await sut.load()

        XCTAssertTrue(sut.uiState.widgets.isEmpty)
        XCTAssertTrue(sut.uiState.showsEmptyDashboard)
        XCTAssertTrue(sut.uiState.dashboardRows(columns: 2).isEmpty)
        XCTAssertTrue(sut.uiState.dashboardRows(columns: 1).isEmpty)
    }

    func testAMissingProjectIsNotFoundButNotDeleted() async {
        let sut = await makeSUT(nil)

        await sut.load()

        XCTAssertTrue(sut.uiState.isMissing)
        XCTAssertFalse(sut.uiState.isDeleted)
        XCTAssertFalse(sut.uiState.showsEmptyDashboard)
    }

    func testDeletingTheShownProjectMarksItDeleted() async throws {
        let project = makeProject([iosApp])
        let sut = await makeSUT(project)
        await sut.load()

        try await store.delete(id: project.id)
        center.post(name: .projectsDidChange, object: nil)

        await eventually { sut.uiState.isDeleted }
        XCTAssertTrue(sut.uiState.widgets.isEmpty)
    }

    func testANewLinkRebuildsTheWidgetsWithTheNewScope() async throws {
        let project = makeProject([iosApp], dashboard: [HomeWidgetConfiguration(kind: .inReview)])
        let sut = await makeSUT(project)
        await sut.load()
        let before = sut.uiState.widgets.first as? InReviewWidget

        try await store.addLinks([otherIOSApp], to: project.id)
        center.post(name: .projectsDidChange, object: nil)

        await eventually { (sut.uiState.widgets.first as? InReviewWidget) !== before }
        let after = try XCTUnwrap(sut.uiState.widgets.first as? InReviewWidget)
        XCTAssertEqual(after.scope.projectScope?.items, [iosApp, otherIOSApp])
        XCTAssertEqual(after.entries.map(\.name), ["Other"])
    }

    func testAnUnrelatedChangeKeepsTheWidgetInstances() async throws {
        let project = makeProject([iosApp], dashboard: [HomeWidgetConfiguration(kind: .inReview)])
        let sut = await makeSUT(project)
        await sut.load()
        let before = sut.uiState.widgets.first as? InReviewWidget

        try await store.rename(id: project.id, to: "Renamed")
        center.post(name: .projectsDidChange, object: nil)

        await eventually { sut.uiState.title == "Renamed" }
        XCTAssertTrue((sut.uiState.widgets.first as? InReviewWidget) === before)
    }

    // MARK: - Customize: gallery

    func testCustomizationOffersSizesUnderItsOwnScreen() async {
        let sut = await makeSUT(makeProject([iosApp]))
        await sut.load()

        let state = sut.widgetCustomization
        XCTAssertTrue(state.supportsSizes)
        XCTAssertEqual(state.screen, .projectCustomizeWidgets)
        XCTAssertEqual(state.widgets.map(\.kind), [.inReview, .awaitingRelease, .recentReviews])
        XCTAssertFalse(state.hasFirebaseAccounts)
    }

    func testTheGalleryHidesKindsTheProjectCannotFeed() async {
        let storesOnly = await makeSUT(makeProject([iosApp], dashboard: []))
        await storesOnly.load()
        XCTAssertEqual(storesOnly.availableWidgetKinds(),
                       [.inReview, .awaitingRelease, .recentReviews, .currentRelease, .ratingAllStores, .downloads, .testFlight, .projectApps])

        let firebaseOnly = await makeSUT(makeProject([fbProd], dashboard: []))
        await firebaseOnly.load()
        XCTAssertEqual(firebaseOnly.availableWidgetKinds(), [.firebaseRealtime, .firebaseActiveUsers, .firebaseStability, .remoteConfig])
    }

    /// Running Pipelines is offered for a project with a repository
    /// whatever the feature flags say (regression: it needed flag `today`
    /// and a code host flag).
    func testTheGalleryOffersRunningPipelinesForRepositoriesWhateverTheFlags() async {
        let repository = LinkedItemRef.repository(accountId: "gh", host: .github, path: "octo/app")

        let on = await makeSUT(makeProject([repository], dashboard: []),
                               featureFlags: .testing([.today: true, .githubAccounts: true]))
        await on.load()
        XCTAssertEqual(on.availableWidgetKinds(), [.codeCI, .runningPipelines])
        on.addWidget(.runningPipelines)
        XCTAssertEqual(on.uiState.widgets.map(\.kind), [.runningPipelines])

        let off = await makeSUT(makeProject([repository], dashboard: []), featureFlags: .testing([:]))
        await off.load()
        XCTAssertEqual(off.availableWidgetKinds(), [.codeCI, .runningPipelines], "no flag at all")
        off.addWidget(.runningPipelines)
        XCTAssertEqual(off.uiState.widgets.map(\.kind), [.runningPipelines])
    }

    func testTheGalleryHidesStoreKindsAlreadyOnTheDashboardButKeepsFirebaseOnes() async {
        let sut = await makeSUT(makeProject([iosApp, fbProd]))
        await sut.load()

        XCTAssertEqual(sut.availableWidgetKinds(), [
            .firebaseRealtime, .firebaseActiveUsers, .firebaseStability,
            .currentRelease, .ratingAllStores, .crashesByRelease, .downloads, .remoteConfig, .testFlight, .projectApps
        ])
    }

    func testTheFirebasePickerOffersOnlyTheProjectsFirebaseProjects() async {
        let sut = await makeSUT(makeProject([fbStaging, fbProd]))
        await sut.load()

        await sut.loadFirebaseWidgetProjects()

        let projects = sut.widgetCustomization.firebaseProjects
        XCTAssertEqual(projects.map(\.projectId), ["acme-prod", "acme-staging"])
        XCTAssertEqual(projects.map(\.displayName), ["Acme Prod", "acme-staging"], "Unknown names show the id")
        XCTAssertEqual(projects.map(\.accountName), ["Acme Firebase", "Acme Firebase"])
        XCTAssertTrue(sut.widgetCustomization.hasFirebaseAccounts)
    }

    // MARK: - Customize: editing

    func testAddWidgetAppendsSavesAndTracks() async throws {
        let project = makeProject([iosApp], dashboard: [])
        let sut = await makeSUT(project)
        await sut.load()

        sut.addWidget(.recentReviews)
        await sut.pendingSave?.value

        XCTAssertEqual(sut.uiState.widgets.map(\.kind), [.recentReviews])
        let stored = try await storedDashboard(project.id)
        XCTAssertEqual(stored?.map(\.kind), [.recentReviews])
        XCTAssertEqual(analytics.actions(of: .addWidget).first?.parameters[AnalyticsParameterKey.screenName], .string("project_customize_widgets"))
    }

    func testAddWidgetIgnoresKindsTheProjectCannotFeedOrAlreadyHas() async throws {
        let project = makeProject([iosApp], dashboard: [HomeWidgetConfiguration(kind: .inReview)])
        let sut = await makeSUT(project)
        await sut.load()

        sut.addWidget(.inReview)
        sut.addWidget(.firebaseStability)
        await sut.pendingSave?.value

        XCTAssertEqual(sut.uiState.widgets.map(\.kind), [.inReview])
        let calls = await store.dashboardCalls
        XCTAssertTrue(calls.isEmpty)
    }

    func testRemoveThenAddBackRoundTripsThroughTheStore() async throws {
        let project = makeProject([iosApp])
        let sut = await makeSUT(project)
        await sut.load()
        let reviews = try XCTUnwrap(sut.uiState.widgets.first { $0.kind == .recentReviews })

        sut.removeWidget(id: reviews.id)
        await sut.pendingSave?.value
        var stored = try await storedDashboard(project.id)
        XCTAssertEqual(stored?.map(\.kind), [.inReview, .awaitingRelease])
        XCTAssertTrue(sut.availableWidgetKinds().contains(.recentReviews))

        sut.addWidget(.recentReviews)
        await sut.pendingSave?.value
        stored = try await storedDashboard(project.id)
        XCTAssertEqual(stored?.map(\.kind), [.inReview, .awaitingRelease, .recentReviews])
    }

    func testMoveAndResizeAreSaved() async throws {
        let project = makeProject([iosApp])
        let sut = await makeSUT(project)
        await sut.load()
        let inReviewId = sut.uiState.widgets[0].id

        sut.moveWidgets(from: IndexSet(integer: 2), to: 0)
        sut.setWidgetSize(id: inReviewId, to: .expanded)
        await sut.pendingSave?.value

        let dashboard = try await storedDashboard(project.id)
        let stored = try XCTUnwrap(dashboard)
        XCTAssertEqual(stored.map(\.kind), [.recentReviews, .inReview, .awaitingRelease])
        XCTAssertEqual(stored.map(\.size), [.expanded, .expanded, .compact])
        XCTAssertEqual(stored[1].id, inReviewId, "Resizing keeps the widget's id")
        XCTAssertEqual(sut.uiState.dashboardRows(columns: 2).map { $0.widgets.map(\.kind) }, [[.recentReviews], [.inReview], [.awaitingRelease]])
        XCTAssertEqual(analytics.actions(of: .resizeWidget).count, 1)
        XCTAssertEqual(analytics.actions(of: .reorderWidgets).count, 1)
    }

    func testAddFirebaseWidgetPinsOneOfTheProjectsFirebaseProjects() async throws {
        let project = makeProject([fbProd, fbStaging], dashboard: [HomeWidgetConfiguration(kind: .firebaseStability)])
        let sut = await makeSUT(project)
        await sut.load()
        let staging = HomeWidgetFirebaseTarget(accountId: "fb", projectId: "acme-staging", displayName: "Staging")
        let prod = HomeWidgetFirebaseTarget(accountId: "fb", projectId: "acme-prod", displayName: "Acme Prod")
        let outside = HomeWidgetFirebaseTarget(accountId: "fb", projectId: "unrelated", displayName: "Unrelated")

        sut.addFirebaseWidget(.firebaseStability, project: prod)      // already shown by the unpinned default
        sut.addFirebaseWidget(.firebaseStability, project: outside)   // not linked
        sut.addFirebaseWidget(.firebaseStability, project: staging)
        await sut.pendingSave?.value

        let dashboard = try await storedDashboard(project.id)
        let stored = try XCTUnwrap(dashboard)
        XCTAssertEqual(stored.count, 2)
        XCTAssertNil(stored[0].firebaseProject)
        XCTAssertEqual(stored[1].firebaseProject, staging)
    }

    func testASaveFailureShowsAnError() async {
        let sut = await makeSUT(makeProject([iosApp], dashboard: []))
        await sut.load()
        await store.failWrites()

        sut.addWidget(.inReview)
        await sut.pendingSave?.value

        XCTAssertNotNil(sut.uiState.errorMessage)
    }

    /// Saving posts `.projectsDidChange`: the reload finds the dashboard it
    /// already shows and keeps the widgets.
    func testTheReloadAfterASaveKeepsTheWidgets() async throws {
        let project = makeProject([iosApp], dashboard: [])
        let sut = await makeSUT(project)
        await sut.load()
        sut.addWidget(.inReview)
        await sut.pendingSave?.value
        let added = sut.uiState.widgets.first as? InReviewWidget

        center.post(name: .projectsDidChange, object: nil)
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertTrue((sut.uiState.widgets.first as? InReviewWidget) === added)
    }
}
