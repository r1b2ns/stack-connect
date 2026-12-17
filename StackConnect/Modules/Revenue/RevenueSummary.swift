import Foundation

// MARK: - Target

/// The app a Revenue screen is about: one app of one store account.
struct RevenueTarget: Hashable {
    let provider: RevenueEventProvider
    let account: AccountModel
    /// The App Store Connect app id, or the Google Play package name.
    let appId: String
    /// The app's name (its title on Google Play, else its package name).
    let appName: String

    static func appStore(_ app: AppModel, account: AccountModel) -> RevenueTarget {
        RevenueTarget(provider: .appStore, account: account, appId: app.id, appName: app.name)
    }

    static func googlePlay(_ app: GooglePlayAppItem, account: AccountModel) -> RevenueTarget {
        RevenueTarget(provider: .googlePlay, account: account, appId: app.packageName, appName: app.displayName)
    }

    /// Under the title, next to the store badge: the App Store app's name,
    /// the Google Play package name.
    var subtitle: String {
        provider == .appStore ? appName : appId
    }
}

// MARK: - Range

/// The period the Revenue screen sums.
enum RevenueRange: String, CaseIterable, Identifiable, Sendable {
    /// Since local midnight.
    case today
    /// The last 7 × 24 hours.
    case sevenDays

    var id: String { rawValue }

    /// The first instant in the range, at `now` in `calendar`.
    func start(now: Date, calendar: Calendar) -> Date {
        switch self {
        case .today:     return calendar.startOfDay(for: now)
        case .sevenDays: return now.addingTimeInterval(-7 * 24 * 60 * 60)
        }
    }

    func contains(_ date: Date, now: Date, calendar: Calendar) -> Bool {
        date >= start(now: now, calendar: calendar)
    }

    var title: String {
        switch self {
        case .today:
            return String(localized: "Today", comment: "Revenue screen: the segment that shows today's revenue alerts.")
        case .sevenDays:
            return String(localized: "7 Days", comment: "Revenue screen: the segment that shows the revenue alerts of the last 7 days.")
        }
    }

    /// The headline card's caption.
    var headlineCaption: String {
        switch self {
        case .today:
            return String(localized: "Today so far", comment: "Revenue screen: caption of the headline total while Today is selected.")
        case .sevenDays:
            return String(localized: "Last 7 days", comment: "Revenue screen: caption of the headline total while 7 Days is selected.")
        }
    }
}

// MARK: - Gate

/// Why the Revenue screen shows a card instead of the numbers.
enum RevenueGate: Equatable, Sendable {
    /// An App Store Connect account added with an Apple ID: revenue alerts
    /// need an API key (flag `appleIdSignIn` ON only).
    case apiKeyRequired
    /// Revenue alerts are off for the app (App Store) or the account
    /// (Google Play).
    case alertsOff
}

// MARK: - Summary rows

/// One tile of the 2-column grid.
struct RevenueTileSummary: Equatable, Identifiable {
    let kind: RevenueEventKind
    let count: Int
    /// The amount (App Store sales and refunds), "Won’t renew" /
    /// "Payment failed", or `nil` (Google Play sales and refunds).
    let caption: String?
    let isSelected: Bool

    var id: RevenueEventKind { kind }
}

/// One row of the activity list.
struct RevenueRowSummary: Equatable, Identifiable {
    let id: String
    let kind: RevenueEventKind
    let title: String
    let subtitle: String
    /// App Store sales and refunds only.
    let amount: String?
    /// A refund: the amount is red.
    let isNegative: Bool
    let when: String
}

/// The detail sheet of an event.
struct RevenueDetailSummary: Equatable, Identifiable {
    struct Row: Equatable, Identifiable {
        /// Stable, for the accessibility identifier (`revenue.detail.<key>`).
        let key: String
        let title: String
        let value: String
        var id: String { key }
    }

    let id: String
    let title: String
    let rows: [Row]
}

// MARK: - Summary

/// Everything the Revenue screen shows for a set of events, a range and a
/// selected kind, at `now`. Pure: the clock, the calendar and the locale are
/// given, so midnight boundaries and wording are testable.
///
/// The App Store headline is an estimate: the list prices of the sales
/// (new subscriptions, renewals, purchases) minus refunds. Prices come in
/// the customer's currency; when the period mixes currencies the headline
/// uses the one most events have (ties: alphabetical) and leaves the others
/// out (their rows still show their own amount, the note says so). A tile
/// sums each currency on its own, the headline's first ("€11.98 + $1.99").
/// Sandbox events are listed and counted, never added to an amount (no real
/// money).
struct RevenueSummary: Equatable {

