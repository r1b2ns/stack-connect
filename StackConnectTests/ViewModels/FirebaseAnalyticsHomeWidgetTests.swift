import XCTest
import StackCore
@testable import StackConnect

/// A `FirebaseAnalyticsWidgetRefreshing` answering from memory.
@MainActor
final class MockFirebaseAnalyticsWidgetRefresher: FirebaseAnalyticsWidgetRefreshing {
    var snapshot: FirebaseAnalyticsWidgetSnapshot?
    var accountsNeedingAccess: Set<String> = []
    private(set) var refreshCalls: [[HomeWidgetFirebaseTarget]] = []
    private(set) var syncCalls: [[HomeWidgetFirebaseTarget]] = []

    func currentSnapshot() -> FirebaseAnalyticsWidgetSnapshot? { snapshot }

    func syncProjects(pinned: [HomeWidgetFirebaseTarget]) async -> FirebaseAnalyticsWidgetSnapshot {
        syncCalls.append(pinned)
        return snapshot ?? FirebaseAnalyticsWidgetSnapshot(generatedAt: Date(), firebaseAccountCount: 0, projects: [])
    }

    func refresh(pinned: [HomeWidgetFirebaseTarget]) async {
        refreshCalls.append(pinned)
    }

    func access(for account: AccountModel) -> FirebaseAnalyticsWidgetAccess {
        accountsNeedingAccess.contains(account.id) ? .needsAccess : .ready
    }
}

