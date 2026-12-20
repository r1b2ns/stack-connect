import UIKit
import UserNotifications
import XCTest
@testable import StackConnect

/// Settings › Push (`PushSettingsHubViewModel`, only reachable subscribed:
/// the gate is `HomeCoordinator.openPushDestination`, `PushSettingsGateTests`):
/// the notification permission check on each appearance (the prompt when
/// never answered), the notifications-off notice and its "Open Settings"
/// button, and the foreground refresh.
@MainActor
final class PushSettingsHubAccessTests: XCTestCase {

    private var center: StubNotificationAuthorizationCenter!
    private var permission: SpyPushNotificationPermission!
    private var tracker: MockAnalyticsTracker!

    override func setUp() async throws {
        try await super.setUp()
        center = StubNotificationAuthorizationCenter(status: .authorized)
        permission = SpyPushNotificationPermission(center: center)
        tracker = MockAnalyticsTracker()
    }

    override func tearDown() async throws {
        center = nil
        permission = nil
        tracker = nil
        try await super.tearDown()
    }

    private func makeViewModel(permission: (any PushNotificationPermissionRequesting)? = nil,
                               storage: MockPersistentStorable = MockPersistentStorable()) -> PushSettingsHubViewModel {
        PushSettingsHubViewModel(storage: storage, service: MockCIPushSubscriptionService(),
                                 appStorePush: MockAppStorePushService(), revenueHooks: InMemoryAppStoreRevenueHookStore(),
                                 relay: MockPushRelayClient(), analytics: tracker,
                                 notificationAuthorization: center, permission: permission ?? self.permission)
    }

    // MARK: - Not determined

    func testNotDeterminedAsksOnceAndAGrantShowsNoNotice() async {
        center.status = .notDetermined
        permission.grants = true
        let sut = makeViewModel()

        await sut.checkNotificationPermission()

        XCTAssertEqual(permission.requestCount, 1)
        XCTAssertFalse(sut.uiState.areNotificationsDenied)
    }

    func testNotDeterminedAsksOnceAndADenialShowsTheNotice() async {
        center.status = .notDetermined
        permission.grants = false
        let sut = makeViewModel()

        await sut.checkNotificationPermission()

        XCTAssertEqual(permission.requestCount, 1)
        XCTAssertTrue(sut.uiState.areNotificationsDenied)
    }

    /// Once answered, the next appearance reads the answer: no second prompt.
    func testAnsweredPromptIsNotAskedAgainOnTheNextAppearance() async {
        center.status = .notDetermined
        permission.grants = false
        let sut = makeViewModel()

        await sut.checkNotificationPermission()
        await sut.checkNotificationPermission()

        XCTAssertEqual(permission.requestCount, 1)
        XCTAssertTrue(sut.uiState.areNotificationsDenied)
    }

    /// The foreground refresh never shows the prompt.
    func testForegroundRefreshNeverAsks() async {
        center.status = .notDetermined
        let sut = makeViewModel()

        await sut.refreshNotificationAuthorization()

        XCTAssertEqual(permission.requestCount, 0)
        XCTAssertFalse(sut.uiState.areNotificationsDenied)
    }

    /// The app's own prompt path: a grant refreshes the alert token
    /// registration (`PushAlertTokenRefreshing`).
    func testGrantThroughTheAppPromptRefreshesTheAlertToken() async {
        center.status = .notDetermined
        center.grants = true
        let refresher = MockAlertTokenRefresher()
        let service = NotificationPermissionService(center: center, analytics: tracker, userProperties: tracker)
        let sut = makeViewModel(permission: LivePushNotificationPermission(service: service, alerts: refresher))

        await sut.checkNotificationPermission()

        XCTAssertEqual(center.requestCalls, 1)
        XCTAssertEqual(refresher.refreshCalls, 1)
        XCTAssertFalse(sut.uiState.areNotificationsDenied)
    }

