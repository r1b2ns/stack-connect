#if DEBUG
import Foundation

/// The notification prompt's answer, scripted (fake data mode, unit tests).
/// Like iOS, the prompt shows only while the status is not determined;
/// asked again, it answers with the earlier choice.
@MainActor
final class FakePushNotificationPermission: PushNotificationPermissionRequesting {

    let allows: Bool
    private(set) var status: PushNotificationAuthorization
    /// Every ask, answered or not.
    private(set) var requestCount = 0
    /// The prompts actually shown (status not determined when asked).
    private(set) var promptCount = 0

    init(allows: Bool = true, status: PushNotificationAuthorization = .notDetermined) {
        self.allows = allows
        self.status = status
    }

    func requestAuthorization() async -> Bool {
        requestCount += 1
        if status == .notDetermined {
            promptCount += 1
            status = allows ? .authorized : .denied
        }
        return status == .authorized
    }

    func authorizationStatus() async -> PushNotificationAuthorization { status }
}
#endif
