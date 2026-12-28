import Foundation

// MARK: - Enums

/// Who may redeem an offer code (App Store Connect "Customer Eligibility").
enum OfferCodeEligibility: String, CaseIterable, Hashable, Sendable {
    /// Never subscribed to the subscription group.
    case new
    /// Subscribed now (an upgrade, downgrade or crossgrade).
    case existing
    /// Subscribed before, the subscription has expired.
    case expired

    var title: String {
        switch self {
        case .new:
            return String(localized: "New Subscribers", comment: "Offer codes: customer eligibility, people who never subscribed.")
        case .existing:
            return String(localized: "Existing Subscribers", comment: "Offer codes: customer eligibility, people subscribed now.")
        case .expired:
            return String(localized: "Expired Subscribers", comment: "Offer codes: customer eligibility, people whose subscription expired.")
        }
    }
}

/// What happens to an introductory offer when the code is redeemed
/// (App Store Connect "Introductory Offer Eligibility").
enum OfferCodeStacking: String, CaseIterable, Hashable, Sendable {
    /// The code's offer is added to the introductory offer.
    case stackWithIntroOffers
    /// The code's offer replaces the introductory offer.
    case replaceIntroOffers

    var title: String {
        switch self {
        case .stackWithIntroOffers:
            return String(localized: "Stack with Introductory Offer", comment: "Offer codes: introductory offer eligibility, the code adds to the intro offer.")
        case .replaceIntroOffers:
            return String(localized: "Replace Introductory Offer", comment: "Offer codes: introductory offer eligibility, the code replaces the intro offer.")
        }
    }
}

/// How long a free offer lasts.
enum OfferCodeFreeDuration: String, CaseIterable, Hashable, Sendable {
    case threeDays
    case oneWeek
    case twoWeeks
    case oneMonth
    case twoMonths
    case threeMonths
    case sixMonths
    case oneYear

    var title: String {
        switch self {
        case .threeDays:   return String(localized: "3 Days", comment: "Offer codes: free offer duration.")
        case .oneWeek:     return String(localized: "1 Week", comment: "Offer codes: free offer duration.")
        case .twoWeeks:    return String(localized: "2 Weeks", comment: "Offer codes: free offer duration.")
        case .oneMonth:    return String(localized: "1 Month", comment: "Offer codes: free offer duration.")
        case .twoMonths:   return String(localized: "2 Months", comment: "Offer codes: free offer duration.")
        case .threeMonths: return String(localized: "3 Months", comment: "Offer codes: free offer duration.")
        case .sixMonths:   return String(localized: "6 Months", comment: "Offer codes: free offer duration.")
        case .oneYear:     return String(localized: "1 Year", comment: "Offer codes: free offer duration.")
        }
    }
}

/// How the customer pays during the offer.
enum OfferCodeOfferMode: String, Hashable, Sendable {
    case freeTrial
    case payAsYouGo
    case payUpFront

    var title: String {
        switch self {
        case .freeTrial:  return String(localized: "Free", comment: "Offer codes: offer type, nothing to pay during the offer.")
        case .payAsYouGo: return String(localized: "Pay as You Go", comment: "Offer codes: offer type, a discounted price each period.")
        case .payUpFront: return String(localized: "Pay Up Front", comment: "Offer codes: offer type, one discounted price for the whole offer.")
        }
    }
}

/// Where one-time-use codes can be redeemed.
enum OfferCodeBatchEnvironment: String, Hashable, Sendable {
    case production
    case sandbox
}

// MARK: - Subscriptions

/// An auto-renewable subscription that offer codes can be created for.
struct OfferCodeSubscriptionModel: Hashable, Identifiable, Sendable {
    let id: String
    let name: String?
    let productId: String?
    /// App Store Connect's raw period (`ONE_MONTH`, `ONE_YEAR`…), or `nil`.
    let period: String?
    /// App Store Connect's raw state (`APPROVED`, `READY_TO_SUBMIT`…), or `nil`.
    let state: String?

