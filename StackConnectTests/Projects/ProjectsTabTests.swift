import Combine
import XCTest
@testable import StackConnect

/// Projects as a tab of its own (flag `projectsTab`, only on top of
/// `projects`): Apps (or Today) | Projects | Authenticator | Settings on the
/// compact tab bar; the Home trades its Projects card for the Accounts card;
/// the tab's list has no Accounts card. Everything follows the flags live.
@MainActor
final class ProjectsTabTests: XCTestCase {

    // MARK: - Flag

    func testTheFlagIsRemoteAndOffByDefault() {
        XCTAssertFalse(FeatureFlag.projectsTab.defaultValue)
        XCTAssertEqual(FeatureFlag.projectsTab.rawValue, "featureFlag.projectsTab")
        XCTAssertEqual(FeatureFlag.projectsTab.remoteConfigKey, "projects_tab_enabled")

        let suite = "ProjectsTabTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        XCTAssertFalse(FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues()).isEnabled(.projectsTab))
        let remote = StubRemoteFeatureValues(values: ["projects_enabled": true, "projects_tab_enabled": true])
        XCTAssertTrue(FeatureFlags(defaults: defaults, remoteValues: remote).showsProjectsTab)
    }

    func testTheTabNeedsBothFlags() {
        XCTAssertFalse(FeatureFlags.testing([:]).showsProjectsTab)
        XCTAssertFalse(FeatureFlags.testing([.projects: true]).showsProjectsTab)
        XCTAssertFalse(FeatureFlags.testing([.projectsTab: true]).showsProjectsTab, "No Projects tab while projects is OFF")
        XCTAssertTrue(FeatureFlags.testing([.projects: true, .projectsTab: true]).showsProjectsTab)
    }

    // MARK: - Tab list

    func testTheProjectsFlagAloneAddsNoTab() {
        XCTAssertEqual(RootTab.available(featureFlags: .testing([.projects: true])), [.accounts, .authenticator, .settings])
    }

    /// projects ON/OFF × projectsTab ON/OFF × today ON/OFF. The
    /// Authenticator has no flag: it is always there.
    func testTabsForEveryFlagCombination() {
        for projects in [false, true] {
            for projectsTab in [false, true] {
                for today in [false, true] {
                    let flags = FeatureFlags.testing([.projects: projects, .projectsTab: projectsTab, .today: today])
                    let sut = RootTabCoordinator(analytics: MockAnalyticsTracker(), featureFlags: flags,
                                                 flagChanges: Empty().eraseToAnyPublisher())
                    let label = "projects \(projects), projectsTab \(projectsTab), today \(today)"

                    let expected: [RootTab] = projects && projectsTab
                        ? [.accounts, .projects, .authenticator, .settings]
                        : [.accounts, .authenticator, .settings]
                    XCTAssertEqual(sut.tabs, expected, label)
                    XCTAssertEqual(sut.showsProjectsTab, projects && projectsTab, label)
                    XCTAssertEqual(sut.showsToday, today, "Today keeps the first tab: \(label)")
                    XCTAssertEqual(sut.title(for: .accounts), today ? "Today" : "Apps", label)
                }
            }
        }
    }

    func testTheTabHasItsTitleSymbolAndDestination() {
        let flags = FeatureFlags.testing([.projects: true, .projectsTab: true])
        XCTAssertEqual(RootTab.projects.title(featureFlags: flags), StackProjectCopy.title)
        XCTAssertEqual(RootTab.projects.systemImage(featureFlags: flags), "square.stack.3d.up")
        XCTAssertEqual(RootTab.projects.analyticsDestination, .projects)
        XCTAssertEqual(RootTab.projects.rawValue, "projects")
    }

    // MARK: - Selection and analytics

    func testSelectingTheTabSendsNavigateToProjects() {
        let analytics = MockAnalyticsTracker()
        let sut = RootTabCoordinator(analytics: analytics, featureFlags: .testing([.projects: true, .projectsTab: true]),
                                     flagChanges: Empty().eraseToAnyPublisher())

        sut.select(.projects)

        XCTAssertEqual(sut.selection, .projects)
        XCTAssertEqual(analytics.actions(of: .navigate).count, 1)
        XCTAssertEqual(analytics.actions(of: .navigate).last?.parameters["destination"], .string("projects"))
    }