    func testDenialThroughTheAppPromptDoesNotRefreshTheAlertToken() async {
        center.status = .notDetermined
        center.grants = false
        let refresher = MockAlertTokenRefresher()
        let service = NotificationPermissionService(center: center, analytics: tracker, userProperties: tracker)
        let sut = makeViewModel(permission: LivePushNotificationPermission(service: service, alerts: refresher))

        await sut.checkNotificationPermission()

        XCTAssertEqual(center.requestCalls, 1)
        XCTAssertEqual(refresher.refreshCalls, 0)
        XCTAssertTrue(sut.uiState.areNotificationsDenied)
    }

    // MARK: - Denied

    func testDeniedShowsTheNoticeWithoutAsking() async {
        center.status = .denied
        let sut = makeViewModel()

        await sut.checkNotificationPermission()

        XCTAssertEqual(permission.requestCount, 0)
        XCTAssertTrue(sut.uiState.areNotificationsDenied)
    }

    /// Back from iOS Settings with notifications on: the notice goes.
    func testForegroundRefreshClearsTheNoticeOnceAllowed() async {
        center.status = .denied
        let sut = makeViewModel()
        await sut.checkNotificationPermission()
        XCTAssertTrue(sut.uiState.areNotificationsDenied)

        center.status = .authorized
        await sut.refreshNotificationAuthorization()

        XCTAssertFalse(sut.uiState.areNotificationsDenied)
        XCTAssertEqual(permission.requestCount, 0)
    }

    func testForegroundRefreshShowsTheNoticeWhenTurnedOff() async {
        let sut = makeViewModel()
        await sut.checkNotificationPermission()
        XCTAssertFalse(sut.uiState.areNotificationsDenied)

        center.status = .denied
        await sut.refreshNotificationAuthorization()

        XCTAssertTrue(sut.uiState.areNotificationsDenied)
    }

    // MARK: - Allowed

    func testAllowedStatusesNeitherAskNorShowTheNotice() async {
        for status: UNAuthorizationStatus in [.authorized, .provisional, .ephemeral] {
            center.status = status
            let sut = makeViewModel()

            await sut.checkNotificationPermission()

            XCTAssertFalse(sut.uiState.areNotificationsDenied, "\(status.rawValue)")
        }
        XCTAssertEqual(permission.requestCount, 0)
    }

    func testStartsWithoutTheNotice() {
        XCTAssertFalse(makeViewModel().uiState.areNotificationsDenied)
    }

    /// `load()` (rows, background checks) never shows the prompt.
    func testLoadDoesNotAsk() async {
        center.status = .notDetermined
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(permission.requestCount, 0)
    }

    // MARK: - Open Settings

    func testOpenSettingsTracksTheTapAndOpensTheNotificationSettings() {
        let sut = makeViewModel()
        var opened: [URL] = []
        let coordinator = HomeCoordinator(systemSettings: SystemSettingsOpener { opened.append($0) })

        sut.openNotificationSettings(via: coordinator)

        XCTAssertEqual(opened, [URL(string: UIApplication.openNotificationSettingsURLString)])
        XCTAssertEqual(tracker.trackedEvents, [.buttonTap(.openSystemSettings, on: .pushSettings)])
        XCTAssertTrue(coordinator.path.isEmpty, "Leaving the app pushes no route")
    }
}

/// The push pages' prompt, scripted: counts the prompts and answers like
/// iOS (the status follows the answer).
@MainActor
private final class SpyPushNotificationPermission: PushNotificationPermissionRequesting {
    private let center: StubNotificationAuthorizationCenter
    var grants = true
    private(set) var requestCount = 0

    init(center: StubNotificationAuthorizationCenter) {
        self.center = center
    }

    func requestAuthorization() async -> Bool {
        requestCount += 1
        center.status = grants ? .authorized : .denied
        return grants
    }

    func authorizationStatus() async -> PushNotificationAuthorization {
        PushNotificationAuthorization(await center.authorizationStatus())
    }
}
