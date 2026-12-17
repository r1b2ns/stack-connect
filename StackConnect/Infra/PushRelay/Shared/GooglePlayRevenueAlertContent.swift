import Foundation

// Compiled into the app (its tests) and the Notification Service Extension
// (project.yml): what a relay Google Play revenue push (Real-time developer
// notifications of an account with "Revenue alerts" on) says once its hook
// id is resolved on the device. Pure: no I/O, no UserNotifications. Keep it
// free of app types.

/// The `sc` part of a relay Google Play revenue push: `{v:1, kind: "revenue"
/// | "revenue_renewals", host: "googlePlay", store: "googlePlay", hookId,
/// event, category, accountId, appId, deepLink, productId?, productType?
/// ("subscription" / "oneTime"), refundType? ("full" / "partial"),
/// eventTimeMillis?, orderId?}`. RTDN carries no price; the product id is
/// often missing (subscription notifications). The order id is read when
/// sent (the Revenue screen's detail shows it); the push service doesn't
/// send it today.
struct GooglePlayRevenueAlertPayload: Equatable, Sendable {

    static let host = "googlePlay"

    let kind: String
    let hookId: String
    /// The relay's event name ("ONE_TIME_PRODUCT_PURCHASED", ...).
    let event: String
    /// The hook category (`GooglePlayRevenueCategory` raw value), when sent.
    let category: String?
    let accountId: String?
    /// The package name, unless the app chose another app id.
    let appId: String?
    let deepLink: URL?
    let productId: String?
    let orderId: String?
    /// When Google Play says it happened (milliseconds since 1970).
    let eventTimeMillis: Int64?

    init(kind: String = "revenue", hookId: String, event: String, category: String? = nil, accountId: String? = nil,
         appId: String? = nil, deepLink: URL? = nil, productId: String? = nil, orderId: String? = nil,
         eventTimeMillis: Int64? = nil) {
        self.kind = kind
        self.hookId = hookId
        self.event = event
        self.category = category
        self.accountId = accountId
        self.appId = appId
        self.deepLink = deepLink
        self.productId = productId
        self.orderId = orderId
        self.eventTimeMillis = eventTimeMillis
    }

    /// `nil` unless `userInfo["sc"]` is a Google Play revenue push with a
    /// hook id.
    init?(userInfo: [AnyHashable: Any]) {
        guard let sc = userInfo["sc"] as? [String: Any], let kind = sc["kind"] as? String,
              AppStoreRevenueAlertPayload.kinds.contains(kind),
              (sc["host"] as? String) == Self.host || (sc["store"] as? String) == Self.host,
              let hookId = Self.nonEmpty(sc["hookId"]) else { return nil }
        self.init(kind: kind, hookId: hookId, event: Self.nonEmpty(sc["event"]) ?? "", category: Self.nonEmpty(sc["category"]),
                  accountId: Self.nonEmpty(sc["accountId"]), appId: Self.nonEmpty(sc["appId"]),
                  deepLink: Self.nonEmpty(sc["deepLink"]).flatMap(URL.init(string:)), productId: Self.nonEmpty(sc["productId"]),
                  orderId: Self.nonEmpty(sc["orderId"]), eventTimeMillis: Self.nonEmpty(sc["eventTimeMillis"]).flatMap { Int64($0) })
    }

    /// `eventTimeMillis` as a date.
    var eventDate: Date? {
        eventTimeMillis.map { Date(timeIntervalSince1970: TimeInterval($0) / 1000) }
    }

    /// What happened: the category first, else the event name.
    var eventKind: AppStoreRevenueEventKind {
        switch category.flatMap(GooglePlayRevenueCategory.init(rawValue:)) {
        case .purchase?:       return .purchase
        case .subscription?:   return .newSubscription
        case .renewal?:        return .renewal
        case .refund?:         return .refund
        case .cancellation?:   return .cancellation
        case .billingProblem?: return .billingProblem
        case nil:              break
        }
        switch event {
        case "ONE_TIME_PRODUCT_PURCHASED":                                   return .purchase
        case "SUBSCRIPTION_PURCHASED":                                       return .newSubscription
        case "SUBSCRIPTION_RENEWED", "SUBSCRIPTION_RECOVERED":               return .renewal
        case "VOIDED_PURCHASE":                                              return .refund
        case "SUBSCRIPTION_CANCELED", "SUBSCRIPTION_CANCELLATION_SCHEDULED": return .cancellation
        case "SUBSCRIPTION_IN_GRACE_PERIOD", "SUBSCRIPTION_ON_HOLD":         return .billingProblem
        default:                                                             return .unknown
        }
    }

    private static func nonEmpty(_ value: Any?) -> String? {
        let string: String?
        switch value {
        case let text as String:     string = text
        case let number as NSNumber: string = number.stringValue
        default:                     string = nil
        }
        guard let trimmed = string?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}

enum GooglePlayRevenueAlertContent {

    /// "Google Play" (the relay's title, kept: the store tells it apart
    /// from an App Store revenue alert of the same app) and the event with
    /// the app's name and product, opening the app's Revenue screen
    /// (`stackconnect://revenue/<account>/<package name>`); `nil` (keep the
    /// relay's text) when the hook or the app is unknown on this device. An
    /// event the device can't word keeps `fallbackBody`.
    static func resolve(_ payload: GooglePlayRevenueAlertPayload, entry: GooglePlayRevenueHookEntry?,
                        fallbackBody: String) -> AppStoreAlertText? {
        guard let entry, let appId = payload.appId else { return nil }
        let appName = entry.app(packageName: appId)?.displayName ?? appId
        let body = body(for: payload, appName: appName) ?? fallbackBody
        return AppStoreAlertText(title: String(localized: "Google Play"), body: body,
                                 deepLink: DeepLink.revenue(accountId: entry.accountId, appId: appId).url)
    }

    /// "New purchase: My App · coins.100", "New subscription: My App";
    /// `nil` for an event the device doesn't word.
    static func body(for payload: GooglePlayRevenueAlertPayload, appName: String) -> String? {
        let what = subject(appName: appName, productId: payload.productId)
        switch payload.eventKind {
        case .newSubscription:
            return String(localized: "New subscription: \(what)",
                          comment: "Revenue push body: a customer subscribed. The placeholder is the product id and the price (pro.monthly · $9.99).")
        case .purchase:
            return String(localized: "New purchase: \(what)",
                          comment: "Revenue push body: a customer bought an in-app purchase. The placeholder is the product id and the price (coins.100 · $0.99).")
        case .renewal:
            return String(localized: "Subscription renewed: \(what)",
                          comment: "Revenue push body: a subscription renewed. The placeholder is the product id and the price (pro.monthly · $9.99).")
        case .refund:
            return String(localized: "Refund: \(what)",
                          comment: "Revenue push body: Apple refunded a purchase. The placeholder is the product id and the price (pro.monthly · $9.99).")
        case .cancellation:
            return String(localized: "Subscription canceled: \(what)",
                          comment: "Revenue push body: a customer turned off a subscription's auto-renewal. The placeholder is the product id (and price).")
        case .billingProblem:
            return String(localized: "Billing problem: \(what)",
                          comment: "Revenue push body: a subscription failed to renew because of a billing problem. The placeholder is the product id (and price).")
        case .test, .unknown:
            return nil
        }
    }

    /// "My App · coins.100", or the app's name alone without a product id.
    static func subject(appName: String, productId: String?) -> String {
        [appName, productId].compactMap { $0 }.joined(separator: " · ")
    }
}
