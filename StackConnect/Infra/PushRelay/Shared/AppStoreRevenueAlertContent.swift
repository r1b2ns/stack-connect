import Foundation

// Compiled into the app (its tests) and the Notification Service Extension
// (project.yml): what a relay revenue push (App Store Server Notifications
// V2 of an app with "Revenue alerts" on) says once its hook id is resolved
// on the device. Pure: no I/O, no UserNotifications. Keep it free of app
// types (`DeepLink`, `AppStoreAlertText` and `AppStoreRevenueHookEntry` are
// compiled into the extension too).

/// The `sc` part of a relay revenue push: `{v:1, kind: "revenue" |
/// "revenue_renewals", host: "appStoreConnect", hookId, event
/// (notificationType), subtype?, environment? ("Sandbox" / "Production"),
/// productId?, price? (milliunits: 9990 = 9.99), currency? (ISO 4217),
/// storefront? (ISO 3166-1 alpha-3), transactionId?, originalTransactionId?}`.
/// The two transaction ids are read when sent (the Revenue screen's detail
/// shows one); the push service doesn't send them today.
struct AppStoreRevenueAlertPayload: Equatable, Sendable {

    static let kinds: Set<String> = ["revenue", "revenue_renewals"]
    static let sandboxEnvironment = "Sandbox"

    let kind: String
    let hookId: String
    /// Apple's `notificationType` ("SUBSCRIBED", "DID_RENEW", ...).
    let event: String
    let subtype: String?
    let environment: String?
    let productId: String?
    /// Milliunits of `currency` (9990 = 9.99).
    let price: Int64?
    let currency: String?
    let storefront: String?
    let transactionId: String?
    let originalTransactionId: String?

    init(kind: String = "revenue", hookId: String, event: String, subtype: String? = nil, environment: String? = nil,
         productId: String? = nil, price: Int64? = nil, currency: String? = nil, storefront: String? = nil,
         transactionId: String? = nil, originalTransactionId: String? = nil) {
        self.kind = kind
        self.hookId = hookId
        self.event = event
        self.subtype = subtype
        self.environment = environment
        self.productId = productId
        self.price = price
        self.currency = currency
        self.storefront = storefront
        self.transactionId = transactionId
        self.originalTransactionId = originalTransactionId
    }

    /// `nil` unless `userInfo["sc"]` is a revenue push with a hook id.
    init?(userInfo: [AnyHashable: Any]) {
        guard let sc = userInfo["sc"] as? [String: Any], let kind = sc["kind"] as? String, Self.kinds.contains(kind),
              sc["host"] as? String == AppStoreAlertPayload.host,
              let hookId = sc["hookId"] as? String, !hookId.isEmpty else { return nil }
        self.init(kind: kind, hookId: hookId, event: (sc["event"] as? String) ?? "", subtype: Self.nonEmpty(sc["subtype"]),
                  environment: Self.nonEmpty(sc["environment"]), productId: Self.nonEmpty(sc["productId"]),
                  price: Self.integer(sc["price"]), currency: Self.nonEmpty(sc["currency"]),
                  storefront: Self.nonEmpty(sc["storefront"]), transactionId: Self.identifier(sc["transactionId"]),
                  originalTransactionId: Self.identifier(sc["originalTransactionId"]))
    }

    var isSandbox: Bool {
        environment?.caseInsensitiveCompare(Self.sandboxEnvironment) == .orderedSame
    }

    /// What happened, from `event` and `subtype`.
    var eventKind: AppStoreRevenueEventKind {
        switch event {
        case "SUBSCRIBED":         return .newSubscription
        case "ONE_TIME_CHARGE":    return .purchase
        case "DID_RENEW":          return .renewal
        case "REFUND":             return .refund
        case "DID_FAIL_TO_RENEW":  return .billingProblem
        case "TEST":               return .test
        case "DID_CHANGE_RENEWAL_STATUS":
            return subtype == "AUTO_RENEW_DISABLED" ? .cancellation : .unknown
        default:                   return .unknown
        }
    }

    private static func nonEmpty(_ value: Any?) -> String? {
        guard let string = value as? String else { return nil }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// A string, or a JSON number sent for one (transaction ids are digits).
    private static func identifier(_ value: Any?) -> String? {
        if let number = value as? NSNumber { return number.stringValue }
        return nonEmpty(value)
    }

    /// A JSON number, or a string the relay may send for one.
    private static func integer(_ value: Any?) -> Int64? {
        if let number = value as? NSNumber { return number.int64Value }
        if let string = value as? String { return Int64(string) }
        return nil
    }
}

enum AppStoreRevenueEventKind: Equatable, Sendable {
    case newSubscription
    case purchase
    case renewal
    case refund
    case cancellation
    case billingProblem
    /// App Store Connect's "Request a Test Notification".
    case test
    /// Worded by the relay (its localized text stays).
    case unknown
}

enum AppStoreRevenueAlertContent {

    /// The title (the app's name) and body for `payload` once its hook
    /// resolved to `entry`, opening the app's Revenue screen; `nil` (keep the
    /// relay's text) when the hook is unknown on this device. An event the
    /// device can't word keeps `fallbackBody` (the relay's text).
    static func resolve(_ payload: AppStoreRevenueAlertPayload, entry: AppStoreRevenueHookEntry?, fallbackBody: String,
                        locale: Locale = .current) -> AppStoreAlertText? {
        guard let entry else { return nil }
        let title = entry.appName.isEmpty
            ? String(localized: "App Store Connect", comment: "Title of an App Store Connect push when the app's name is unknown.")
            : entry.appName
        let body = body(for: payload, locale: locale) ?? fallbackBody
        return AppStoreAlertText(title: title, body: payload.isSandbox ? sandboxMarked(body) : body,
                                 deepLink: DeepLink.revenue(accountId: entry.accountId, appId: entry.appId).url)
    }

    /// "New subscription: pro.monthly · $9.99"; `nil` for an event the
    /// device doesn't word.
    static func body(for payload: AppStoreRevenueAlertPayload, locale: Locale = .current) -> String? {
        let what = subject(of: payload, locale: locale)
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
        case .test:
            return String(localized: "Test notification from the App Store",
                          comment: "Revenue push body: App Store Connect's test notification (App Store Server Notifications) reached this device.")
        case .unknown:
            return nil
        }
    }

    /// "pro.monthly · $9.99", what's known of it, else the event's raw name.
    static func subject(of payload: AppStoreRevenueAlertPayload, locale: Locale = .current) -> String {
        let parts = [payload.productId, formattedPrice(payload, locale: locale)].compactMap { $0 }
        return parts.isEmpty ? payload.event : parts.joined(separator: " · ")
    }

    /// The price in `locale` ("$9.99" for 9990 USD in en_US); the plain
    /// amount without a currency, `nil` without a price.
    static func formattedPrice(_ payload: AppStoreRevenueAlertPayload, locale: Locale = .current) -> String? {
        guard let price = payload.price else { return nil }
        let amount = Decimal(price) / 1000
        if let currency = payload.currency, currency.count == 3 {
            return amount.formatted(.currency(code: currency.uppercased()).locale(locale))
        }
        return amount.formatted(.number.precision(.fractionLength(2)).locale(locale))
    }

    /// "[Sandbox] New subscription: ...".
    static func sandboxMarked(_ body: String) -> String {
        String(localized: "[Sandbox] \(body)",
               comment: "Revenue push body: the mark of an App Store Server Notification from the sandbox (a test purchase, not real money). The placeholder is the rest of the body.")
    }
}