    /// The activity list shows the newest 15 (as the prototype).
    static let maxRows = 15

    let provider: RevenueEventProvider
    let range: RevenueRange
    let selectedKind: RevenueEventKind?
    /// The events in the range, newest first.
    let eventsInRange: [RevenueEvent]
    let headline: String
    let headlineNote: String
    let tiles: [RevenueTileSummary]
    let rows: [RevenueRowSummary]
    let activityTitle: String
    let footer: String
    /// The currency of the App Store headline, `nil` on Google Play.
    let headlineCurrency: String?

    var isFiltered: Bool { selectedKind != nil }

    init(provider: RevenueEventProvider, appName: String, events: [RevenueEvent], range: RevenueRange,
         selectedKind: RevenueEventKind?, now: Date, calendar: Calendar, locale: Locale) {
        let format = RevenueFormat(locale: locale, calendar: calendar)
        let inRange = events
            .filter { range.contains($0.date, now: now, calendar: calendar) }
            .sorted { $0.date > $1.date }
        let isAppStore = provider == .appStore
        let currency = isAppStore ? Self.headlineCurrency(of: inRange, fallback: events, locale: locale) : nil

        self.provider = provider
        self.range = range
        self.selectedKind = selectedKind
        self.eventsInRange = inRange
        self.headlineCurrency = currency

        if let currency {
            let total = inRange.reduce(Int64(0)) { sum, event in
                sum + Int64(event.kind.sign) * Self.countedPrice(event, currency: currency)
            }
            headline = format.money(total, currency: currency)
            let estimate = String(localized: "Estimate: list prices of the sales below, minus refunds, before Apple’s commission and taxes.",
                                  comment: "Revenue screen (App Store): note under the estimated total.")
            if Self.hasAmounts(inRange, outside: currency) {
                let leftOut = String(localized: "Sales in other currencies are not included.",
                                     comment: "Revenue screen (App Store): added to the note under the estimated total when some sales or refunds of the period are in another currency than the total's.")
                headlineNote = estimate + " " + leftOut
            } else {
                headlineNote = estimate
            }
        } else {
            let sales = inRange.filter(\.kind.isSale).count
            headline = String(localized: "\(sales) sales",
                              comment: "Revenue screen (Google Play): the headline, how many new subscriptions, renewals and purchases in the period. Plural variations.")
            headlineNote = String(localized: "New subscriptions, renewals and purchases. Google’s alerts carry no price.",
                                  comment: "Revenue screen (Google Play): note under the number of sales.")
        }

        tiles = RevenueEventKind.allCases.map { kind in
            let items = inRange.filter { $0.kind == kind }
            let caption: String?
            switch kind {
            case .cancellation:
                caption = String(localized: "Won’t renew", comment: "Revenue screen: caption of the Cancellations tile (the subscriptions won't renew).")
            case .billingProblem:
                caption = String(localized: "Payment failed", comment: "Revenue screen: caption of the Billing problems tile.")
            case .newSubscription, .renewal, .purchase, .refund:
                if let currency {
                    caption = Self.amounts(of: items, headlineCurrency: currency, negative: kind == .refund, format: format)
                } else {
                    caption = nil
                }
            }
            return RevenueTileSummary(kind: kind, count: items.count, caption: caption, isSelected: kind == selectedKind)
        }

        let filtered = inRange.filter { selectedKind == nil || $0.kind == selectedKind }
        rows = filtered.prefix(Self.maxRows).map { event in
            RevenueRowSummary(id: event.id, kind: event.kind, title: event.kind.singularTitle,
                              subtitle: Self.subtitle(of: event, appName: appName, locale: locale),
                              amount: isAppStore ? Self.amount(of: event, format: format) : nil,
                              isNegative: event.kind == .refund,
                              when: format.when(event.date, now: now))
        }
        activityTitle = selectedKind?.pluralTitle
            ?? String(localized: "Activity", comment: "Revenue screen: header of the list of revenue alerts (no tile selected).")
        footer = isAppStore
            ? String(localized: "From the revenue alerts this iPhone received.",
                     comment: "Revenue screen (App Store): footer under the activity list.")
            : String(localized: "From the revenue alerts this iPhone received. Prices and countries come in a later version.",
                     comment: "Revenue screen (Google Play): footer under the activity list.")
    }

    // MARK: Detail

