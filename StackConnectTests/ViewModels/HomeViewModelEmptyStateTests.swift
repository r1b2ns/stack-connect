import XCTest
import StackProtocols
@testable import StackConnect

/// The Home "Connect Your Accounts" empty state: shown only once the
/// accounts were read and there are none. Whatever flag `appleIdSignIn`, its
/// one button tracks `home_empty_add_account` and opens the account wizard at
/// the Type step through `HomeCoordinator`.
@MainActor
final class HomeViewModelEmptyStateTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var analytics: MockAnalyticsTracker!
    private var sut: HomeViewModel!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        analytics = MockAnalyticsTracker()
        sut = HomeViewModel(
            storage: storage,
            keychain: MockKeyStorable(),
            preferences: MockKeyStorable(),
            syncService: .shared,
            teamUsersFetcherFactory: { _ in nil },
            analytics: analytics
        )
    }

    override func tearDown() async throws {
        sut = nil
        analytics = nil
        storage = nil
        try await super.tearDown()
    }

    // MARK: - Flag

    func testEmptyStateIsHiddenBeforeTheAccountsAreLoaded() {
        XCTAssertFalse(sut.uiState.hasLoadedAccounts)
        XCTAssertFalse(sut.uiState.showsAddAccountEmptyState)
    }

    func testEmptyStateShowsWithNoAccounts() async {
        await sut.loadDashboard()

        XCTAssertTrue(sut.uiState.hasLoadedAccounts)
        XCTAssertEqual(sut.uiState.accountsSummary.total, 0)
        XCTAssertTrue(sut.uiState.showsAddAccountEmptyState)
    }

    func testEmptyStateIsHiddenWithOneAccount() async throws {
        let account = AccountModel(name: "Team", providerType: .apple)
        try await storage.save(account, id: account.id)

        await sut.loadDashboard()

        XCTAssertEqual(sut.uiState.accountsSummary.total, 1)
        XCTAssertFalse(sut.uiState.showsAddAccountEmptyState)
    }

    func testEmptyStateIsHiddenWithSeveralAccounts() async throws {
        let apple = AccountModel(name: "Team", providerType: .apple)
        let firebase = AccountModel(name: "Project", providerType: .firebase)
        try await storage.save(apple, id: apple.id)
        try await storage.save(firebase, id: firebase.id)

        await sut.loadDashboard()

        XCTAssertEqual(sut.uiState.accountsSummary.total, 2)
        XCTAssertFalse(sut.uiState.showsAddAccountEmptyState)
    }

    // MARK: - Widgets empty state

    func testWidgetsEmptyStateIsHiddenWithNoAccountsAndNoWidgets() async {
        await sut.loadDashboard()
        sut.uiState.widgets = []

        XCTAssertTrue(sut.uiState.showsAddAccountEmptyState)
        XCTAssertFalse(sut.uiState.showsWidgetsEmptyState)
    }

    func testWidgetsEmptyStateShowsWithOneAccountAndNoWidgets() async throws {
        let account = AccountModel(name: "Team", providerType: .apple)
        try await storage.save(account, id: account.id)

        await sut.loadDashboard()
        sut.uiState.widgets = []

        XCTAssertFalse(sut.uiState.showsAddAccountEmptyState)
        XCTAssertTrue(sut.uiState.showsWidgetsEmptyState)
    }

    func testWidgetsEmptyStateShowsBeforeTheAccountsAreLoaded() {
        sut.uiState.widgets = []

        // Same as before the change: no flash of a missing card while loading.
        XCTAssertFalse(sut.uiState.hasLoadedAccounts)
        XCTAssertTrue(sut.uiState.showsWidgetsEmptyState)
    }

    func testConfiguredWidgetsAreKeptWithNoAccounts() async {
        await sut.loadDashboard()
        sut.uiState.widgets = [
            HomeWidgetRegistry.make(for: HomeWidgetConfiguration(kind: .inReview), storage: storage)
        ]

        XCTAssertTrue(sut.uiState.showsAddAccountEmptyState)
        XCTAssertFalse(sut.uiState.widgets.isEmpty)
        XCTAssertFalse(sut.uiState.showsWidgetsEmptyState)
    }

    // MARK: - Call to action

    func testAddFirstAccountTracksTheEmptyStateTapOnHome() {
        let entry = sut.addFirstAccount()

        XCTAssertEqual(entry, .chooseKind)
        XCTAssertEqual(analytics.taps(of: .homeEmptyAddAccount), [.buttonTap(.homeEmptyAddAccount, on: .home)])
        XCTAssertEqual(analytics.trackedEvents.count, 1)
    }

    // MARK: - Call to action per flag (`appleIdSignIn`)

    private func makeSUT(appleIdSignIn: Bool) -> HomeViewModel {
        let suite = "HomeViewModelEmptyStateTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.set(appleIdSignIn, forKey: FeatureFlag.appleIdSignIn.rawValue)
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        return HomeViewModel(
            storage: storage,
            keychain: MockKeyStorable(),
            preferences: MockKeyStorable(),
            syncService: .shared,
            teamUsersFetcherFactory: { _ in nil },
            analytics: analytics,
            featureFlags: FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues())
        )
    }

    func testFlagOnCallToActionOpensTheTypeStep() {
        assertCallToActionOpensTheTypeStep(appleIdSignIn: true)
    }

    func testFlagOffCallToActionOpensTheTypeStep() {
        assertCallToActionOpensTheTypeStep(appleIdSignIn: false)
    }

    /// Same card and entry whatever the flag: no email and password shortcut.
    private func assertCallToActionOpensTheTypeStep(appleIdSignIn: Bool, line: UInt = #line) {
        let sut = makeSUT(appleIdSignIn: appleIdSignIn)

        let entry = sut.addFirstAccount()

        XCTAssertEqual(entry, .chooseKind, line: line)
        XCTAssertEqual(analytics.taps(of: .homeEmptyAddAccount), [.buttonTap(.homeEmptyAddAccount, on: .home)], line: line)
        XCTAssertEqual(analytics.trackedEvents.count, 1, line: line)
    }

    func testCoordinatorPresentsTheWizardAtTheEntryOfTheCallToAction() {
        let coordinator = HomeCoordinator()

        coordinator.presentAddAccount(FirstAccountPrompt.entry)

        XCTAssertEqual(coordinator.addAccountEntry, .chooseKind)
        XCTAssertTrue(coordinator.path.isEmpty)
    }

    func testEmptyStateButtonNameIsStable() {
        XCTAssertEqual(AnalyticsButton.homeEmptyAddAccount.rawValue, "home_empty_add_account")
    }

    func testCoordinatorPresentsTheAccountWizardAtTheTypeStep() {
        let coordinator = HomeCoordinator()
        XCTAssertNil(coordinator.addAccountEntry)

        coordinator.presentAddAccount()

        // Same entry as the accounts list's "+" and its empty state.
        XCTAssertEqual(coordinator.addAccountEntry, .chooseKind)
        XCTAssertTrue(coordinator.path.isEmpty)
    }

    func testCoordinatorDismissesTheAccountWizard() {
        let coordinator = HomeCoordinator()
        coordinator.presentAddAccount()

        coordinator.dismissAddAccount()

        XCTAssertNil(coordinator.addAccountEntry)
    }
    // MARK: - Centered card

    /// No account and nothing else on the Home.
    private func onlyCardState() -> HomeUiState {
        var state = HomeUiState()
        state.hasLoadedAccounts = true
        return state
    }

    func testCardIsCenteredWhenItIsTheOnlyContent() {
        let state = onlyCardState()

        XCTAssertTrue(state.showsAddAccountEmptyState)
        XCTAssertTrue(state.showsCenteredFirstAccountPrompt)
    }

    func testCardIsNotCenteredBeforeTheAccountsAreLoaded() {
        XCTAssertFalse(HomeUiState().showsCenteredFirstAccountPrompt)
    }

    func testCardIsNotCenteredWithAnAccount() async throws {
        let account = AccountModel(name: "Team", providerType: .apple)
        try await storage.save(account, id: account.id)

        await sut.loadDashboard()

        XCTAssertFalse(sut.uiState.showsCenteredFirstAccountPrompt)
    }

    func testCardIsNotCenteredUnderAnyBanner() {
        var syncing = onlyCardState()
        syncing.syncState.isSyncing = true
        XCTAssertFalse(syncing.showsCenteredFirstAccountPrompt, "Sync line")

        var reconnecting = onlyCardState()
        reconnecting.reconnectingAppleIds = ["dev@example.com"]
        XCTAssertFalse(reconnecting.showsCenteredFirstAccountPrompt, "Reconnecting tip")

        var agreements = onlyCardState()
        agreements.pendingAgreementsAccounts = [AccountModel(name: "Team", providerType: .apple)]
        XCTAssertFalse(agreements.showsCenteredFirstAccountPrompt, "Agreements banner")

        var tip = onlyCardState()
        tip.showTipCard = true
        XCTAssertFalse(tip.showsCenteredFirstAccountPrompt, "Tip card")
    }

    func testCardIsCenteredWhenTheSignInAgainBannerHasNothingToShow() {
        var state = onlyCardState()
        state.showSignInAgainBanner = true

        XCTAssertTrue(state.showsCenteredFirstAccountPrompt, "The banner needs expired sign-ins to show")
    }
}
