import Combine
import SwiftUI
import XCTest
@testable import StackConnect

// MARK: - Coordinator

@MainActor
final class RootSplitCoordinatorTests: XCTestCase {

    private var sut: RootSplitCoordinator!

    override func setUp() async throws {
        try await super.setUp()
        sut = RootSplitCoordinator()
    }

    override func tearDown() async throws {
        sut = nil
        try await super.tearDown()
    }

    private let account = AccountModel(id: "acc-1", name: "Northwind", providerType: .apple)

    func testStartsOnDashboardWithEmptyDetail() {
        XCTAssertEqual(sut.selection, .dashboard)
        XCTAssertNil(sut.detailRoute)
        XCTAssertTrue(sut.detailCoordinator.path.isEmpty)
    }

    func testDashboardUsesTwoColumnsAndListsUseThree() {
        XCTAssertFalse(RootSidebarItem.dashboard.usesContentColumn)
        XCTAssertTrue(RootSidebarItem.settings.usesContentColumn)
        XCTAssertTrue(RootSidebarItem.releaseQueue(.inReview).usesContentColumn)
        XCTAssertTrue(RootSidebarItem.account(id: "a", section: .apps).usesContentColumn)
        XCTAssertFalse(RootSidebarItem.account(id: "a", section: .users).usesContentColumn, "Users is a table + inspector")
    }

    func testContentColumnRoutesBecomeDetailRootInsteadOfPushing() {
        sut.select(.account(id: account.id, section: .apps), origin: .sidebar)

        sut.contentCoordinator.navigateToAppList(account)

        XCTAssertEqual(sut.detailRoute, .appList(account))
        XCTAssertTrue(sut.contentCoordinator.path.isEmpty, "The middle column never pushes")
    }

    func testPickingAnotherRowReplacesDetailAndDropsItsStack() {
        sut.select(.settings, origin: .sidebar)
        sut.contentCoordinator.navigateToLicense()
        sut.detailCoordinator.navigateToTipJar()
        XCTAssertEqual(sut.detailCoordinator.path.count, 1)

        sut.contentCoordinator.navigateToAccountsList()

        XCTAssertEqual(sut.detailRoute, .accountsList)
        XCTAssertTrue(sut.detailCoordinator.path.isEmpty)
    }

    func testDetailColumnPushesOnItsOwnStack() {
        sut.select(.settings, origin: .sidebar)
        sut.contentCoordinator.navigateToAccountsList()

        sut.detailCoordinator.navigateToAccountsList()

        XCTAssertEqual(sut.detailRoute, .accountsList)
        XCTAssertEqual(sut.detailCoordinator.path.count, 1)
    }

    func testSelectingAnItemClearsTheDetail() {
        sut.select(.settings, origin: .sidebar)
        sut.contentCoordinator.navigateToLicense()
        sut.detailCoordinator.navigateToTipJar()

        sut.select(.recentReviews, origin: .sidebar)

        XCTAssertEqual(sut.selection, .recentReviews)
        XCTAssertNil(sut.detailRoute)
        XCTAssertTrue(sut.detailCoordinator.path.isEmpty)
    }

    func testReselectingTheSameItemKeepsTheDetail() {
        sut.select(.settings, origin: .sidebar)
        sut.contentCoordinator.navigateToLicense()

        sut.select(.settings, origin: .sidebar)

        XCTAssertEqual(sut.detailRoute, .license)
    }

    func testPopToRootFromEitherColumnReturnsToDashboardAndReloadsAccounts() {
        sut.select(.account(id: account.id, section: .manage), origin: .sidebar)
        sut.contentCoordinator.navigateToLicense()
        let revision = sut.accountsRevision

        sut.contentCoordinator.popToRoot()

        XCTAssertEqual(sut.selection, .dashboard)
        XCTAssertNil(sut.detailRoute)
        XCTAssertEqual(sut.accountsRevision, revision + 1)

        sut.select(.settings, origin: .sidebar)
        sut.detailCoordinator.popToRoot()
        XCTAssertEqual(sut.selection, .dashboard)
        XCTAssertEqual(sut.accountsRevision, revision + 2)
    }

