import UIKit
import XCTest
@testable import StackConnect

/// "Choose what sends alerts" is Settings › Push inside the subscription
/// flow: the same rows (`PushSettingsHubList`, `PushSettingsHubViewModel`),
/// each pushing the same screen on the flow's own stack, without the push
/// settings gate; Settings › Push keeps going through the gate on the Home
/// stack.
@MainActor
final class PushOnboardingConfigureTests: XCTestCase {

    private var tracker: MockAnalyticsTracker!
    private var center: StubNotificationAuthorizationCenter!

    override func setUp() async throws {
        try await super.setUp()
        tracker = MockAnalyticsTracker()
        center = StubNotificationAuthorizationCenter(status: .authorized)
    }

    override func tearDown() async throws {
        tracker = nil
        center = nil
        try await super.tearDown()
    }

    private func makeHub(screen: AnalyticsScreen) -> PushSettingsHubViewModel {
        PushSettingsHubViewModel(storage: MockPersistentStorable(), service: MockCIPushSubscriptionService(),
                                 appStorePush: MockAppStorePushService(), revenueHooks: InMemoryAppStoreRevenueHookStore(),
                                 relay: MockPushRelayClient(), analytics: tracker,
                                 notificationAuthorization: center, permission: FakePushNotificationPermission(),
                                 analyticsScreen: screen)
    }

    // MARK: - Rows

    /// The first-run onboarding may have few or no accounts: every row still
    /// shows ("Not connected"), as in Settings › Push.
    func testTheConfigureStepShowsEveryHubRowWithoutAccounts() async {
        let sut = makeHub(screen: .onboardingPushConfigure)

        await sut.load()

        XCTAssertEqual(sut.uiState.appStoreConnect, .noAccount)
        XCTAssertEqual(sut.uiState.googlePlay, .noAccount)
        XCTAssertEqual(sut.uiState.hostRows, [.github, .gitlab, .azureDevOps])
        for host in sut.uiState.hostRows {
            XCTAssertEqual(sut.uiState.summary(of: host), .noAccount, "\(host)")
        }
    }

    // MARK: - Routing inside the flow

    func testEachRowPushesItsScreenOnTheFlowsOwnStack() {
        let destinations: [PushSettingsHubDestination] = [.appStoreConnect, .googlePlay,
                                                          .codeHost(.github), .codeHost(.gitlab), .codeHost(.azureDevOps)]
        for destination in destinations {
            let sut = PushOnboardingConfigureCoordinator(systemSettings: SpySettingsOpener())

            let gate = sut.openPushSettingsDestination(destination)

            XCTAssertNil(gate, "No subscription gate inside the flow: \(destination)")
            XCTAssertEqual(sut.path, [destination])
        }
    }

    func testBackReturnsToTheRows() {
        let sut = PushOnboardingConfigureCoordinator(systemSettings: SpySettingsOpener())
        sut.openPushSettingsDestination(.codeHost(.github))

        sut.path.removeLast()

        XCTAssertTrue(sut.path.isEmpty)
    }

    /// The rows open the same screens as Settings › Push's routes.
    func testDestinationsAreTheSettingsPushScreens() {
        XCTAssertEqual(PushSettingsHubDestination.appStoreConnect.homeRoute, .pushSettingsAppStoreConnect)
        XCTAssertEqual(PushSettingsHubDestination.googlePlay.homeRoute, .pushSettingsGooglePlay)
        XCTAssertEqual(PushSettingsHubDestination.codeHost(.github).homeRoute, .pushSettingsGitHub)
        XCTAssertEqual(PushSettingsHubDestination.codeHost(.gitlab).homeRoute, .pushSettingsGitLab)
        XCTAssertEqual(PushSettingsHubDestination.codeHost(.azureDevOps).homeRoute, .pushSettingsAzureDevOps)
    }

    // MARK: - Analytics

    func testTheNotificationsOffNoticeIsReportedOnTheConfigureStep() {
        let opener = SpySettingsOpener()
        let navigator = PushOnboardingConfigureCoordinator(systemSettings: opener)
        let sut = makeHub(screen: .onboardingPushConfigure)

        sut.openNotificationSettings(via: navigator)

        XCTAssertEqual(opener.notificationSettingsCount, 1)
        XCTAssertEqual(tracker.taps(of: .openSystemSettings).first?.parameters["screen_name"], .string("onboarding_push_configure"))
    }

    // MARK: - Settings › Push unchanged

    func testSettingsPushStillReportsOnItsOwnScreen() {
        let sut = PushSettingsHubViewModel(storage: MockPersistentStorable(), service: MockCIPushSubscriptionService(),
                                           appStorePush: MockAppStorePushService(), revenueHooks: InMemoryAppStoreRevenueHookStore(),
                                           relay: MockPushRelayClient(), analytics: tracker,
                                           notificationAuthorization: center, permission: FakePushNotificationPermission())
        XCTAssertEqual(sut.analyticsScreen, .pushSettings)

        sut.openNotificationSettings(via: SpySettingsOpener())

        XCTAssertEqual(tracker.taps(of: .openSystemSettings).first?.parameters["screen_name"], .string("push_settings"))
    }

    /// Settings › Push's rows still go through the push settings gate on the
    /// Home stack.
    func testSettingsPushRowsOpenThroughTheGate() async {
        let subscribed = HomeCoordinator(pushGate: StubPushFeatureGate(isSubscribed: true))
        var routes: [HomeRoute] = []
        subscribed.routeHandler = { routes.append($0) }

        await subscribed.openPushSettingsDestination(.codeHost(.gitlab))?.value

        XCTAssertEqual(routes, [.pushSettingsGitLab])

        let notSubscribed = HomeCoordinator(pushGate: StubPushFeatureGate(isSubscribed: false))
        var gatedRoutes: [HomeRoute] = []
        notSubscribed.routeHandler = { gatedRoutes.append($0) }

        await notSubscribed.openPushSettingsDestination(.appStoreConnect)?.value

        XCTAssertTrue(gatedRoutes.isEmpty)
        XCTAssertEqual(notSubscribed.pendingPushDestination, .pushSettingsAppStoreConnect)
        XCTAssertNotNil(notSubscribed.pushSubscriptionFlow)
    }
}

/// Records what leaves the app instead of opening iOS Settings.
@MainActor
private final class SpySettingsOpener: SystemSettingsOpening {
    private(set) var settingsCount = 0
    private(set) var notificationSettingsCount = 0

    func openSystemSettings() {
        settingsCount += 1
    }

    func openNotificationSettings() {
        notificationSettingsCount += 1
    }
}