    /// The reference name, else the product id, else the id.
    var displayName: String {
        if let name, !name.isEmpty { return name }
        if let productId, !productId.isEmpty { return productId }
        return id
    }
}

/// A subscription group and its subscriptions, in App Store Connect's order.
struct OfferCodeSubscriptionGroupModel: Hashable, Identifiable, Sendable {
    let id: String
    let name: String?
    let subscriptions: [OfferCodeSubscriptionModel]

    var displayName: String {
        if let name, !name.isEmpty { return name }
        return String(localized: "Subscription Group", comment: "Offer codes: section title of a subscription group without a reference name.")
    }
}

// MARK: - Offer

/// A subscription offer code (the offer: its eligibility, type and
/// duration). Codes themselves are custom codes and one-time-use batches.
struct OfferCodeModel: Hashable, Identifiable, Sendable {
    let id: String
    let name: String?
    let customerEligibilities: [OfferCodeEligibility]
    let offerEligibility: OfferCodeStacking?
    let mode: OfferCodeOfferMode?
    let duration: OfferCodeFreeDuration?
    let numberOfPeriods: Int?
    var isActive: Bool
    let totalNumberOfCodes: Int?
    let productionCodeCount: Int?
    let sandboxCodeCount: Int?

    var displayName: String {
        if let name, !name.isEmpty { return name }
        return String(localized: "Untitled Offer", comment: "Offer codes: an offer without a reference name.")
    }

    /// "Free · 1 Month" (whichever parts are known).
    var summary: String? {
        let parts = [mode?.title, duration?.title].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// "New Subscribers, Expired Subscribers", or `nil` when unknown.
    var eligibilitySummary: String? {
        guard !customerEligibilities.isEmpty else { return nil }
        return customerEligibilities.map(\.title).joined(separator: ", ")
    }
}

// MARK: - Codes

/// A batch of one-time-use codes of an offer.
struct OfferCodeBatchModel: Hashable, Identifiable, Sendable {
    let id: String
    let numberOfCodes: Int?
    let createdDate: Date?
    let expirationDate: Date?
    var isActive: Bool
    let environment: OfferCodeBatchEnvironment?
}

/// A custom (readable) code of an offer, redeemable up to `numberOfCodes` times.
struct OfferCodeCustomCodeModel: Hashable, Identifiable, Sendable {
    let id: String
    let code: String?
    let numberOfCodes: Int?
    let createdDate: Date?
    let expirationDate: Date?
    var isActive: Bool
}

// MARK: - Dates

/// Parses the dates of offer codes: timestamps (`2026-12-28T10:00:00Z`,
/// see `ISO8601DateParser`) or calendar days (`2027-01-31`, expirations).
enum OfferCodeDate {

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func parse(_ string: String?) -> Date? {
        guard let string, !string.isEmpty else { return nil }
        if let date = ISO8601DateParser.date(from: string) { return date }
        return dayFormatter.date(from: string)
    }

    /// The `YYYY-MM-DD` App Store Connect expects for an expiration, for the
    /// day `date` falls on in `calendar` (the user's calendar day).
    static func apiDay(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 1970, parts.month ?? 1, parts.day ?? 1)
    }
}

// MARK: - App Detail availability

/// The last known answer to "does this app have subscriptions that offer
/// codes can be created for?", per account and app, so App Detail shows the
/// Offer Codes row at once on later visits and refreshes it in the
/// background. Cached data: deleted with its account
/// (`AccountCascadeDeleter`) and by the app reset; not part of the backup.
struct OfferCodesAvailabilityRecord: Codable, Equatable, Sendable {
    let accountId: String
    let appId: String
    let hasSubscriptions: Bool
    let checkedAt: Date

    var storageId: String { Self.storageId(accountId: accountId, appId: appId) }

    static func storageId(accountId: String, appId: String) -> String {
        "offercodes.\(accountId).\(appId)"
    }
}