    // MARK: - Deep links

    func testDeepLinkRouteOpensOnTopOfTheDashboard() {
        sut.select(.settings, origin: .sidebar)

        sut.show(.appList(account))

        XCTAssertEqual(sut.selection, .dashboard)
        XCTAssertNil(sut.detailRoute)
        XCTAssertEqual(sut.detailCoordinator.path.count, 1)
    }

    func testDeepLinkReviewsSelectsRecentReviews() {
        sut.showAllReviews()
        XCTAssertEqual(sut.selection, .recentReviews)
    }

    func testDeepLinkNetworkAuditSelectsSettingsAndOpensTheAuditFullWidth() {
        sut.show(.appList(account))

        sut.showNetworkAudit()

        XCTAssertEqual(sut.selection, .settings, "The audit lives in Settings")
        XCTAssertEqual(sut.detailRoute, .networkAudit())
        XCTAssertTrue(sut.detailCoordinator.path.isEmpty, "The audit is the detail root, not pushed")
        XCTAssertEqual(sut.columnVisibility, .detailOnly, "Full width, as from the Settings row")
    }

    func testDeepLinkHandlerOpensNetworkAuditOrFallsBackToTheDashboard() throws {
        let url = try XCTUnwrap(URL(string: "stackconnect://network-audit"))

        HomeDeepLinkHandler(navigator: sut, storage: nil, featureFlags: .testing(networkAudit: true)).handle(url)
        XCTAssertEqual(sut.selection, .settings)
        XCTAssertEqual(sut.detailRoute, .networkAudit())

        HomeDeepLinkHandler(navigator: sut, storage: nil, featureFlags: .testing(networkAudit: false)).handle(url)
        XCTAssertEqual(sut.selection, .dashboard)
        XCTAssertNil(sut.detailRoute)
        XCTAssertEqual(sut.columnVisibility, .automatic, "Leaving the full-width audit brings the columns back")
    }

    func testDeepLinkAccountSectionSelectsItInTheSidebar() {
        sut.showNetworkAudit()

        sut.showAccount(account, section: .certificates, routes: [])

        XCTAssertEqual(sut.selection, .account(id: account.id, section: .certificates))
        XCTAssertNil(sut.detailRoute, "The list fills the middle column; nothing picked yet")
        XCTAssertTrue(sut.detailCoordinator.path.isEmpty)
        XCTAssertEqual(sut.columnVisibility, .automatic, "Leaving the full-width audit brings the columns back")
    }

    func testDeepLinkTestFlightOpensTheAppAsDetailRootAndPushesTestFlight() {
        let app = AppModel(id: "1", name: "Pulse", bundleId: "com.pulse", accountId: account.id)

        HomeDeepLinkHandler(navigator: sut, storage: nil).show(.testFlight(app, account: account))

        XCTAssertEqual(sut.selection, .account(id: account.id, section: .apps))
        XCTAssertEqual(sut.detailRoute, .appDetail(app: app, account: account), "As a row picked in the app list")
        XCTAssertEqual(sut.detailCoordinator.path.count, 1, "TestFlight, over the App Detail")
    }

    func testDeepLinkAccountChooserOpensTheAccountsListOverTheDashboard() {
        sut.select(.settings, origin: .sidebar)

        HomeDeepLinkHandler(navigator: sut, storage: nil).show(.accountChooser)

        XCTAssertEqual(sut.selection, .dashboard)
        XCTAssertEqual(sut.detailCoordinator.path.count, 1)
    }

    func testDeepLinkHomeResetsToDashboard() {
        sut.show(.license)
        sut.showHome()
        XCTAssertEqual(sut.selection, .dashboard)
        XCTAssertTrue(sut.detailCoordinator.path.isEmpty)
    }

    // MARK: - Compact Home coordinator (unchanged behavior)

