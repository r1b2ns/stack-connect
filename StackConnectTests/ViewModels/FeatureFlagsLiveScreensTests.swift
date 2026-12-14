import Combine
import SwiftUI
import XCTest
@testable import StackConnect

/// Screens follow a Remote Config change in place (`FeatureFlagsStore.changes`):
/// the tab bar, the split view sidebar and its selection, Settings, the CI
/// actions, the pull request list and the account wizard. A gated screen that
/// disappears while shown falls back gracefully; unrelated changes leave the
/// navigation alone.
@MainActor
final class FeatureFlagsLiveScreensTests: XCTestCase {

    private var remote: MutableRemoteFeatureValues!
    private var flagChanges: PassthroughSubject<Void, Never>!
    private var flags: FeatureFlags!
    private var suites: [String] = []

    override func setUp() async throws {
        try await super.setUp()
        remote = MutableRemoteFeatureValues()
        flagChanges = PassthroughSubject()
        let suite = "FeatureFlagsLiveScreensTests.\(UUID().uuidString)"
        suites.append(suite)
        // No stored value: every remote flag is driven by `remote`.
        flags = FeatureFlags(defaults: UserDefaults(suiteName: suite) ?? .standard, remoteValues: remote)
    }

    override func tearDown() async throws {
        for suite in suites { UserDefaults().removePersistentDomain(forName: suite) }
        suites = []
        remote = nil
        flagChanges = nil
        flags = nil
        try await super.tearDown()
    }

    /// Remote Config activated `values`.
    private func publish(_ values: [String: Bool]) {
        remote.values = values
        flagChanges.send()
    }

    private var changes: AnyPublisher<Void, Never> { flagChanges.eraseToAnyPublisher() }

    // MARK: - Tab bar

    private func makeTabs() -> RootTabCoordinator {
        RootTabCoordinator(analytics: MockAnalyticsTracker(), featureFlags: flags, flagChanges: changes)
    }

    func testTabsAppearWhenTheirFlagsTurnOn() {
        let sut = makeTabs()
        XCTAssertEqual(sut.tabs, [.accounts, .settings])

        publish(["projects_enabled": true, "authenticator_enabled": true])

        XCTAssertEqual(sut.tabs, [.accounts, .projects, .authenticator, .settings])
        sut.select(.projects)
        XCTAssertEqual(sut.selection, .projects)
    }

    func testSelectedTabTurnedOffFallsBackToTheFirstTabAndUnwindsItsStack() {
        remote.values = ["authenticator_enabled": true]
        let sut = makeTabs()
        sut.select(.authenticator)
        sut.authenticatorCoordinator.navigateToAuthenticator(.account(id: UUID()))
        sut.settingsCoordinator.navigateToAccountsList()

        publish([:])

        XCTAssertEqual(sut.tabs, [.accounts, .settings])
        XCTAssertEqual(sut.selection, .accounts)
        XCTAssertTrue(sut.authenticatorCoordinator.path.isEmpty)
        XCTAssertEqual(sut.settingsCoordinator.path.count, 1, "Another tab's stack is left alone")
    }

    func testTodayFlipSwitchesTheFirstTabAndUnwindsOnlyItsStack() {
        let sut = makeTabs()
        sut.accountsCoordinator.navigateToAccountsList()
        sut.settingsCoordinator.navigateToAccountsList()
        XCTAssertEqual(sut.title(for: .accounts), String(localized: "Apps"))

        publish(["today_enabled": true])

        XCTAssertTrue(sut.showsToday)
        XCTAssertEqual(sut.systemImage(for: .accounts), "sun.max")
        XCTAssertTrue(sut.accountsCoordinator.path.isEmpty)
        XCTAssertEqual(sut.settingsCoordinator.path.count, 1)
    }

    func testUnrelatedFlagChangeKeepsSelectionAndStacks() {
        remote.values = ["projects_enabled": true]
        let sut = makeTabs()
        sut.select(.projects)
        sut.accountsCoordinator.navigateToAccountsList()

        publish(["projects_enabled": true, "google_play_accounts_enabled": true])

        XCTAssertEqual(sut.selection, .projects)
        XCTAssertEqual(sut.accountsCoordinator.path.count, 1)
    }

    // MARK: - Split view

