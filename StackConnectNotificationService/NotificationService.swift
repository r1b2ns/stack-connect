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
///
/// Build-upload alerts are not enriched with the build's version and number
/// (`Webhooks.fetchBuildUpload` in the core) here, on purpose: the account's
/// key lives in the app's own Keychain access group (no
/// `keychain-access-groups` entitlement, so the extension can't read it
/// without moving every stored key to a shared group and re-issuing the
/// signing profiles), and linking the Rust core (a ~74 MB static library
/// with its own async runtime) would put the extension at risk of its
/// ~24 MB memory limit. The alert opens the app's detail, which lists its
/// builds.
///
/// Every revenue alert whose hook resolves is also recorded in the App
/// Group (`RevenueEventRecorder` → `RevenueEventStore`) for the app's
/// Revenue screen.
final class NotificationService: UNNotificationServiceExtension {

    private var contentHandler: ((UNNotificationContent) -> Void)?
    private var original: UNNotificationContent?

    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        self.contentHandler = contentHandler
        self.original = request.content
        let content = request.content
        // A Google Play revenue push (Real-time developer notifications of
        // an account with "Revenue alerts" on): the hook directory names
        // the app, the event is worded here with the app and the product,
        // a tap opens the app.
        if let play = GooglePlayRevenueAlertPayload(userInfo: content.userInfo) {
            let entry = GooglePlayRevenueHookDirectory.shared.entry(hookId: play.hookId)
            // The Revenue screen's list: one small file write, before
            // delivering (a hook unknown here records nothing).
            if let entry {
                RevenueEventRecorder.record(RevenueEventRecorder.event(from: play, entry: entry, notificationId: request.identifier,
                                                                       now: Date()))
            }
            let text = GooglePlayRevenueAlertContent.resolve(play, entry: entry, fallbackBody: content.body)
            guard let text, let mutable = content.mutableCopy() as? UNMutableNotificationContent else {
                deliver(content)
                return
            }
            mutable.title = text.title
            mutable.body = text.body
            mutable.userInfo = AppStoreAlertContent.userInfo(content.userInfo, deepLink: text.deepLink)
            deliver(mutable)
            return
        }
        // A revenue push (App Store Server Notifications of an app with
        // "Revenue alerts" on): its own hook directory, the app's name as
        // the title, the event and price worded here, a tap opens the app.
        if let revenue = AppStoreRevenueAlertPayload(userInfo: content.userInfo) {
            let entry = AppStoreRevenueHookDirectory.shared.entry(hookId: revenue.hookId)
            if let entry {
                RevenueEventRecorder.record(RevenueEventRecorder.event(from: revenue, entry: entry, notificationId: request.identifier,
                                                                       now: Date()))
            }
            let text = AppStoreRevenueAlertContent.resolve(revenue, entry: entry, fallbackBody: content.body)
            guard let text, let mutable = content.mutableCopy() as? UNMutableNotificationContent else {
                deliver(content)
                return
            }
            mutable.title = text.title
            mutable.body = text.body
            mutable.userInfo = AppStoreAlertContent.userInfo(content.userInfo, deepLink: text.deepLink)
            deliver(mutable)
            return
        }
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