    func testPlainHomeCoordinatorStillPushesAndPopsToRoot() {
        let home = HomeCoordinator()
        home.navigateToAccountsList()
        home.navigateToLicense()
        XCTAssertEqual(home.path.count, 2)

        home.popToRoot()
        XCTAssertTrue(home.path.isEmpty)

        home.navigateToAccountsList()
        home.show(.license)
        XCTAssertEqual(home.path.count, 1)
    }

    // MARK: - Account sections

    func testAppStoreAccountWithFullRulesOffersEveryTeamTool() {
        XCTAssertEqual(
            RootAccountSection.sections(for: account),
            [.apps, .users, .devices, .certificates, .identifiers, .profiles, .manage]
        )
    }

    func testAppStoreAccountWithoutUsersOrProvisioningHidesThem() {
        let limited = AccountModel(
            name: "Limited",
            providerType: .apple,
            rules: AccountRules(apps: [.view], version: [.view])
        )
        XCTAssertEqual(RootAccountSection.sections(for: limited), [.apps, .manage])
    }

    func testManageTitleIsAccountSettings() {
        XCTAssertEqual(RootAccountSection.manage.title(for: .apple), String(localized: "Account Settings"))
        XCTAssertEqual(RootAccountSection.manage.systemImage, "gearshape")
    }

    /// The gear of a content screen in the middle column opens the account
    /// settings as the detail root.
    func testGearInTheMiddleColumnOpensTheAccountSettingsInTheDetail() {
        sut.select(.account(id: account.id, section: .apps), origin: .sidebar)

        sut.contentCoordinator.navigateToAccountDetail(account)

        XCTAssertEqual(sut.detailRoute, .accountDetail(account))
    }

    func testOtherStoresOfferAppsAndManageOnly() {
        let play = AccountModel(name: "Play", providerType: .googlePlay)
        let firebase = AccountModel(name: "Firebase", providerType: .firebase)
        XCTAssertEqual(RootAccountSection.sections(for: play), [.apps, .manage])
        XCTAssertEqual(RootAccountSection.sections(for: firebase), [.apps, .manage])
    }
}

// MARK: - Sidebar ViewModel

