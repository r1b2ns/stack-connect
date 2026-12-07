import XCTest
import StackProtocols
@testable import StackConnect

/// The Home "Connect your first account" empty state: shown only once the
/// accounts were read and there are none. With flag `appleIdSignIn` OFF its
/// button tracks `home_empty_add_account` and opens the account wizard at the
/// Type step through `HomeCoordinator`; with it ON it leads with email and
/// password (`home_empty_email_password`), plus an API key
/// (`home_empty_api_key`) and other accounts (`home_empty_other_account`).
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
        let entry = sut.addFirstAccount(.addAccount)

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

    func testFlagOffKeepsTheAddAccountCard() {
        let sut = makeSUT(appleIdSignIn: false)

        XCTAssertFalse(sut.uiState.firstAccountPrompt.offersEmailAndPassword)
        XCTAssertEqual(sut.uiState.firstAccountPrompt.actions, [.addAccount])
    }

    func testFlagOnLeadsWithEmailAndPasswordThenApiKeyAndOtherAccounts() {
        let sut = makeSUT(appleIdSignIn: true)

        XCTAssertTrue(sut.uiState.firstAccountPrompt.offersEmailAndPassword)
        XCTAssertEqual(sut.uiState.firstAccountPrompt.actions, [.emailAndPassword, .apiKey, .otherAccount])
    }

    func testEmailAndPasswordOpensTheWizardOnItsCredentialsAndTracksIt() {
        let sut = makeSUT(appleIdSignIn: true)

        let entry = sut.addFirstAccount(.emailAndPassword)

        XCTAssertEqual(entry, .method(.provider(.apple), .appleIdSignIn))
        XCTAssertEqual(analytics.taps(of: .homeEmptyEmailPassword), [.buttonTap(.homeEmptyEmailPassword, on: .home)])
        XCTAssertEqual(analytics.trackedEvents.count, 1)
    }

    func testApiKeyOpensAppStoreConnectsMethodStepAndTracksIt() {
        let sut = makeSUT(appleIdSignIn: true)

        let entry = sut.addFirstAccount(.apiKey)

        XCTAssertEqual(entry, .kind(.provider(.apple)))
        XCTAssertEqual(analytics.taps(of: .homeEmptyApiKey), [.buttonTap(.homeEmptyApiKey, on: .home)])
    }

    func testOtherAccountOpensTheTypeStepAndTracksIt() {
        let sut = makeSUT(appleIdSignIn: true)

        let entry = sut.addFirstAccount(.otherAccount)

        XCTAssertEqual(entry, .chooseKind)
        XCTAssertEqual(analytics.taps(of: .homeEmptyOtherAccount), [.buttonTap(.homeEmptyOtherAccount, on: .home)])
    }

    func testNewEmptyStateButtonNamesAreStable() {
        XCTAssertEqual(AnalyticsButton.homeEmptyEmailPassword.rawValue, "home_empty_email_password")
        XCTAssertEqual(AnalyticsButton.homeEmptyApiKey.rawValue, "home_empty_api_key")
        XCTAssertEqual(AnalyticsButton.homeEmptyOtherAccount.rawValue, "home_empty_other_account")
    }

    func testCoordinatorPresentsTheWizardAtTheEntryOfTheAction() {
        let coordinator = HomeCoordinator()

        coordinator.presentAddAccount(FirstAccountAction.emailAndPassword.entry)

        XCTAssertEqual(coordinator.addAccountEntry, .method(.provider(.apple), .appleIdSignIn))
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
}
