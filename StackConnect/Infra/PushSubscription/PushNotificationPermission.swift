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
    /// The current answer, without asking: the push pages skip the
    /// permission page when notifications are allowed already and show its
    /// "notifications are off" banner when they were refused before.
    func authorizationStatus() async -> PushNotificationAuthorization
}

/// The notification setting as the push pages read it.
enum PushNotificationAuthorization: String, Equatable, Sendable {
    /// Never asked: the permission page shows the iOS prompt.
    case notDetermined
    /// Refused (iOS won't ask again): only Settings can turn them on.
    case denied
    /// Allowed (provisional and ephemeral included).
    case authorized

    init(_ status: UNAuthorizationStatus) {
        switch status {
        case .notDetermined: self = .notDetermined
        case .denied:        self = .denied
        default:             self = NotificationPermissionService.isEnabled(status) ? .authorized : .denied
        }
    }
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
    private let center: NotificationAuthorizationCenter
    private let injectedAlerts: PushAlertTokenRefreshing?

    init(service: NotificationPermissionRequesting? = nil,
         center: NotificationAuthorizationCenter = SystemNotificationAuthorizationCenter(),
         alerts: PushAlertTokenRefreshing? = nil) {
        self.service = service ?? NotificationPermissionService.shared
        self.center = center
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

    func authorizationStatus() async -> PushNotificationAuthorization {
        PushNotificationAuthorization(await center.authorizationStatus())
    }
}