    /// The detail sheet of `event`: Product, Price and Country (App Store),
    /// Date, and the transaction / order id; a row whose value is unknown
    /// is left out.
    static func detail(of event: RevenueEvent, calendar: Calendar, locale: Locale) -> RevenueDetailSummary {
        let format = RevenueFormat(locale: locale, calendar: calendar)
        var rows: [RevenueDetailSummary.Row] = []
        if let product = event.productId {
            rows.append(.init(key: "product", title: String(localized: "Product", comment: "Revenue event detail: the product id row."),
                              value: product))
        }
        if event.provider == .appStore {
            if let price = event.price, let currency = event.currency {
                rows.append(.init(key: "price", title: String(localized: "Price", comment: "Revenue event detail: the list price row (App Store)."),
                                  value: format.money(price, currency: currency)))
            }
            if let country = event.storefront.map({ countryName($0, locale: locale) }) {
                rows.append(.init(key: "country", title: String(localized: "Country", comment: "Revenue event detail: the App Store storefront's country row."),
                                  value: country))
            }
        }
        rows.append(.init(key: "date", title: String(localized: "Date", comment: "Revenue event detail: when the event happened."),
                          value: format.detailDate(event.date)))
        if event.isSandbox {
            rows.append(.init(key: "environment", title: String(localized: "Environment", comment: "Revenue event detail: App Store environment row (Sandbox)."),
                              value: String(localized: "Sandbox", comment: "Revenue event detail: a sandbox (test) purchase, no real money.")))
        }
        if let transactionId = event.transactionId {
            rows.append(.init(key: "transactionId", title: String(localized: "Transaction ID", comment: "Revenue event detail: Apple's transaction id row."),
                              value: transactionId))
        } else if let orderId = event.orderId {
            rows.append(.init(key: "orderId", title: String(localized: "Order ID", comment: "Revenue event detail: Google Play's order id row."),
                              value: orderId))
        }
        return RevenueDetailSummary(id: event.id, title: event.kind.singularTitle, rows: rows)
    }

    // MARK: Helpers

    /// The currency most events of the period carry (ties: alphabetical),
    /// else the most frequent of every event, else the locale's.
    /// Only events that add to an amount vote (sales and refunds with a
    /// price, no sandbox): a cancellation or a test purchase never picks it.
    static func headlineCurrency(of events: [RevenueEvent], fallback: [RevenueEvent], locale: Locale) -> String {
        mostFrequentCurrency(events.filter(isCounted)) ?? mostFrequentCurrency(fallback.filter(isCounted))
            ?? mostFrequentCurrency(events) ?? mostFrequentCurrency(fallback) ?? locale.currency?.identifier ?? "USD"
    }

    /// A sale or a refund with a price and a currency, not a sandbox one.
    private static func isCounted(_ event: RevenueEvent) -> Bool {
        event.kind.sign != 0 && !event.isSandbox && event.price != nil && event.currency != nil
    }

    private static func mostFrequentCurrency(_ events: [RevenueEvent]) -> String? {
        let counts = events.compactMap(\.currency).reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
        return counts.max { lhs, rhs in lhs.value == rhs.value ? lhs.key > rhs.key : lhs.value < rhs.value }?.key
    }

    /// Each currency of `events` summed on its own, the headline's first
    /// then alphabetical, joined with " + " ("€11.98 + $1.99"; refunds
    /// "−€1.99 + −$0.99"). Zero in the headline's currency without any.
    static func amounts(of events: [RevenueEvent], headlineCurrency: String, negative: Bool, format: RevenueFormat) -> String {
        var sums: [String: Int64] = [:]
        for event in events where !event.isSandbox {
            guard let price = event.price, let currency = event.currency else { continue }
            sums[currency, default: 0] += price
        }
        let currencies = sums.keys.sorted { lhs, rhs in
            if lhs == headlineCurrency { return true }
            if rhs == headlineCurrency { return false }
            return lhs < rhs
        }
        guard !currencies.isEmpty else { return format.money(0, currency: headlineCurrency) }
        return currencies
            .map { format.money(negative ? -(sums[$0] ?? 0) : (sums[$0] ?? 0), currency: $0) }
            .joined(separator: " + ")
    }

    /// A sale or a refund of `events` priced in another currency than
    /// `currency` (left out of the headline).
    static func hasAmounts(_ events: [RevenueEvent], outside currency: String) -> Bool {
        events.contains { isCounted($0) && $0.currency != currency }
    }

    /// What `event` adds to an amount in `currency`: its price, or 0
    /// (another currency, no price, a sandbox purchase).
    private static func countedPrice(_ event: RevenueEvent, currency: String) -> Int64 {
        guard !event.isSandbox, event.currency == currency, let price = event.price else { return 0 }
        return price
    }

