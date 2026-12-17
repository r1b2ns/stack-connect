import XCTest
import UIKit
import UserNotifications
@testable import StackConnect

/// The notification permission is asked only in the push onboarding's
/// permission step, after the user subscribes. Regression: connecting an
/// account (`.accountsDidChange`) or launching with one showed the system
/// prompt (the removed `NotificationPermissionPrompter`).
@MainActor
final class NotificationPermissionPromptPolicyTests: XCTestCase {

    private var center: StubNotificationAuthorizationCenter!
    private var analytics: MockAnalyticsTracker!
    private var notificationCenter: NotificationCenter!
    private var service: NotificationPermissionService!
    private var alerts: MockAlertTokenRefresher!

    override func setUp() {
        super.setUp()
        center = StubNotificationAuthorizationCenter(status: .notDetermined)
        analytics = MockAnalyticsTracker()
        notificationCenter = NotificationCenter()
        service = NotificationPermissionService(center: center, analytics: analytics,
                                                userProperties: analytics, notificationCenter: notificationCenter)
        alerts = MockAlertTokenRefresher()
    }

    // MARK: - Nothing outside the push onboarding

    func testLaunchAndAccountChangesNeverShowThePrompt() async {
        service.startObserving()

        notificationCenter.post(name: .accountsDidChange, object: nil)
        notificationCenter.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        await service.refreshUserProperty()
        await Task.yield()

        XCTAssertEqual(center.requestCalls, 0, "Only the push onboarding asks")
        XCTAssertEqual(center.status, .notDetermined)
        XCTAssertTrue(analytics.results(of: .requestNotificationPermission).isEmpty)
    }

    // MARK: - The push onboarding's permission step

    func testThePushOnboardingStepShowsThePromptAndRefreshesTheAlertToken() async {
        let sut = LivePushNotificationPermission(service: service, alerts: alerts)

        let allowed = await sut.requestAuthorization()

        XCTAssertTrue(allowed)
        XCTAssertEqual(center.requestCalls, 1)
        XCTAssertEqual(alerts.refreshCalls, 1, "The grant registers the device token right away")
        XCTAssertEqual(analytics.results(of: .requestNotificationPermission), [.success])
    }

    func testADeniedPromptDoesNotRefreshTheAlertToken() async {
        center.grants = false
        let sut = LivePushNotificationPermission(service: service, alerts: alerts)

        let allowed = await sut.requestAuthorization()

        XCTAssertFalse(allowed)
        XCTAssertEqual(center.requestCalls, 1)
        XCTAssertEqual(alerts.refreshCalls, 0)
    }
}
