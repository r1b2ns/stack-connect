import Combine
import XCTest
@testable import StackConnect

/// The Home's Projects card and the split view's Projects item: only with
/// flag `projects`, following it live (Remote Config).
@MainActor
final class HomeProjectsCardTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var center: NotificationCenter!
    private var remote: MutableRemoteFeatureValues!
    private var flagChanges: PassthroughSubject<Void, Never>!
    private var flags: FeatureFlags!
    private var suite: String!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        center = NotificationCenter()
        remote = MutableRemoteFeatureValues()
        flagChanges = PassthroughSubject()
        suite = "HomeProjectsCardTests.\(UUID().uuidString)"
        flags = FeatureFlags(defaults: UserDefaults(suiteName: suite) ?? .standard, remoteValues: remote)
        try await storage.save(StackProjectFixtures.appStore, id: StackProjectFixtures.appStore.id)
    }

    override func tearDown() async throws {
        UserDefaults().removePersistentDomain(forName: suite)
        storage = nil
        center = nil
        remote = nil
        flagChanges = nil
        flags = nil
        try await super.tearDown()
    }

    private func makeHome() -> HomeViewModel {
        HomeViewModel(
            storage: storage,
            keychain: MockKeyStorable(),
            preferences: MockKeyStorable(),
            syncService: .shared,
            featureFlags: flags,
            notificationCenter: center,
            flagChanges: flagChanges.eraseToAnyPublisher(),
            projectStore: StackProjectStore(storage: storage, notificationCenter: center)
        )
    }

    private func publish(_ values: [String: Bool]) {
        remote.values = values
        flagChanges.send()
    }

    func testTheCardIsHiddenWhileTheFlagIsOff() async {
        let sut = makeHome()

        await sut.loadDashboard()

        XCTAssertTrue(sut.uiState.hasLoadedAccounts)
        XCTAssertFalse(sut.uiState.showsProjects)
    }

    func testTheCardShowsTheProjectCountWithTheFlagOn() async throws {
        remote.values = ["projects_enabled": true]
        let store = StackProjectStore(storage: storage, notificationCenter: NotificationCenter())
        try await store.create(name: "Contoso", items: [])
        try await store.create(name: "Trailhead", items: [])
        let sut = makeHome()

        await sut.loadDashboard()

        XCTAssertTrue(sut.uiState.showsProjects)
        XCTAssertEqual(sut.uiState.projectCount, 2)
    }

    func testTheCardAppearsAndDisappearsLive() async throws {
        let sut = makeHome()
        await sut.loadDashboard()
        XCTAssertFalse(sut.uiState.showsProjects)

        publish(["projects_enabled": true])
        XCTAssertTrue(sut.uiState.showsProjects)

        publish([:])
        XCTAssertFalse(sut.uiState.showsProjects)
    }

    func testTheCardIsHiddenWithoutAccounts() async throws {
        try await storage.delete(AccountModel.self, id: StackProjectFixtures.appStore.id)
        remote.values = ["projects_enabled": true]
        let sut = makeHome()

        await sut.loadDashboard()

        XCTAssertTrue(sut.uiState.showsAddAccountEmptyState)
        XCTAssertFalse(sut.uiState.showsProjects)
    }

    func testTheCountFollowsProjectChanges() async throws {
        remote.values = ["projects_enabled": true]
        let sut = makeHome()
        await sut.loadDashboard()
        XCTAssertEqual(sut.uiState.projectCount, 0)

        try await StackProjectStore(storage: storage, notificationCenter: center).create(name: "Contoso", items: [])

        await projectsEventually("the count never followed the change") { sut.uiState.projectCount == 1 }
    }

    // MARK: - Accounts card (moves to the projects list with the flag ON)

    func testTheAccountsCardStaysOnTheHomeWhileTheFlagIsOff() async {
        let sut = makeHome()

        await sut.loadDashboard()

        XCTAssertTrue(sut.uiState.showsAccountsCard)
        XCTAssertFalse(sut.uiState.showsProjects)
    }

    func testTheProjectsCardReplacesTheAccountsCardWithTheFlagOn() async {
        remote.values = ["projects_enabled": true]
        let sut = makeHome()

        await sut.loadDashboard()

        XCTAssertFalse(sut.uiState.showsAccountsCard, "the Accounts card moves to the projects list")
        XCTAssertTrue(sut.uiState.showsProjects)
    }

    func testTheAccountsCardFollowsTheFlagLive() async {
        let sut = makeHome()
        await sut.loadDashboard()
        XCTAssertTrue(sut.uiState.showsAccountsCard)

        publish(["projects_enabled": true])
        XCTAssertFalse(sut.uiState.showsAccountsCard)

        publish([:])
        XCTAssertTrue(sut.uiState.showsAccountsCard)
    }

    func testNeitherCardShowsWithoutAccountsWhateverTheFlag() async throws {
        try await storage.delete(AccountModel.self, id: StackProjectFixtures.appStore.id)
        for values in [[:], ["projects_enabled": true]] {
            remote.values = values
            let sut = makeHome()

            await sut.loadDashboard()

            XCTAssertTrue(sut.uiState.showsAddAccountEmptyState, "the call to action stays, flag \(values)")
            XCTAssertFalse(sut.uiState.showsAccountsCard, "flag \(values)")
            XCTAssertFalse(sut.uiState.showsProjects, "flag \(values)")
        }
    }

    // MARK: - Split view

    func testTheSidebarItemFollowsTheFlagAndFallsBackToTheDashboard() async {
        let sidebar = RootSidebarViewModel(
            storage: storage,
            reloadTrigger: Empty().eraseToAnyPublisher(),
            queueCounter: { _ in 0 },
            featureFlags: flags,
            flagChanges: flagChanges.eraseToAnyPublisher()
        )
        XCTAssertFalse(sidebar.uiState.showsProjects)

        publish(["projects_enabled": true])
        XCTAssertTrue(sidebar.uiState.showsProjects)
        XCTAssertTrue(sidebar.uiState.features.showsProjects)

        let split = RootSplitCoordinator(analytics: MockAnalyticsTracker())
        split.sidebarFeaturesDidChange(sidebar.uiState.features)
        split.select(.projects, origin: .sidebar)
        XCTAssertEqual(split.selection, .projects)

        publish([:])
        split.sidebarFeaturesDidChange(sidebar.uiState.features)
        XCTAssertEqual(split.selection, .dashboard)
    }

    func testTheSidebarItemIsTrackedAsProjects() {
        XCTAssertEqual(AnalyticsSidebarDestination(.projects), .projects)
    }
}