@MainActor
final class RootSidebarViewModelTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var trigger: PassthroughSubject<Void, Never>!
    private var sut: RootSidebarViewModel!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        trigger = PassthroughSubject()
        sut = RootSidebarViewModel(
            storage: storage,
            reloadTrigger: trigger.eraseToAnyPublisher(),
            queueCounter: { widget in widget.kind == .inReview ? 6 : 2 },
            featureFlags: .googlePlayOn
        )
    }

    override func tearDown() async throws {
        sut = nil
        trigger = nil
        storage = nil
        try await super.tearDown()
    }

    func testGroupsAccountsByStoreInSidebarOrderSortedByName() async throws {
        let accounts = [
            AccountModel(id: "1", name: "zeta", providerType: .apple),
            AccountModel(id: "2", name: "Alpha", providerType: .apple),
            AccountModel(id: "3", name: "fire", providerType: .firebase),
            AccountModel(id: "4", name: "play", providerType: .googlePlay)
        ]
        for account in accounts {
            try await storage.save(account, id: account.id)
        }

        await sut.load()

        let sections = sut.uiState.providerSections
        XCTAssertEqual(sections.map(\.provider), [.apple, .googlePlay, .firebase, .github, .gitlab, .azureDevOps])
        XCTAssertEqual(sections[0].accounts.map(\.name), ["Alpha", "zeta"])
        XCTAssertEqual(sections[1].accounts.map(\.id), ["4"])
        XCTAssertEqual(sections[2].accounts.map(\.id), ["3"])
        XCTAssertTrue(sut.uiState.hasLoaded)
    }

    private func makeSidebar(featureFlags: FeatureFlags) -> RootSidebarViewModel {
        RootSidebarViewModel(
            storage: storage,
            reloadTrigger: trigger.eraseToAnyPublisher(),
            queueCounter: { _ in 0 },
            featureFlags: featureFlags
        )
    }

    /// Regression: `googlePlayAccounts` OFF only gates new accounts. A stored
    /// Google Play account keeps its section, without "Add Account".
    func testKeepsTheGooglePlaySectionOfAStoredAccountWithTheFlagOff() async throws {
        let off = makeSidebar(featureFlags: .googlePlayOff)
        let play = AccountModel(id: "play", name: "play", providerType: .googlePlay)
        try await storage.save(play, id: play.id)
        try await storage.save(AccountModel(id: "asc", name: "asc", providerType: .apple), id: "asc")

        await off.load()

        let sections = off.uiState.providerSections
        XCTAssertEqual(sections.map(\.provider), [.apple, .googlePlay, .firebase, .github, .gitlab, .azureDevOps])
        XCTAssertEqual(sections[1].accounts.map(\.id), ["play"])
        XCTAssertFalse(sections[1].canAddAccounts, "No new Google Play account while the flag is OFF")
        XCTAssertTrue(sections[0].canAddAccounts)
        XCTAssertEqual(off.account(id: "play")?.id, "play")
    }

    func testNoGooglePlaySectionWithoutGooglePlayAccountsWhileTheFlagIsOff() async throws {
        let off = makeSidebar(featureFlags: .googlePlayOff)
        try await storage.save(AccountModel(id: "asc", name: "asc", providerType: .apple), id: "asc")

        await off.load()

        XCTAssertEqual(off.uiState.providerSections.map(\.provider), [.apple, .firebase, .github, .gitlab, .azureDevOps])
    }

    func testFlagOnKeepsAnAddableGooglePlaySectionWithoutAccounts() async {
        await sut.load()

        let play = sut.uiState.providerSections.first { $0.provider == .googlePlay }
        XCTAssertEqual(play?.accounts, [])
        XCTAssertEqual(play?.canAddAccounts, true)
    }

    func testEmptyStorageKeepsOneEmptySectionPerStore() async {
        await sut.load()

        XCTAssertEqual(sut.uiState.providerSections.count, ProviderType.allCases.count, "Stores and code hosts")
        XCTAssertTrue(sut.uiState.providerSections.allSatisfy { $0.accounts.isEmpty })
    }

    func testStorageFailureShowsNoAccountsWithoutCrashing() async {
        await storage.failFetchAll(AccountModel.self)

        await sut.load()

        XCTAssertTrue(sut.uiState.providerSections.allSatisfy { $0.accounts.isEmpty })
        XCTAssertTrue(sut.uiState.hasLoaded)
    }

    func testQueueCountsComeFromTheQueueWidgets() async {
        await sut.load()

        XCTAssertEqual(sut.uiState.queueCounts[.inReview], 6)
        XCTAssertEqual(sut.uiState.queueCounts[.awaitingRelease], 2)
        XCTAssertEqual(sut.widget(for: .inReview).kind, .inReview)
        XCTAssertEqual(sut.widget(for: .awaitingRelease).kind, .awaitingRelease)
    }

    func testAccountLookupById() async throws {
        let account = AccountModel(id: "acc", name: "Northwind", providerType: .googlePlay)
        try await storage.save(account, id: account.id)

        await sut.load()

        XCTAssertEqual(sut.account(id: "acc")?.name, "Northwind")
        XCTAssertNil(sut.account(id: "missing"))
    }

    func testReloadTriggerReloadsTheAccounts() async throws {
        await sut.load()
        let account = AccountModel(id: "new", name: "New", providerType: .apple)
        try await storage.save(account, id: account.id)

        let expectation = expectation(description: "reloaded")
        let cancellable = sut.$uiState
            .filter { $0.providerSections.first?.accounts.isEmpty == false }
            .first()
            .sink { _ in expectation.fulfill() }

        trigger.send(())

        await fulfillment(of: [expectation], timeout: 2)
        cancellable.cancel()
        XCTAssertNotNil(sut.account(id: "new"))
    }
}
