import Foundation

/// Bridges the `push-subscription/manage` deep link (the relay's "renewal
/// failed" billing push) into Settings › Push: the link opens the screen and
/// asks here for Apple's manage subscriptions sheet, which the screen
/// presents once it is on display (`PushSettingsView`), or right away when
/// it already is. One request presents the sheet once.
@MainActor
final class PushSubscriptionManageRouter: ObservableObject {

    static let shared = PushSubscriptionManageRouter()

    /// A request not presented yet.
    @Published private(set) var isPending = false

    init() {}

    func request() {
        Log.print.info("[PushBilling] Manage subscription sheet requested")
        isPending = true
    }

    /// `true` once per request: the caller presents the sheet.
    func consume() -> Bool {
        guard isPending else { return false }
        isPending = false
        return true
    }
}
