import Combine
import SwiftUI
import XCTest
@testable import StackConnect

/// Screens follow a Remote Config change in place (`FeatureFlagsStore.changes`):
/// the tab bar, the split view sidebar and its selection, Settings and the
/// account wizard. A gated screen that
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
        RootTabCoordinator(analytics: MockAnalyticsTracker())
    }

    /// The Authenticator is always on: no flag change moves off its tab.
    func testFlagChangesNeverMoveOffTheAuthenticatorTab() {
        let sut = makeTabs()
        sut.select(.authenticator)
        sut.authenticatorCoordinator.navigateToAuthenticator(.account(id: UUID()))
        sut.settingsCoordinator.navigateToAccountsList()

        publish(["google_play_accounts_enabled": true])
        publish([:])

        XCTAssertEqual(sut.selection, .authenticator)
        XCTAssertEqual(sut.authenticatorCoordinator.path.count, 1)
        XCTAssertEqual(sut.settingsCoordinator.path.count, 1, "Another tab's stack is left alone")
    }

    func testUnrelatedFlagChangeKeepsSelectionAndStacks() {
        let sut = makeTabs()
        sut.select(.authenticator)
        sut.accountsCoordinator.navigateToAccountsList()

        publish(["google_play_accounts_enabled": true])

        XCTAssertEqual(sut.selection, .authenticator)
        XCTAssertEqual(sut.accountsCoordinator.path.count, 1)
    }

    // MARK: - Split view

    func testSidebarFollowsTheFlags() async {
        let sut = RootSidebarViewModel(
            storage: MockPersistentStorable(),
            reloadTrigger: Empty().eraseToAnyPublisher(),
            queueCounter: { _ in 0 },
            featureFlags: flags,
            flagChanges: changes
        )
        XCTAssertFalse(sut.uiState.features.addableProviders.contains(.googlePlay))

        publish(["google_play_accounts_enabled": true])
        await sut.load()

        XCTAssertTrue(sut.uiState.features.addableProviders.contains(.googlePlay))
    }

    func testSplitSelectionTurnedOffFallsBackToTheDashboard() {
        let sut = RootSplitCoordinator(analytics: MockAnalyticsTracker())
        sut.sidebarFeaturesDidChange(RootSidebarFeatures(addableProviders: [.apple, .googlePlay]))

        sut.select(.addAccount(.googlePlay), origin: .sidebar)
        sut.sidebarFeaturesDidChange(RootSidebarFeatures(addableProviders: [.apple]))
        XCTAssertEqual(sut.selection, .dashboard)
    }

    func testSplitSelectionStaysOnAnUnrelatedFlagChange() {
        let sut = RootSplitCoordinator(analytics: MockAnalyticsTracker())
        sut.sidebarFeaturesDidChange(RootSidebarFeatures(addableProviders: [.apple, .googlePlay]))
        sut.select(.settings, origin: .sidebar)
        sut.showInDetail(.networkAudit())

        sut.sidebarFeaturesDidChange(RootSidebarFeatures(addableProviders: [.apple]))

        XCTAssertEqual(sut.selection, .settings)
        XCTAssertEqual(sut.detailRoute, .networkAudit())
    }

    // MARK: - Settings

    /// The Authenticator is always on: the sidebar item stays selected
    /// whatever the flags do.
    func testSplitAuthenticatorSelectionSurvivesEveryFlagChange() {
        let sut = RootSplitCoordinator(analytics: MockAnalyticsTracker())
        sut.sidebarFeaturesDidChange(RootSidebarFeatures(addableProviders: [.apple, .googlePlay]))
        sut.select(.authenticator, origin: .sidebar)

        sut.sidebarFeaturesDidChange(RootSidebarFeatures())

        XCTAssertEqual(sut.selection, .authenticator)
    }

    /// The `authenticator` flag is gone, local and remote.
    func testTheAuthenticatorHasNoFeatureFlag() {
        XCTAssertNil(FeatureFlag(rawValue: "featureFlag.authenticator"))
        XCTAssertFalse(FeatureFlag.allCases.contains { $0.remoteConfigKey == "authenticator_enabled" })
    }

    func testAccountsListFirstAccountPromptFollowsTheFlag() {
        let sut = AccountsListViewModel(
            storage: MockPersistentStorable(),
            keychain: MockKeyStorable(),
            analytics: MockAnalyticsTracker(),
            featureFlags: flags,
            flagChanges: changes
        )
        // Compiled default: ON in Debug (the test host).
        publish(["apple_id_sign_in_enabled": false])
        XCTAssertFalse(sut.uiState.isFirstAccountPromptEnabled)

        publish(["apple_id_sign_in_enabled": true])
        XCTAssertTrue(sut.uiState.isFirstAccountPromptEnabled)

        publish(["apple_id_sign_in_enabled": false])
        XCTAssertFalse(sut.uiState.isFirstAccountPromptEnabled)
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

        XCTAssertNotNil(sut.uiState.config.kindConfig(for: .provider(.gitlab)), "Code hosts are always offered")

        publish(["google_play_accounts_enabled": true])

        XCTAssertNotNil(sut.uiState.config.kindConfig(for: .provider(.googlePlay)))
        XCTAssertNotNil(sut.uiState.config.kindConfig(for: .provider(.gitlab)))

        publish([:])

        XCTAssertNil(sut.uiState.config.kindConfig(for: .provider(.googlePlay)))
        XCTAssertNotNil(sut.uiState.config.kindConfig(for: .provider(.gitlab)))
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
