import Foundation
import UserNotifications

/// The notification prompt of the push pages: shown once by iOS; asked
/// again, it answers with the earlier choice. A seam so the permission step
/// is unit tested and the fake data mode can script the answer.
@MainActor
protocol PushNotificationPermissionRequesting: AnyObject {
    /// Shows the system prompt when it was never answered; returns whether
    /// notifications are allowed (now or already).
    func requestAuthorization() async -> Bool
}

/// The app's one permission prompt (`NotificationPermissionService`, which
/// also reports `request_notification_permission` and the
/// `notifications_enabled` user property). No other code path asks: the
/// alert token controller, the local notifications and the sync wait for
/// this grant.
///
/// Once allowed, the alert token forwarding is refreshed
/// (`PushAlertTokenRefreshing`): the device registers with the relay and
/// sends its token now instead of at the next launch. The setup tasks that
/// follow refresh it again as they turn items on.
@MainActor
final class LivePushNotificationPermission: PushNotificationPermissionRequesting {

    static let authorizationOptions: UNAuthorizationOptions = [.alert, .sound, .badge]

    private let service: NotificationPermissionRequesting
    private let injectedAlerts: PushAlertTokenRefreshing?

    init(service: NotificationPermissionRequesting? = nil,
         alerts: PushAlertTokenRefreshing? = nil) {
        self.service = service ?? NotificationPermissionService.shared
        self.injectedAlerts = alerts
    }

    /// Read late, like the push services do.
    private var alerts: PushAlertTokenRefreshing { injectedAlerts ?? PushAlertTokenController.shared }

    func requestAuthorization() async -> Bool {
        let allowed = await service.requestAuthorization(options: Self.authorizationOptions)
        if allowed {
            await alerts.refresh()
        }
        return allowed
    }
}