    func testSidebarFollowsTheFlags() async {
        let sut = RootSidebarViewModel(
            storage: MockPersistentStorable(),
            reloadTrigger: Empty().eraseToAnyPublisher(),
            queueCounter: { _ in 0 },
            featureFlags: flags,
            notificationCenter: NotificationCenter(),
            flagChanges: changes
        )
        XCTAssertFalse(sut.uiState.showsAuthenticator)
        XCTAssertFalse(sut.uiState.features.addableProviders.contains(.googlePlay))

        publish(["authenticator_enabled": true, "projects_enabled": true, "today_enabled": true,
                 "google_play_accounts_enabled": true])
        await sut.load()

        XCTAssertTrue(sut.uiState.showsAuthenticator)
        XCTAssertTrue(sut.uiState.showsProjects)
        XCTAssertTrue(sut.uiState.showsToday)
        XCTAssertTrue(sut.uiState.features.addableProviders.contains(.googlePlay))
    }

    func testSplitSelectionTurnedOffFallsBackToTheDashboard() {
        let sut = RootSplitCoordinator(analytics: MockAnalyticsTracker())
        let on = RootSidebarFeatures(showsAuthenticator: true, showsProjects: true, showsToday: false, addableProviders: [.apple, .googlePlay])
        sut.sidebarFeaturesDidChange(on)

        sut.select(.project(id: UUID()), origin: .sidebar)
        sut.sidebarFeaturesDidChange(RootSidebarFeatures(showsAuthenticator: true, showsProjects: false, addableProviders: [.apple, .googlePlay]))
        XCTAssertEqual(sut.selection, .dashboard)

        sut.select(.authenticator, origin: .sidebar)
        sut.sidebarFeaturesDidChange(RootSidebarFeatures(showsAuthenticator: false, addableProviders: [.apple, .googlePlay]))
        XCTAssertEqual(sut.selection, .dashboard)

        sut.select(.addAccount(.googlePlay), origin: .sidebar)
        sut.sidebarFeaturesDidChange(RootSidebarFeatures(addableProviders: [.apple]))
        XCTAssertEqual(sut.selection, .dashboard)
    }

    func testSplitSelectionStaysOnAnUnrelatedFlagChange() {
        let sut = RootSplitCoordinator(analytics: MockAnalyticsTracker())
        sut.sidebarFeaturesDidChange(RootSidebarFeatures(showsAuthenticator: true, addableProviders: [.apple]))
        sut.select(.settings, origin: .sidebar)
        sut.showInDetail(.networkAudit)

        sut.sidebarFeaturesDidChange(RootSidebarFeatures(showsAuthenticator: false, addableProviders: [.apple]))

        XCTAssertEqual(sut.selection, .settings)
        XCTAssertEqual(sut.detailRoute, .networkAudit)
    }

    func testDeletedProjectWithTheFlagOffGoesToTheDashboardNotTheList() {
        let sut = RootSplitCoordinator(analytics: MockAnalyticsTracker())
        sut.sidebarFeaturesDidChange(RootSidebarFeatures(showsProjects: true))
        sut.select(.project(id: UUID()), origin: .sidebar)
        sut.sidebarFeaturesDidChange(RootSidebarFeatures(showsProjects: false))
        sut.select(.project(id: UUID()), origin: .sidebar)

        sut.projectsDidReload(ids: [])

        XCTAssertEqual(sut.selection, .dashboard)
    }

    // MARK: - Settings

    func testSettingsAuthenticatorRowFollowsTheFlag() {
        let suite = "FeatureFlagsLiveScreensTests.settings.\(UUID().uuidString)"
        suites.append(suite)
        let sut = SettingsViewModel(
            storage: MockPersistentStorable(),
            keychain: MockKeyStorable(),
            appSettings: AppSettings(defaults: UserDefaults(suiteName: suite) ?? .standard),
            analytics: MockAnalyticsTracker(),
            featureFlags: flags,
            notificationCenter: NotificationCenter(),
            flagChanges: changes
        )
        XCTAssertFalse(sut.uiState.showsAuthenticator)

        publish(["authenticator_enabled": true])
        XCTAssertTrue(sut.uiState.showsAuthenticator)

        publish([:])
        XCTAssertFalse(sut.uiState.showsAuthenticator)
    }