    /// "pro.monthly · Germany" (App Store), "pro.monthly" (Google Play),
    /// else the app's name; "Sandbox · …" for a sandbox purchase.
    static func subtitle(of event: RevenueEvent, appName: String, locale: Locale) -> String {
        var parts: [String] = []
        if event.isSandbox {
            parts.append(String(localized: "Sandbox", comment: "Revenue event detail: a sandbox (test) purchase, no real money."))
        }
        if let product = event.productId { parts.append(product) }
        if event.provider == .appStore, let storefront = event.storefront {
            parts.append(countryName(storefront, locale: locale))
        }
        if parts.isEmpty || parts == [String(localized: "Sandbox", comment: "Revenue event detail: a sandbox (test) purchase, no real money.")] {
            parts.append(appName)
        }
        return parts.joined(separator: " · ")
    }

    /// The row's amount: App Store sales and refunds with a price ("−" for
    /// a refund); nothing for cancellations and billing problems.
    private static func amount(of event: RevenueEvent, format: RevenueFormat) -> String? {
        guard event.kind.sign != 0, let price = event.price, let currency = event.currency else { return nil }
        return format.money(Int64(event.kind.sign) * price, currency: currency)
    }

    /// The storefront's country in `locale` ("DEU" → "Germany"), else the
    /// code itself.
    static func countryName(_ alpha3: String, locale: Locale) -> String {
        locale.localizedString(forRegionCode: alpha3) ?? alpha3
    }
}

// MARK: - Kind wording

extension RevenueEventKind {

    /// The tile and the filtered list's header.
    var pluralTitle: String {
        switch self {
        case .newSubscription:
            return String(localized: "New subscriptions", comment: "Revenue screen: tile and list header of new subscriptions.")
        case .renewal:
            return String(localized: "Renewals", comment: "Revenue screen: tile and list header of subscription renewals.")
        case .purchase:
            return String(localized: "Purchases", comment: "Revenue screen: tile and list header of in-app purchases.")
        case .refund:
            return String(localized: "Refunds", comment: "Revenue screen: tile and list header of refunds.")
        case .cancellation:
            return String(localized: "Cancellations", comment: "Revenue screen: tile and list header of subscriptions turned off (won't renew).")
        case .billingProblem:
            return String(localized: "Billing problems", comment: "Revenue screen: tile and list header of subscriptions that failed to renew.")
        }
    }

    /// A row of the list and the detail's title.
    var singularTitle: String {
        switch self {
        case .newSubscription:
            return String(localized: "New subscription", comment: "Revenue screen: one new subscription (a row, the detail's title).")
        case .renewal:
            return String(localized: "Renewal", comment: "Revenue screen: one subscription renewal (a row, the detail's title).")
        case .purchase:
            return String(localized: "Purchase", comment: "Revenue screen: one in-app purchase (a row, the detail's title).")
        case .refund:
            return String(localized: "Refund", comment: "Revenue screen: one refund (a row, the detail's title).")
        case .cancellation:
            return String(localized: "Cancellation", comment: "Revenue screen: one subscription turned off (a row, the detail's title).")
        case .billingProblem:
            return String(localized: "Billing problem", comment: "Revenue screen: one subscription that failed to renew (a row, the detail's title).")
        }
    }
}

// MARK: - Formatting

/// Money and dates of the Revenue screen, in a given locale and calendar.
struct RevenueFormat {
    let locale: Locale
    let calendar: Calendar

    /// "€1,234.50"; "−€9.99" for a negative amount (the prototype's minus
    /// sign, U+2212).
    func money(_ milliunits: Int64, currency: String) -> String {
        let amount = Decimal(milliunits.magnitude) / 1000
        let text = amount.formatted(.currency(code: currency.uppercased()).locale(locale))
        return milliunits < 0 ? "\u{2212}" + text : text
    }

    /// "Now", "12 min ago" (under an hour, today), "14:05" (today),
    /// "Yesterday", else "Mon 8".
    func when(_ date: Date, now: Date) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            let minutes = Int(now.timeIntervalSince(date) / 60)
            if minutes < 1 {
                return String(localized: "Now", comment: "Revenue screen: when an event happened, less than a minute ago.")
            }
            if minutes < 60 {
                return String(localized: "\(minutes) min ago", comment: "Revenue screen: when an event happened, minutes ago (under an hour).")
            }
            return date.formatted(style(.dateTime.hour().minute()))
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return String(localized: "Yesterday", comment: "Revenue screen: when an event happened, yesterday.")
        }
        return date.formatted(style(.dateTime.weekday(.abbreviated).day()))
    }

    /// "Dec 15, 14:05".
    func detailDate(_ date: Date) -> String {
        date.formatted(style(.dateTime.month(.abbreviated).day().hour().minute()))
    }

    private func style(_ base: Date.FormatStyle) -> Date.FormatStyle {
        var style = base
        style.locale = locale
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        return style
    }
}
