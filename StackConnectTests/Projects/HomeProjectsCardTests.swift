import Combine
import XCTest
@testable import StackConnect

/// The Home's Projects card (split view layout: the tab bar has a Projects
/// tab instead) and the split view's Projects item. No flag.
@MainActor
final class HomeProjectsCardTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var center: NotificationCenter!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        center = NotificationCenter()
        try await storage.save(StackProjectFixtures.appStore, id: StackProjectFixtures.appStore.id)
    }

    override func tearDown() async throws {
        storage = nil
        center = nil
        try await super.tearDown()
    }

    /// The Home in the split view layout (the one with the Projects card).
    private func makeHome() -> HomeViewModel {
        let home = HomeViewModel(
            storage: storage,
            keychain: MockKeyStorable(),
            preferences: MockKeyStorable(),
            syncService: .shared,
            notificationCenter: center,
            flagChanges: Empty().eraseToAnyPublisher(),
            projectStore: StackProjectStore(storage: storage, notificationCenter: center)
        )
        home.setUsesTabBarLayout(false)
        return home
    }

    func testTheCardShowsTheProjectCount() async throws {
        let store = StackProjectStore(storage: storage, notificationCenter: NotificationCenter())
        try await store.create(name: "Contoso", items: [])
        try await store.create(name: "Trailhead", items: [])
        let sut = makeHome()

        await sut.loadDashboard()

        XCTAssertTrue(sut.uiState.showsProjects)
        XCTAssertEqual(sut.uiState.projectCount, 2)
    }

    func testTheCardIsHiddenWithoutAccounts() async throws {
        try await storage.delete(AccountModel.self, id: StackProjectFixtures.appStore.id)
        let sut = makeHome()

        await sut.loadDashboard()

        XCTAssertTrue(sut.uiState.showsAddAccountEmptyState)
        XCTAssertFalse(sut.uiState.showsProjects)
        XCTAssertFalse(sut.uiState.showsAccountsCard)
    }

    func testTheCountFollowsProjectChanges() async throws {
        let sut = makeHome()
        await sut.loadDashboard()
        XCTAssertEqual(sut.uiState.projectCount, 0)

        try await StackProjectStore(storage: storage, notificationCenter: center).create(name: "Contoso", items: [])

        await projectsEventually("the count never followed the change") { sut.uiState.projectCount == 1 }
    }

    func testTheProjectsCardReplacesTheAccountsCard() async {
        let sut = makeHome()

        await sut.loadDashboard()

        XCTAssertFalse(sut.uiState.showsAccountsCard, "the Accounts card moves to the projects list")
        XCTAssertTrue(sut.uiState.showsProjects)
    }

    // MARK: - Split view

    func testTheSidebarItemIsTrackedAsProjects() {
        XCTAssertEqual(AnalyticsSidebarDestination(.projects), .projects)
    }
}
