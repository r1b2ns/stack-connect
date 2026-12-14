import SwiftUI
import StackProtocols
import XCTest
@testable import StackConnect

/// The compact-width root: Accounts / Settings tabs, their stacks, deep links
/// and the tab bar `navigate` action.
@MainActor
final class RootTabCoordinatorTests: XCTestCase {

    private var analytics: MockAnalyticsTracker!
    private var sut: RootTabCoordinator!

    private let account = AccountModel(id: "acc-1", name: "Northwind", providerType: .apple)

    override func setUp() async throws {
        try await super.setUp()
        analytics = MockAnalyticsTracker()
        sut = RootTabCoordinator(analytics: analytics)
    }

    override func tearDown() async throws {
        sut = nil
        analytics = nil
        try await super.tearDown()
    }

    // MARK: - Tabs

    func testStartsOnAccountsWithEmptyStacks() {
        XCTAssertEqual(sut.selection, .accounts)
        XCTAssertTrue(sut.accountsCoordinator.path.isEmpty)
        XCTAssertTrue(sut.settingsCoordinator.path.isEmpty)
        XCTAssertFalse(sut.accountsCoordinator === sut.settingsCoordinator, "Each tab has its own stack")
    }

    func testTabsKeepTheirOwnStacks() {
        sut.accountsCoordinator.navigateToAccountsList()
        sut.select(.settings)
        sut.settingsCoordinator.navigateToAccountsList()
        sut.settingsCoordinator.navigateToLicense()

        XCTAssertEqual(sut.selection, .settings)
        XCTAssertEqual(sut.accountsCoordinator.path.count, 1)
        XCTAssertEqual(sut.settingsCoordinator.path.count, 2)

        sut.select(.accounts)
        XCTAssertEqual(sut.accountsCoordinator.path.count, 1, "Switching tabs keeps each stack")
        XCTAssertEqual(sut.settingsCoordinator.path.count, 2)
    }

    func testTabsHaveTitlesAndSymbols() {
        XCTAssertEqual(RootTab.allCases, [.accounts, .projects, .authenticator, .settings])
        XCTAssertEqual(RootTab.authenticator.systemImage, "lock.shield")
        XCTAssertEqual(RootTab.settings.systemImage, "gearshape")
        for tab in RootTab.allCases {
            XCTAssertFalse(tab.title.isEmpty)
            XCTAssertFalse(tab.systemImage.isEmpty)
        }
    }

    // MARK: - Pop to root

    func testPopToRootFromSettingsUnwindsBothStacks() {
        sut.accountsCoordinator.navigateToAccountsList()
        sut.accountsCoordinator.navigateToAppList(account)
        sut.select(.settings)
        sut.settingsCoordinator.navigateToAccountsList()
        sut.settingsCoordinator.navigateToAccountSettings(account)

        // Delete All Accounts / deleting an account from Settings.
        sut.settingsCoordinator.popToRoot()

        XCTAssertTrue(sut.settingsCoordinator.path.isEmpty)
        XCTAssertTrue(sut.accountsCoordinator.path.isEmpty, "No tab keeps screens of a deleted account")
        XCTAssertEqual(sut.selection, .settings, "Stays on the tab the user is on")
    }

    func testPopToRootFromAccountsUnwindsBothStacks() {
        sut.settingsCoordinator.navigateToAccountsList()
        sut.accountsCoordinator.navigateToAccountDetail(account)

        sut.accountsCoordinator.popToRoot()

        XCTAssertTrue(sut.accountsCoordinator.path.isEmpty)
        XCTAssertTrue(sut.settingsCoordinator.path.isEmpty)
    }

    // MARK: - Deep links

    func testDeepLinkRouteSwitchesToAccountsAndOpensOnTopOfHome() {
        sut.select(.settings)
        sut.accountsCoordinator.navigateToLicense()
        sut.settingsCoordinator.navigateToAccountsList()

        sut.show(.appList(account))

        XCTAssertEqual(sut.selection, .accounts)
        XCTAssertEqual(sut.accountsCoordinator.path.count, 1)
        XCTAssertEqual(sut.settingsCoordinator.path.count, 1, "The Settings stack is left alone")
    }

    func testDeepLinkReviewsSwitchesToAccounts() {
        sut.select(.settings)

        sut.showAllReviews()

        XCTAssertEqual(sut.selection, .accounts)
        XCTAssertEqual(sut.accountsCoordinator.path.count, 1)
    }