    func testTheTabCannotBeSelectedWithoutTheFlag() {
        let analytics = MockAnalyticsTracker()
        let sut = RootTabCoordinator(analytics: analytics, featureFlags: .testing([.projects: true]),
                                     flagChanges: Empty().eraseToAnyPublisher())

        sut.select(.projects)

        XCTAssertEqual(sut.selection, .accounts)
        XCTAssertTrue(analytics.actions(of: .navigate).isEmpty)
    }

    func testTheTabKeepsItsOwnStack() {
        let sut = RootTabCoordinator(analytics: MockAnalyticsTracker(), featureFlags: .testing([.projects: true, .projectsTab: true]),
                                     flagChanges: Empty().eraseToAnyPublisher())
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
        let sut = RootTabCoordinator(analytics: MockAnalyticsTracker(), featureFlags: .testing([.projects: true, .projectsTab: true]),
                                     flagChanges: Empty().eraseToAnyPublisher())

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

    func testProjectDeepLinksStayInTheFirstTabWithoutTheTab() {
        let sut = RootTabCoordinator(analytics: MockAnalyticsTracker(), featureFlags: .testing([.projects: true]),
                                     flagChanges: Empty().eraseToAnyPublisher())

        sut.show(.stackProject(id: UUID()))

        XCTAssertEqual(sut.selection, .accounts)
        XCTAssertEqual(sut.accountsCoordinator.path.count, 1)
        XCTAssertTrue(sut.projectsCoordinator.path.isEmpty)
    }

    // MARK: - Live switching

    func testTheTabAppearsAndDisappearsLive() {
        let (sut, flagChanges, remote) = makeLiveTabs()
        XCTAssertEqual(sut.tabs, [.accounts, .authenticator, .settings])

        remote.values = ["projects_enabled": true, "projects_tab_enabled": true]
        flagChanges.send()
        XCTAssertEqual(sut.tabs, [.accounts, .projects, .authenticator, .settings])

        sut.select(.projects)
        sut.projectsCoordinator.navigateToProject(id: UUID())
        sut.settingsCoordinator.navigateToAccountsList()

        remote.values = ["projects_enabled": false, "projects_tab_enabled": true]
        flagChanges.send()
        XCTAssertEqual(sut.tabs, [.accounts, .authenticator, .settings])
        XCTAssertEqual(sut.selection, .accounts, "The tab went while selected: back to the first tab")
        XCTAssertTrue(sut.projectsCoordinator.path.isEmpty)
        XCTAssertEqual(sut.settingsCoordinator.path.count, 1, "Another tab's stack is left alone")
    }

    func testUnrelatedFlagChangesKeepTheTabAndItsStack() {
        let (sut, flagChanges, remote) = makeLiveTabs()
        remote.values = ["projects_enabled": true, "projects_tab_enabled": true]
        flagChanges.send()
        sut.select(.projects)
        sut.projectsCoordinator.navigateToProject(id: UUID())

        remote.values = ["projects_enabled": true, "projects_tab_enabled": true, "today_enabled": true]
        flagChanges.send()

        XCTAssertEqual(sut.selection, .projects)
        XCTAssertEqual(sut.projectsCoordinator.path.count, 1)
        XCTAssertTrue(sut.showsToday)
        XCTAssertEqual(sut.tabs, [.accounts, .projects, .authenticator, .settings], "Projects stays second with Today")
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
        let (home, _, _, _) = try await makeHome(values: ["projects_enabled": true, "projects_tab_enabled": true])

        await home.loadDashboard()

        XCTAssertTrue(home.uiState.hasProjectsTab)
        XCTAssertFalse(home.uiState.showsProjects, "The tab replaces the Projects card")
        XCTAssertTrue(home.uiState.showsAccountsCard, "The Accounts card is back on the Home")
    }

    func testTheHomeIsUnchangedWithoutTheTab() async throws {
        for values in [["projects_enabled": true], ["projects_enabled": true, "projects_tab_enabled": false]] {
            let (home, _, _, _) = try await makeHome(values: values)

            await home.loadDashboard()

            XCTAssertFalse(home.uiState.hasProjectsTab, "\(values)")
            XCTAssertTrue(home.uiState.showsProjects, "\(values)")
            XCTAssertFalse(home.uiState.showsAccountsCard, "\(values)")
        }
        // projectsTab alone (projects OFF): the Home as with projects OFF.
        let (home, _, _, _) = try await makeHome(values: ["projects_tab_enabled": true])
        await home.loadDashboard()
        XCTAssertFalse(home.uiState.hasProjectsTab)
        XCTAssertFalse(home.uiState.showsProjects)
        XCTAssertTrue(home.uiState.showsAccountsCard)
    }

    func testTheSplitViewKeepsTheProjectsCard() async throws {
        let (home, _, _, _) = try await makeHome(values: ["projects_enabled": true, "projects_tab_enabled": true])
        await home.loadDashboard()

        home.setUsesTabBarLayout(false)
        XCTAssertFalse(home.uiState.hasProjectsTab, "No tab bar, no Projects tab")
        XCTAssertTrue(home.uiState.showsProjects)
        XCTAssertFalse(home.uiState.showsAccountsCard)

        home.setUsesTabBarLayout(true)
        XCTAssertFalse(home.uiState.showsProjects)
        XCTAssertTrue(home.uiState.showsAccountsCard)
    }

    func testTheHomeCardsFollowTheTabFlagLive() async throws {
        let (home, flagChanges, remote, _) = try await makeHome(values: ["projects_enabled": true])
        await home.loadDashboard()
        XCTAssertTrue(home.uiState.showsProjects)
        XCTAssertFalse(home.uiState.showsAccountsCard)

        remote.values = ["projects_enabled": true, "projects_tab_enabled": true]
        flagChanges.send()
        XCTAssertFalse(home.uiState.showsProjects)
        XCTAssertTrue(home.uiState.showsAccountsCard)

        remote.values = ["projects_enabled": true]
        flagChanges.send()
        XCTAssertTrue(home.uiState.showsProjects)
        XCTAssertFalse(home.uiState.showsAccountsCard)
    }

    func testNoCardWithoutAccountsWhateverTheTab() async throws {
        let (home, _, _, storage) = try await makeHome(values: ["projects_enabled": true, "projects_tab_enabled": true])
        try await storage.delete(AccountModel.self, id: StackProjectFixtures.appStore.id)

        await home.loadDashboard()

        XCTAssertTrue(home.uiState.showsAddAccountEmptyState)
        XCTAssertFalse(home.uiState.showsAccountsCard)
        XCTAssertFalse(home.uiState.showsProjects)
    }

    // MARK: - Helpers

    private var suites: [String] = []

    override func tearDown() async throws {
        suites.forEach { UserDefaults().removePersistentDomain(forName: $0) }
        suites = []
        try await super.tearDown()
    }

    private func makeFlags(_ remote: MutableRemoteFeatureValues) -> FeatureFlags {
        let suite = "ProjectsTabTests.\(UUID().uuidString)"
        suites.append(suite)
        return FeatureFlags(defaults: UserDefaults(suiteName: suite) ?? .standard, remoteValues: remote)
    }

    private func makeLiveTabs() -> (RootTabCoordinator, PassthroughSubject<Void, Never>, MutableRemoteFeatureValues) {
        let remote = MutableRemoteFeatureValues()
        let flagChanges = PassthroughSubject<Void, Never>()
        let sut = RootTabCoordinator(analytics: MockAnalyticsTracker(), featureFlags: makeFlags(remote),
                                     flagChanges: flagChanges.eraseToAnyPublisher())
        return (sut, flagChanges, remote)
    }

    private func makeHome(
        values: [String: Bool]
    ) async throws -> (HomeViewModel, PassthroughSubject<Void, Never>, MutableRemoteFeatureValues, MockPersistentStorable) {
        let storage = MockPersistentStorable()
        let center = NotificationCenter()
        let remote = MutableRemoteFeatureValues()
        remote.values = values
        let flagChanges = PassthroughSubject<Void, Never>()
        try await storage.save(StackProjectFixtures.appStore, id: StackProjectFixtures.appStore.id)
        let home = HomeViewModel(
            storage: storage,
            keychain: MockKeyStorable(),
            preferences: MockKeyStorable(),
            syncService: .shared,
            featureFlags: makeFlags(remote),
            notificationCenter: center,
            flagChanges: flagChanges.eraseToAnyPublisher(),
            projectStore: StackProjectStore(storage: storage, notificationCenter: center)
        )
        return (home, flagChanges, remote, storage)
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
