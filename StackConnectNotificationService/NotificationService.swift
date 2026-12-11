import StackCore
import UserNotifications

/// Rewrites the relay's App Store Connect alert pushes on the device (plan
/// `realtime-push-alerts.md` D3, `push-subscription.md` "Phase 4
/// contract"): the push names a hook id only, never the app. The hook is
/// resolved from the App Group (`AppStoreHookDirectory`, written by the
/// app) to the app's name (the title) and the event is worded in the
/// person's language (`AppStoreAlertContent`); the tap opens the app's
/// detail (`sc.deepLink`, `DeepLink.app`). The relay's generic text
/// (`title-loc-key` / `loc-key`) stays when the hook is unknown here or
/// time runs out. Every other push (GitHub alerts) passes through as is.
final class NotificationService: UNNotificationServiceExtension {

    private var contentHandler: ((UNNotificationContent) -> Void)?
    private var original: UNNotificationContent?

    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        self.contentHandler = contentHandler
        self.original = request.content
        let content = request.content
        guard let payload = AppStoreAlertPayload(userInfo: content.userInfo),
              let text = AppStoreAlertContent.resolve(payload, entry: AppStoreHookDirectory.shared.entry(hookId: payload.hookId)),
              let mutable = content.mutableCopy() as? UNMutableNotificationContent else {
            deliver(content)
            return
        }
        mutable.title = text.title
        mutable.body = text.body
        mutable.userInfo = AppStoreAlertContent.userInfo(content.userInfo, deepLink: text.deepLink)
        deliver(mutable)
    }

    /// Out of time: the relay's text, unchanged.
    override func serviceExtensionTimeWillExpire() {
        if let original {
            deliver(original)
        }
    }

    private func deliver(_ content: UNNotificationContent) {
        guard let contentHandler else { return }
        self.contentHandler = nil
        contentHandler(content)
    }
}