/// The three Firebase Analytics Home widgets (states from the snapshot),
/// the registry, and how the Home adds, lists and refreshes them.
@MainActor
final class FirebaseAnalyticsHomeWidgetTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var preferences: MockKeyStorable!
    private var refresher: MockFirebaseAnalyticsWidgetRefresher!

    private let account = AccountModel(id: "fb", name: "Northwind", providerType: .firebase)
    private lazy var trailhead = HomeWidgetFirebaseTarget(accountId: account.id, projectId: "trailhead", displayName: "Trailhead", accountName: "Northwind")
    private lazy var mosaic = HomeWidgetFirebaseTarget(accountId: account.id, projectId: "mosaic", displayName: "Mosaic Notes", accountName: "Northwind")

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        preferences = MockKeyStorable()
        refresher = MockFirebaseAnalyticsWidgetRefresher()
        try await storage.save(account, id: account.id)
    }

    override func tearDown() async throws {
        storage = nil
        preferences = nil
        refresher = nil
        try await super.tearDown()
    }

    private func metrics() -> FirebaseAnalyticsWidgetMetrics {
        FirebaseAnalyticsWidgetMetrics(updatedAt: Date(timeIntervalSince1970: 1_800_000_000), realtimeTotal: 12,
                                       realtimePerMinute: [1, 2, 3], dau: 100, wau: 300, mau: 700,
                                       dauSeries: [90, 100], crashFreeRate: 0.993)
    }

    private func project(_ target: HomeWidgetFirebaseTarget, metrics: FirebaseAnalyticsWidgetMetrics? = nil) -> FirebaseAnalyticsWidgetProject {
        FirebaseAnalyticsWidgetProject(accountId: target.accountId, projectId: target.projectId, displayName: target.displayName,
                                       accountName: target.accountName, metrics: metrics)
    }

    private func makeWidget(_ kind: HomeWidgetKind, target: HomeWidgetFirebaseTarget?) -> any HomeWidget {
        HomeWidgetRegistry.make(for: HomeWidgetConfiguration(kind: kind, firebaseProject: target), storage: storage, firebaseWidgets: refresher)
    }

    private func state(of widget: any HomeWidget) -> FirebaseAnalyticsHomeWidgetState? {
        switch widget {
        case let widget as FirebaseRealtimeHomeWidget: return widget.state
        case let widget as FirebaseActiveUsersHomeWidget: return widget.state
        case let widget as FirebaseStabilityHomeWidget: return widget.state
        default: return nil
        }
    }

    private func makeHome() -> HomeViewModel {
        HomeViewModel(
            storage: storage,
            keychain: MockKeyStorable(),
            preferences: preferences,
            syncService: .shared,
            analytics: MockAnalyticsTracker(),
            featureFlags: .googlePlayOn,
            firebaseWidgets: refresher
        )
    }

    // MARK: - Registry

    func testTheRegistryMakesEachFirebaseKind() {
        XCTAssertTrue(makeWidget(.firebaseRealtime, target: trailhead) is FirebaseRealtimeHomeWidget)
        XCTAssertTrue(makeWidget(.firebaseActiveUsers, target: trailhead) is FirebaseActiveUsersHomeWidget)
        XCTAssertTrue(makeWidget(.firebaseStability, target: trailhead) is FirebaseStabilityHomeWidget)
        XCTAssertEqual(makeWidget(.firebaseStability, target: trailhead).kind, .firebaseStability)
    }

    // MARK: - States

    func testAProjectWithNumbersIsReady() async {
        refresher.snapshot = FirebaseAnalyticsWidgetSnapshot(generatedAt: Date(), firebaseAccountCount: 1,
                                                             projects: [project(trailhead, metrics: metrics())])
        let widget = makeWidget(.firebaseRealtime, target: trailhead)

        await widget.load()

        XCTAssertEqual(state(of: widget), .ready(project(trailhead, metrics: metrics()), metrics()))
    }

    func testAProjectWithoutNumbersHasNoDataYet() async {
        refresher.snapshot = FirebaseAnalyticsWidgetSnapshot(generatedAt: Date(), firebaseAccountCount: 1, projects: [project(trailhead)])
        let widget = makeWidget(.firebaseActiveUsers, target: trailhead)

        await widget.load()

        XCTAssertEqual(state(of: widget), .noData(project(trailhead)))
    }

    func testAProjectMissingFromTheSnapshotStillShowsItsPinnedName() async {
        let widget = makeWidget(.firebaseStability, target: mosaic)

        await widget.load()

        XCTAssertEqual(state(of: widget)?.project?.displayName, "Mosaic Notes")
        if case .noData = state(of: widget) {} else { XCTFail("Expected no data yet") }
    }

    func testAGoogleSignInWithoutAccessAsksToOpenTheDashboard() async {
        refresher.snapshot = FirebaseAnalyticsWidgetSnapshot(generatedAt: Date(), firebaseAccountCount: 1,
                                                             projects: [project(trailhead, metrics: metrics())])
        refresher.accountsNeedingAccess = [account.id]
        let widget = makeWidget(.firebaseRealtime, target: trailhead)

        await widget.load()

        XCTAssertEqual(state(of: widget), .needsAccess(project(trailhead, metrics: metrics())))
    }

    func testADeletedAccountMakesTheWidgetUnavailable() async throws {
        try await storage.delete(AccountModel.self, id: account.id)
        let widget = makeWidget(.firebaseRealtime, target: trailhead)

        await widget.load()

        XCTAssertEqual(state(of: widget), .unavailable)
    }

    func testAConfigurationWithoutProjectIsUnavailable() async {
        let widget = makeWidget(.firebaseRealtime, target: nil)

        await widget.load()

        XCTAssertEqual(state(of: widget), .unavailable)
    }

    // MARK: - Home

    func testAddingAFirebaseWidgetPinsTheProjectAndPersists() async {
        let home = makeHome()

        home.addFirebaseWidget(.firebaseRealtime, project: trailhead)

        XCTAssertEqual(home.uiState.widgets.map(\.kind), [.firebaseRealtime])
        let stored: [HomeWidgetConfiguration]? = preferences.object(forKey: HomeViewModel.widgetsStorageKey)
        XCTAssertEqual(stored?.first?.firebaseProject, trailhead)
    }

    func testTheSameKindCanPinSeveralProjectsButNotTheSameOneTwice() {
        let home = makeHome()

        home.addFirebaseWidget(.firebaseRealtime, project: trailhead)
        home.addFirebaseWidget(.firebaseRealtime, project: mosaic)
        home.addFirebaseWidget(.firebaseRealtime, project: trailhead)
        home.addFirebaseWidget(.firebaseStability, project: trailhead)

        XCTAssertEqual(home.uiState.widgets.map(\.kind), [.firebaseRealtime, .firebaseRealtime, .firebaseStability])
    }

    func testFirebaseKindsNeedAProject() {
        let home = makeHome()

        home.addWidget(.firebaseRealtime)
        home.addFirebaseWidget(.inReview, project: trailhead)

        XCTAssertTrue(home.uiState.widgets.isEmpty)
    }

    func testFirebaseKindsStayAvailableOnceAdded() {
        let home = makeHome()
        home.addFirebaseWidget(.firebaseRealtime, project: trailhead)
        home.addWidget(.inReview)

        let available = home.availableWidgetKinds()

        XCTAssertTrue(available.contains(.firebaseRealtime))
        XCTAssertFalse(available.contains(.inReview))
    }

    func testTheProjectsToPinComeFromTheSnapshot() async {
        refresher.snapshot = FirebaseAnalyticsWidgetSnapshot(generatedAt: Date(), firebaseAccountCount: 1,
                                                             projects: [project(mosaic), project(trailhead)])
        let home = makeHome()

        await home.loadFirebaseWidgetProjects()

        XCTAssertEqual(home.uiState.firebaseWidgetProjects, [mosaic, trailhead])
        XCTAssertTrue(home.uiState.hasFirebaseAccounts)
    }

    func testNoFirebaseAccountOffersNoProject() async {
        refresher.snapshot = FirebaseAnalyticsWidgetSnapshot(generatedAt: Date(), firebaseAccountCount: 0, projects: [])
        let home = makeHome()

        await home.loadFirebaseWidgetProjects()

        XCTAssertTrue(home.uiState.firebaseWidgetProjects.isEmpty)
        XCTAssertFalse(home.uiState.hasFirebaseAccounts)
    }

    func testLoadingTheDashboardRefreshesThePinnedProjectsThenRedrawsTheirWidgets() async {
        preferences.setObject([
            HomeWidgetConfiguration(kind: .recentReviews),
            HomeWidgetConfiguration(kind: .firebaseStability, firebaseProject: mosaic)
        ], forKey: HomeViewModel.widgetsStorageKey)
        refresher.snapshot = FirebaseAnalyticsWidgetSnapshot(generatedAt: Date(), firebaseAccountCount: 1,
                                                             projects: [project(mosaic, metrics: metrics())])
        let home = makeHome()

        await home.loadDashboard()

        XCTAssertEqual(refresher.refreshCalls.last, [mosaic])
        let widget = home.uiState.widgets.last
        XCTAssertEqual(widget.flatMap { state(of: $0) }, .ready(project(mosaic, metrics: metrics()), metrics()))
    }
}