    func testDeepLinkHomeSwitchesToAccountsRoot() {
        sut.accountsCoordinator.navigateToAccountsList()
        sut.select(.settings)

        sut.showHome()

        XCTAssertEqual(sut.selection, .accounts)
        XCTAssertTrue(sut.accountsCoordinator.path.isEmpty)
    }

    func testDeepLinkHandlerRoutesHomeAndReviewsThroughTheTabs() throws {
        let handler = HomeDeepLinkHandler(navigator: sut, storage: nil)
        sut.select(.settings)

        handler.handle(try XCTUnwrap(URL(string: "stackconnect://reviews")))
        XCTAssertEqual(sut.selection, .accounts)
        XCTAssertEqual(sut.accountsCoordinator.path.count, 1)

        sut.select(.settings)
        handler.handle(try XCTUnwrap(URL(string: "stackconnect://home")))
        XCTAssertEqual(sut.selection, .accounts)
        XCTAssertTrue(sut.accountsCoordinator.path.isEmpty)
    }

    func testDeepLinkAccountSectionOpensItsListOnTopOfHomeThenTheRoutes() {
        let app = AppModel(id: "1", name: "Pulse", bundleId: "com.pulse", accountId: account.id)
        sut.select(.settings)
        sut.accountsCoordinator.navigateToLicense()
        sut.settingsCoordinator.navigateToAccountsList()

        sut.showAccount(account, section: .apps, routes: [
            .appDetail(app: app, account: account),
            .testFlight(appId: app.id, account: account)
        ])

        XCTAssertEqual(sut.selection, .accounts)
        XCTAssertEqual(sut.accountsCoordinator.path.count, 3, "App List › App Detail › TestFlight")
        XCTAssertEqual(sut.settingsCoordinator.path.count, 1, "The Settings stack is left alone")
    }

    func testCompactRoutesOfTheAccountSections() {
        let firebase = AccountModel(id: "fb", name: "Firebase", providerType: .firebase)
        XCTAssertEqual(RootAccountSection.apps.compactRoute(for: account), .appList(account))
        XCTAssertEqual(RootAccountSection.apps.compactRoute(for: firebase), .firebaseProjectList(firebase))
        XCTAssertEqual(RootAccountSection.certificates.compactRoute(for: account), .certificatesList(account))
        XCTAssertNil(RootAccountSection.users.compactRoute(for: account), "Users has no screen of its own on iPhone")
        XCTAssertEqual(RootAccountSection.manage.compactRoute(for: account), .accountDetail(account),
                       "The `manage` link opens the account settings")
    }

    func testDeepLinkLandingsOpenInTheAppsTab() {
        let handler = HomeDeepLinkHandler(navigator: sut, storage: nil)

        sut.select(.settings)
        handler.show(.accountChooser)
        XCTAssertEqual(sut.selection, .accounts)
        XCTAssertEqual(sut.accountsCoordinator.path.count, 1, "The accounts list")

        handler.show(.accountSection(account, .certificates))
        XCTAssertEqual(sut.accountsCoordinator.path.count, 1, "The certificates list, on top of Home")

        let project = FirebaseProjectModel(id: "p", displayName: "p", projectId: "p")
        let firebase = AccountModel(id: "fb", name: "Firebase", providerType: .firebase)
        handler.show(.remoteConfig(project, account: firebase))
        XCTAssertEqual(sut.accountsCoordinator.path.count, 2, "Projects › Remote Config")

        handler.show(.home)
        XCTAssertTrue(sut.accountsCoordinator.path.isEmpty)
    }

    func testDeepLinkEntryPointWithoutAccountsOpensTheHome() async throws {
        let storage = MockPersistentStorable()
        let handler = HomeDeepLinkHandler(navigator: sut, storage: storage, featureFlags: .googlePlayOff)
        sut.accountsCoordinator.navigateToLicense()
        sut.select(.settings)

        await handler.openLanding(for: .certificates)

        XCTAssertEqual(sut.selection, .accounts)
        XCTAssertTrue(sut.accountsCoordinator.path.isEmpty)
    }

