import Foundation

// Compiled into the app (its tests) and the Notification Service Extension
// (project.yml): turns a revenue alert the extension resolved into the
// `RevenueEvent` the Revenue screen lists. The mapping is pure; `record`
// does one small synchronous file write. Keep it free of app types.

enum RevenueEventRecorder {

    /// The event of an App Store revenue alert whose hook resolved to
    /// `entry`; `nil` for a test notification or an event the device can't
    /// name. `notificationId` identifies the alert when it carries no
    /// transaction id; `now` is when it was received.
    static func event(from payload: AppStoreRevenueAlertPayload, entry: AppStoreRevenueHookEntry,
                      notificationId: String, now: Date) -> RevenueEvent? {
        guard let kind = RevenueEventKind(payload.eventKind) else { return nil }
        let transactionId = payload.transactionId ?? payload.originalTransactionId
        return RevenueEvent(id: identifier(provider: .appStore, kind: kind, reference: transactionId, notificationId: notificationId),
                            provider: .appStore, accountId: entry.accountId, appId: entry.appId, kind: kind,
                            productId: payload.productId, price: payload.price, currency: payload.currency?.uppercased(),
                            storefront: payload.storefront?.uppercased(), transactionId: transactionId,
                            isSandbox: payload.isSandbox, date: now)
    }

    /// The event of a Google Play revenue alert whose hook resolved to
    /// `entry`; `nil` without the app's package name or for an event the
    /// device can't name. The date is Google Play's event time when sent.
    static func event(from payload: GooglePlayRevenueAlertPayload, entry: GooglePlayRevenueHookEntry,
                      notificationId: String, now: Date) -> RevenueEvent? {
        guard let kind = RevenueEventKind(payload.eventKind), let appId = payload.appId else { return nil }
        return RevenueEvent(id: identifier(provider: .googlePlay, kind: kind, reference: payload.orderId, notificationId: notificationId),
                            provider: .googlePlay, accountId: entry.accountId, appId: appId, kind: kind,
                            productId: payload.productId, orderId: payload.orderId, isSandbox: false,
                            date: payload.eventDate ?? now)
    }

    /// Appends `event` to `store`, best effort: a failed write only loses
    /// the line on the Revenue screen, never the notification.
    static func record(_ event: RevenueEvent?, in store: RevenueEventStore = .shared, now: Date = Date()) {
        guard let event else { return }
        try? store.append(event, now: now)
    }

    /// "appStore:refund:2000000123" when the alert names its transaction
    /// (a refund and its purchase share one, so the kind is part of it),
    /// else "appStore:<notification id>" (a duplicate delivery keeps it).
    static func identifier(provider: RevenueEventProvider, kind: RevenueEventKind, reference: String?,
                           notificationId: String) -> String {
        if let reference, !reference.isEmpty {
            return "\(provider.rawValue):\(kind.rawValue):\(reference)"
        }
        return "\(provider.rawValue):\(notificationId)"
    }
}
