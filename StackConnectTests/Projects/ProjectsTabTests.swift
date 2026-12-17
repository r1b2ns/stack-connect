import Combine
import XCTest
@testable import StackConnect

/// Projects as a tab of its own (no flag): Now | Projects | Authenticator |
/// Settings on the compact tab bar; the Home trades its Projects card for
/// the Accounts card; the tab's list has no Accounts card.
@MainActor
final class ProjectsTabTests: XCTestCase {

    // MARK: - Tab list

    func testTheTabBarIsNowProjectsAuthenticatorSettings() {
        XCTAssertEqual(RootTab.allCases, [.accounts, .projects, .authenticator, .settings])
        XCTAssertEqual(RootTab.accounts.title, "Now")
    }

    func testTheTabHasItsTitleSymbolAndDestination() {
        XCTAssertEqual(RootTab.projects.title, StackProjectCopy.title)
        XCTAssertEqual(RootTab.projects.systemImage, "square.stack.3d.up")
        XCTAssertEqual(RootTab.projects.analyticsDestination, .projects)
        XCTAssertEqual(RootTab.projects.rawValue, "projects")
    }

    // MARK: - Selection and analytics

    func testSelectingTheTabSendsNavigateToProjects() {
        let analytics = MockAnalyticsTracker()
        let sut = RootTabCoordinator(analytics: analytics)

        sut.select(.projects)

        XCTAssertEqual(sut.selection, .projects)
        XCTAssertEqual(analytics.actions(of: .navigate).count, 1)
        XCTAssertEqual(analytics.actions(of: .navigate).last?.parameters["destination"], .string("projects"))
    }

    func testTheTabKeepsItsOwnStack() {
        let sut = RootTabCoordinator(analytics: MockAnalyticsTracker())
        let id = UUID()

        sut.select(.projects)
        sut.projectsCoordinator.navigateToProject(id: id)
        sut.projectsCoordinator.navigateToAccountsList()

        XCTAssertEqual(sut.projectsCoordinator.path.count, 2)
        XCTAssertTrue(sut.accountsCoordinator.path.isEmpty)
        XCTAssertFalse(sut.projectsCoordinator === sut.accountsCoordinator)

        sut.settingsCoordinator.popToRoot()
        XCTAssertTrue(sut.projectsCoordinator.path.isEmpty, "Pop to root unwinds the Projects stack too")
    }

    // MARK: - Deep links

    func testProjectDeepLinksOpenInTheTab() {
        let sut = RootTabCoordinator(analytics: MockAnalyticsTracker())

        sut.show(.stackProject(id: UUID()))
        XCTAssertEqual(sut.selection, .projects)
        XCTAssertEqual(sut.projectsCoordinator.path.count, 1)
        XCTAssertTrue(sut.accountsCoordinator.path.isEmpty)

        sut.show(.projectsList)
        XCTAssertEqual(sut.selection, .projects)
        XCTAssertTrue(sut.projectsCoordinator.path.isEmpty, "The list is the tab's root")

        sut.show(.accountsList)
        XCTAssertEqual(sut.selection, .accounts, "Other links keep opening in the first tab")
        XCTAssertEqual(sut.accountsCoordinator.path.count, 1)
    }

    // MARK: - Projects list as the tab root

    func testTheTabRootShowsNoAccountsCard() async {
        let storage = MockPersistentStorable()
        let center = NotificationCenter()
        let pushed = makeList(storage: storage, center: center, isTabRoot: false)
        let root = makeList(storage: storage, center: center, isTabRoot: true)

        await pushed.load()
        await root.load()

        XCTAssertTrue(pushed.uiState.showsAccountsCard, "The pushed list is unchanged")
        XCTAssertFalse(pushed.uiState.isTabRoot)
        XCTAssertTrue(root.uiState.isTabRoot)
        XCTAssertFalse(root.uiState.showsAccountsCard, "The Home shows it while the tab exists")
        XCTAssertTrue(root.uiState.showsEmptyState, "The Create Project empty state stays")
    }

    // MARK: - Home cards

    func testTheHomeTradesItsProjectsCardForTheAccountsCardWithTheTab() async throws {
        let (home, _) = try await makeHome()

        await home.loadDashboard()

        XCTAssertTrue(home.uiState.hasProjectsTab)
        XCTAssertFalse(home.uiState.showsProjects, "The tab replaces the Projects card")
        XCTAssertTrue(home.uiState.showsAccountsCard, "The Accounts card is back on the Home")
    }

    func testTheSplitViewKeepsTheProjectsCard() async throws {
        let (home, _) = try await makeHome()
        await home.loadDashboard()

        home.setUsesTabBarLayout(false)
        XCTAssertFalse(home.uiState.hasProjectsTab, "No tab bar, no Projects tab")
        XCTAssertTrue(home.uiState.showsProjects)
        XCTAssertFalse(home.uiState.showsAccountsCard)

        home.setUsesTabBarLayout(true)
        XCTAssertFalse(home.uiState.showsProjects)
        XCTAssertTrue(home.uiState.showsAccountsCard)
    }

    func testNoCardWithoutAccounts() async throws {
        let (home, storage) = try await makeHome()
        try await storage.delete(AccountModel.self, id: StackProjectFixtures.appStore.id)

        await home.loadDashboard()

        XCTAssertTrue(home.uiState.showsAddAccountEmptyState)
        XCTAssertFalse(home.uiState.showsAccountsCard)
        XCTAssertFalse(home.uiState.showsProjects)
    }

    // MARK: - Helpers

    private func makeHome() async throws -> (HomeViewModel, MockPersistentStorable) {
        let storage = MockPersistentStorable()
        let center = NotificationCenter()
        try await storage.save(StackProjectFixtures.appStore, id: StackProjectFixtures.appStore.id)
        let home = HomeViewModel(
            storage: storage,
            keychain: MockKeyStorable(),
            preferences: MockKeyStorable(),
            syncService: .shared,
            notificationCenter: center,
            flagChanges: Empty().eraseToAnyPublisher(),
            projectStore: StackProjectStore(storage: storage, notificationCenter: center)
        )
        return (home, storage)
    }

    private func makeList(storage: MockPersistentStorable, center: NotificationCenter, isTabRoot: Bool) -> ProjectsListViewModel {
        ProjectsListViewModel(
            store: StackProjectStore(storage: storage, notificationCenter: center),
            storage: storage,
            inventory: StubStackProjectInventoryLoader(StackProjectFixtures.inventory()),
            analytics: MockAnalyticsTracker(),
            keychain: MockKeyStorable(),
            statusProvider: MockAccountStatusProvider(),
            notificationCenter: center,
            introStore: nil,
            isTabRoot: isTabRoot
        )
    }
}