    func testDeepLinkTestFlightWithOneAppOpensItsTestFlight() async throws {
        let storage = MockPersistentStorable()
        try await storage.save(account, id: account.id)
        let app = AppModel(id: "1", name: "Pulse", bundleId: "com.pulse", accountId: account.id)
        try await storage.save(app, id: "\(account.id).\(app.id)")
        let handler = HomeDeepLinkHandler(navigator: sut, storage: storage, featureFlags: .googlePlayOff)

        await handler.openLanding(for: .testFlight)

        XCTAssertEqual(sut.selection, .accounts)
        XCTAssertEqual(sut.accountsCoordinator.path.count, 3)
    }

    func testDeepLinkNetworkAuditOpensOnTopOfSettings() {
        sut.settingsCoordinator.navigateToAccountsList()
        sut.settingsCoordinator.navigateToLicense()
        sut.accountsCoordinator.navigateToAccountsList()

        sut.showNetworkAudit()

        XCTAssertEqual(sut.selection, .settings, "The audit lives in Settings")
        XCTAssertEqual(sut.settingsCoordinator.path.count, 1, "Settings › Audit, so Back returns to Settings")
        XCTAssertEqual(sut.accountsCoordinator.path.count, 1, "The Apps stack is left alone")
    }

    func testDeepLinkHandlerOpensNetworkAuditInSettings() throws {
        let handler = HomeDeepLinkHandler(navigator: sut, storage: nil, featureFlags: .testing(networkAudit: true))

        handler.handle(try XCTUnwrap(URL(string: "stackconnect://network-audit")))

        XCTAssertEqual(sut.selection, .settings)
        XCTAssertEqual(sut.settingsCoordinator.path.count, 1)
        XCTAssertTrue(sut.accountsCoordinator.path.isEmpty)
    }

    func testDeepLinkNetworkAuditFallsBackToHomeWhileTheFlagIsOff() throws {
        let handler = HomeDeepLinkHandler(navigator: sut, storage: nil, featureFlags: .testing(networkAudit: false))
        sut.accountsCoordinator.navigateToAccountsList()
        sut.select(.settings)

        handler.handle(try XCTUnwrap(URL(string: "stackconnect://network-audit")))

        XCTAssertEqual(sut.selection, .accounts)
        XCTAssertTrue(sut.accountsCoordinator.path.isEmpty)
        XCTAssertTrue(sut.settingsCoordinator.path.isEmpty, "No audit screen while it is unavailable")
    }

    // MARK: - Analytics

    func testTabSelectionSendsOneNavigateActionWithTabBarOrigin() {
        sut.select(.settings)

        XCTAssertEqual(analytics.trackedEvents, [
            AnalyticsEvent(name: "action", parameters: [
                "action_name": .string("navigate"),
                "destination": .string("settings"),
                "source": .string("tab_bar")
            ])
        ], "No screen_name, no account data")

        sut.select(.accounts)
        XCTAssertEqual(analytics.actions(of: .navigate).last?.parameters["destination"], .string("dashboard"))
    }

    func testReselectingAndDeepLinksAreNotTracked() {
        sut.select(.accounts)
        sut.show(.license)
        sut.showAllReviews()
        sut.showNetworkAudit()
        sut.showHome()
        sut.settingsCoordinator.popToRoot()

        XCTAssertTrue(analytics.actions(of: .navigate).isEmpty)
    }

    // MARK: - Authenticator (flag)

    func testAuthenticatorTabOnlyWithItsFlag() {
        XCTAssertEqual(RootTab.available(featureFlags: Self.flags(authenticator: false)), [.accounts, .settings])
        XCTAssertEqual(RootTab.available(featureFlags: Self.flags(authenticator: true)), [.accounts, .authenticator, .settings])
    }

    func testProjectsComesRightAfterAppsBeforeTheAuthenticatorWhenBothFlagsAreOn() {
        XCTAssertEqual(
            RootTab.available(featureFlags: Self.flags(authenticator: true, projects: true)),
            [.accounts, .projects, .authenticator, .settings]
        )
        let sut = RootTabCoordinator(analytics: MockAnalyticsTracker(), featureFlags: Self.flags(authenticator: true, projects: true))
        XCTAssertEqual(sut.tabs, [.accounts, .projects, .authenticator, .settings])
    }

    func testHiddenAuthenticatorTabCannotBeSelected() {
        let sut = RootTabCoordinator(analytics: MockAnalyticsTracker(), featureFlags: Self.flags(authenticator: false))

        sut.select(.authenticator)

        XCTAssertEqual(sut.selection, .accounts)
    }