    func testAccountsListFirstAccountPromptFollowsTheFlag() {
        let sut = AccountsListViewModel(
            storage: MockPersistentStorable(),
            keychain: MockKeyStorable(),
            analytics: MockAnalyticsTracker(),
            featureFlags: flags,
            notificationCenter: NotificationCenter(),
            flagChanges: changes
        )
        // Compiled default: ON in Debug (the test host).
        publish(["apple_id_sign_in_enabled": false])
        XCTAssertFalse(sut.uiState.firstAccountPrompt.offersEmailAndPassword)

        publish(["apple_id_sign_in_enabled": true])
        XCTAssertTrue(sut.uiState.firstAccountPrompt.offersEmailAndPassword)

        publish(["apple_id_sign_in_enabled": false])
        XCTAssertFalse(sut.uiState.firstAccountPrompt.offersEmailAndPassword)
    }

    // MARK: - Code navigation

    func testCIActionButtonsFollowTheFlags() {
        let runner = CodeCIActionRunner(
            account: CodeHostFixtures.account(.github, id: "gh-1"),
            repository: CodeHostFixtures.repository(path: "octo/hello", id: "1", branch: "main"),
            featureFlags: flags,
            keychain: MockKeyStorable(),
            analytics: MockAnalyticsTracker(),
            accessCache: CodeHostWriteAccessCache(notificationCenter: NotificationCenter())
        )
        let sut = CodeCIActionCenter(runner: runner, screen: .codeRuns, flagChanges: changes)
        XCTAssertFalse(sut.state.isEnabled)

        publish(["code_browsing_enabled": true, "code_host_ci_writes_enabled": true])
        XCTAssertTrue(sut.state.isEnabled)
        XCTAssertTrue(runner.isEnabled)

        publish(["code_browsing_enabled": true])
        XCTAssertFalse(sut.state.isEnabled, "CI writes OFF: the buttons go")
    }

    func testPullRequestListReviewsFollowCodeBrowsing() {
        remote.values = ["code_browsing_enabled": true]
        let sut = CodePullRequestListViewModel(
            repository: CodeHostFixtures.repository(path: "octo/hello", id: "1", branch: "main"),
            account: CodeHostFixtures.account(.github, id: "gh-1"),
            storage: MockPersistentStorable(),
            keychain: MockKeyStorable(),
            analytics: MockAnalyticsTracker(),
            featureFlags: flags,
            notificationCenter: NotificationCenter(),
            flagChanges: changes
        )
        XCTAssertTrue(sut.uiState.reviewsEnabled)

        publish([:])

        XCTAssertFalse(sut.uiState.reviewsEnabled)
        XCTAssertEqual(sut.uiState.filter, .all)
    }

    // MARK: - Account wizard

    private func makeWizard() -> AccountWizardViewModel {
        let suite = "FeatureFlagsLiveScreensTests.guide.\(UUID().uuidString)"
        suites.append(suite)
        let guideStore = ConnectionGuideStore(defaults: UserDefaults(suiteName: suite) ?? .standard)
        guideStore.markGuideShown()
        return AccountWizardViewModel(
            entry: .chooseKind,
            storage: MockPersistentStorable(),
            keychain: MockKeyStorable(),
            analytics: MockAnalyticsTracker(),
            featureFlags: flags,
            googleAuth: MockGoogleAuthService(),
            connectionGuide: guideStore,
            requestSync: {},
            flagChanges: changes
        )
    }

    func testWizardTypeStepFollowsTheStoreFlags() {
        let sut = makeWizard()
        XCTAssertEqual(sut.uiState.step, .type)
        XCTAssertNil(sut.uiState.config.kindConfig(for: .provider(.googlePlay)))

        publish(["google_play_accounts_enabled": true, "gitlab_accounts_enabled": true])

        XCTAssertNotNil(sut.uiState.config.kindConfig(for: .provider(.googlePlay)))
        XCTAssertNotNil(sut.uiState.config.kindConfig(for: .provider(.gitlab)))

        publish(["gitlab_accounts_enabled": true])

        XCTAssertNil(sut.uiState.config.kindConfig(for: .provider(.googlePlay)))
        XCTAssertEqual(sut.uiState.step, .type)
    }

    func testWizardConnectionGuideKillSwitchClosesAnOpenGuide() {
        let sut = makeWizard()
        sut.chooseKind(.provider(.apple))
        XCTAssertTrue(sut.uiState.isConnectionGuideEnabled)
        sut.showConnectionGuide()
        XCTAssertNotNil(sut.uiState.guide)

        publish(["account_connection_guide_enabled": false])

        XCTAssertFalse(sut.uiState.isConnectionGuideEnabled)
        XCTAssertNil(sut.uiState.guide)
    }
}
