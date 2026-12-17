import Foundation
import StackProtocols

// StackConnect Push, the subscription (plan `push-subscription.md` §3, U1,
// U8, U9): its own group, two plans at the same level, a 14-day free trial,
// offer codes. Kept free of StoreKit types so ViewModels and tests never
// need real App Store values.

// MARK: - Catalog

/// A plan of the subscription group "StackConnect Push".
enum PushSubscriptionPlan: String, CaseIterable, Sendable, Hashable {
    case monthly
    case yearly

    /// Must match App Store Connect and `Configs/TipJar.storekit`.
    var productID: String {
        switch self {
        case .monthly: return PushSubscriptionCatalog.monthlyProductID
        case .yearly:  return PushSubscriptionCatalog.yearlyProductID
        }
    }

    init?(productID: String) {
        guard let plan = Self.allCases.first(where: { $0.productID == productID }) else { return nil }
        self = plan
    }
}

enum PushSubscriptionCatalog {
    static let monthlyProductID = "zeroSixteen.stackconnect.push.monthly"
    static let yearlyProductID = "zeroSixteen.stackconnect.push.yearly"
    static let productIDs: [String] = PushSubscriptionPlan.allCases.map(\.productID)
    /// The introductory offer of both plans (U9).
    static let trialDays = 14

    /// What the paywall shows when the App Store can't be reached: the US
    /// prices of the plan (U1), with the trial.
    static func fallback(_ plan: PushSubscriptionPlan) -> PushSubscriptionProduct {
        switch plan {
        case .monthly:
            return PushSubscriptionProduct(plan: .monthly, displayPrice: "US$ 0.99", price: Decimal(string: "0.99") ?? 0,
                                           monthlyEquivalent: nil, trialDays: trialDays)
        case .yearly:
            return PushSubscriptionProduct(plan: .yearly, displayPrice: "US$ 9.99", price: Decimal(string: "9.99") ?? 0,
                                           monthlyEquivalent: "US$ 0.83", trialDays: trialDays)
        }
    }

    static var fallbackProducts: [PushSubscriptionProduct] { PushSubscriptionPlan.allCases.map(fallback) }
}

// MARK: - Product

/// A plan on sale in the current storefront.
struct PushSubscriptionProduct: Equatable, Sendable {
    let plan: PushSubscriptionPlan
    /// Localized, storefront-formatted price ("US$ 9.99").
    let displayPrice: String
    let price: Decimal
    /// The yearly price spread over 12 months ("US$ 0.83"); `nil` monthly.
    let monthlyEquivalent: String?
    /// The free trial this Apple ID can still get, in days; `nil` when it
    /// is not eligible (already used, or no introductory offer).
    let trialDays: Int?

    var hasFreeTrial: Bool { (trialDays ?? 0) > 0 }
}

// MARK: - Entitlement

/// An active StackConnect Push subscription of this Apple ID.
struct PushEntitlement: Equatable, Sendable {

    enum Source: String, Equatable, Sendable {
        /// Bought (paying now, or past its trial).
        case purchase
        /// In its free trial.
        case freeTrial
        /// Redeemed with an offer code (in the App Store, a link or the
        /// paywall's Redeem Code).
        case offerCode
    }

    let plan: PushSubscriptionPlan
    let source: Source
    /// When the free period (trial or code) ends; `nil` when paying.
    let freeUntil: Date?
    /// The end of the current period: when it renews.
    let renewsAt: Date?
    /// How many months a code gave for free; `nil` otherwise.
    let freeMonths: Int?
    /// The verified transaction the entitlement was read from, for revenue
    /// reporting (`PushRevenueReporting`). `nil` in the fakes and tests.
    let transaction: PushTransaction?

    init(plan: PushSubscriptionPlan, source: Source, freeUntil: Date? = nil, renewsAt: Date? = nil, freeMonths: Int? = nil,
         transaction: PushTransaction? = nil) {
        self.plan = plan
        self.source = source
        self.freeUntil = freeUntil
        self.renewsAt = renewsAt
        self.freeMonths = freeMonths
        self.transaction = transaction
    }

    /// Whole months between `start` and `end`, a half month or more counting
    /// as one (an offer code's free period).
    static func months(from start: Date, to end: Date, calendar: Calendar = .current) -> Int? {
        guard end > start else { return nil }
        let components = calendar.dateComponents([.month, .day], from: start, to: end)
        let months = (components.month ?? 0) + ((components.day ?? 0) >= 15 ? 1 : 0)
        return months > 0 ? months : nil
    }
}

// MARK: - Outcomes

enum PushPurchaseFailure: Equatable, Sendable {
    /// The plan isn't on sale (not loaded, not in this storefront).
    case productUnavailable
    /// The device or account can't make purchases (Screen Time, MDM).
    case notAllowed
    case network
    /// The App Store returned a transaction that failed JWS verification. It
    /// is left unfinished on purpose.
    case verificationFailed
    case unknown
}

/// Why a purchase, an offer code or a restore failed, with the store's
/// error code for analytics (`error_code` of `onboarding_push_purchase`).
struct PushStoreFailure: Equatable, Sendable {
    let reason: PushPurchaseFailure
    /// A safe descriptor of the StoreKit error (`AnalyticsErrorType`:
    /// `StoreKitError.networkError`, `NSError.SKErrorDomain.2`…) or a fixed
    /// local code (`product_not_found`, `no_window_scene`). Never a
    /// message. `nil` when unknown.
    let code: String?

    init(_ reason: PushPurchaseFailure, code: String? = nil) {
        self.reason = reason
        self.code = code
    }

    static let productUnavailable = PushStoreFailure(.productUnavailable)
    static let notAllowed = PushStoreFailure(.notAllowed)
    static let network = PushStoreFailure(.network)
    static let verificationFailed = PushStoreFailure(.verificationFailed)
    static let unknown = PushStoreFailure(.unknown)

    /// The `error_category` of the failure.
    var category: AnalyticsErrorCategory {
        switch reason {
        case .notAllowed:         return .forbidden
        case .network:            return .network
        // The App Store answered something that can't be trusted.
        case .verificationFailed: return .server
        case .productUnavailable, .unknown: return .unknown
        }
    }

    /// `error_category`, and `error_code` when it is a safe machine code.
    var analyticsParameters: [String: AnalyticsValue] {
        var parameters = category.parameters
        if let code = AnalyticsServerError.safeCode(code) {
            parameters[AnalyticsParameterKey.errorCode] = .string(code)
        }
        return parameters
    }
}

/// What a purchase did, in the app's own terms.
enum PushPurchaseOutcome: Equatable, Sendable {
    case purchased(PushEntitlement)
    /// The payment sheet was dismissed. Not an error.
    case cancelled
    /// Waiting for approval (Ask to Buy, SCA): it completes later.
    case pending
    case failed(PushStoreFailure)
}

/// What the App Store's offer code sheet did. The app never sees the code.
enum PushRedeemOutcome: Equatable, Sendable {
    case redeemed(PushEntitlement)
    /// Closed without a new subscription.
    case cancelled
    case failed(PushStoreFailure)
}

/// What Restore Purchases found.
enum PushRestoreOutcome: Equatable, Sendable {
    case restored(PushEntitlement)
    case nothingToRestore
    case failed(PushStoreFailure)
}
