#if DEBUG
import Foundation

/// The notification prompt's answer, scripted (fake data mode, unit tests).
@MainActor
final class FakePushNotificationPermission: PushNotificationPermissionRequesting {

    let allows: Bool
    private(set) var requestCount = 0

    init(allows: Bool = true) {
        self.allows = allows
    }

    func requestAuthorization() async -> Bool {
        requestCount += 1
        return allows
    }
}
#endif