    func testAuthenticatorTabKeepsItsOwnStack() {
        let sut = RootTabCoordinator(analytics: MockAnalyticsTracker(), featureFlags: Self.flags(authenticator: true))

        sut.select(.authenticator)
        sut.authenticatorCoordinator.navigateToAuthenticator(.account(id: UUID()))

        XCTAssertEqual(sut.selection, .authenticator)
        XCTAssertEqual(sut.authenticatorCoordinator.path.count, 1)
        XCTAssertTrue(sut.accountsCoordinator.path.isEmpty)
        XCTAssertEqual(RootTab.authenticator.analyticsDestination, .authenticator)
    }

    // MARK: - Projects (flag)

    func testProjectsTabOnlyWithItsFlagBetweenAppsAndSettings() {
        XCTAssertEqual(RootTab.available(featureFlags: Self.flags(projects: false)), [.accounts, .settings])
        XCTAssertEqual(RootTab.available(featureFlags: Self.flags(projects: true)), [.accounts, .projects, .settings])
                XCTAssertEqual(RootTab.projects.systemImage, "square.grid.2x2")
        XCTAssertEqual(RootTab.projects.analyticsDestination, .projects)
    }

    func testProjectsFlagIsRemoteAndOffByDefault() {
        XCTAssertFalse(FeatureFlag.projects.defaultValue)
        XCTAssertEqual(FeatureFlag.projects.rawValue, "featureFlag.projects")
        XCTAssertEqual(FeatureFlag.projects.remoteConfigKey, "projects_enabled")

        let suite = "RootTabCoordinatorTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        XCTAssertFalse(FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues()).isEnabled(.projects))
        XCTAssertTrue(FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues(values: ["projects_enabled": true])).isEnabled(.projects))
    }

    func testHiddenProjectsTabCannotBeSelected() {
        let sut = RootTabCoordinator(analytics: MockAnalyticsTracker(), featureFlags: Self.flags(projects: false))

        sut.select(.projects)

        XCTAssertEqual(sut.selection, .accounts)
    }

    func testProjectsTabKeepsItsOwnStack() {
        let sut = RootTabCoordinator(analytics: MockAnalyticsTracker(), featureFlags: Self.flags(projects: true))

        sut.select(.projects)
        sut.projectsCoordinator.navigateToProjects(.project(id: UUID()))

        XCTAssertEqual(sut.selection, .projects)
        XCTAssertEqual(sut.projectsCoordinator.path.count, 1)
        XCTAssertTrue(sut.accountsCoordinator.path.isEmpty)
    }

    private static func flags(authenticator: Bool = false, projects: Bool = false) -> FeatureFlags {
        let suite = "RootTabCoordinatorTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        defaults.set(authenticator, forKey: FeatureFlag.authenticator.rawValue)
        defaults.set(projects, forKey: FeatureFlag.projects.rawValue)
        return FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues())
    }

    // MARK: - Account settings (the gear)

    /// The gear of every provider's content screen (apps, projects,
    /// repositories) pushes the account settings on the current tab.
    func testGearOfEveryProviderOpensTheAccountSettings() {
        for provider in [ProviderType.apple, .googlePlay, .firebase, .github, .gitlab, .azureDevOps] {
            let account = AccountModel(id: "acc-\(provider.rawValue)", name: provider.rawValue, providerType: provider)
            var routes: [HomeRoute] = []
            let home = HomeCoordinator(routeHandler: { routes.append($0) })

            home.navigateToAccountDetail(account)

            XCTAssertEqual(routes, [.accountDetail(account)], provider.rawValue)
        }
        XCTAssertEqual(StackAccountSettingsButton.accessibilityIdentifier, "accountSettingsButton")
    }

    /// Both entry points (Home's accounts card, Settings › Accounts) push
    /// the one accounts list.
    func testHomeAndSettingsPushTheSameAccountsList() {
        var routes: [HomeRoute] = []
        sut.accountsCoordinator.routeHandler = { routes.append($0) }
        sut.settingsCoordinator.routeHandler = { routes.append($0) }

        sut.accountsCoordinator.navigateToAccountsList()
        sut.settingsCoordinator.navigateToAccountsList()

        XCTAssertEqual(routes, [.accountsList, .accountsList])
    }
}
