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
/// `notifications_enabled` user property).
@MainActor
final class LivePushNotificationPermission: PushNotificationPermissionRequesting {

    private let service: NotificationPermissionRequesting

    init(service: NotificationPermissionRequesting? = nil) {
        self.service = service ?? NotificationPermissionService.shared
    }

    func requestAuthorization() async -> Bool {
        await service.requestAuthorization(options: [.alert, .sound, .badge])
    }
}
