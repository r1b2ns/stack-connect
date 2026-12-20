import Foundation
import StoreKit
import UIKit

// MARK: - Protocol

/// Reads whether this Apple ID has an active StackConnect Push
/// subscription. Split out for the screens that only gate on it (Settings ›
/// Push).
protocol PushEntitlementReading: AnyObject, Sendable {
    /// The active subscription, if any (a purchase, a trial, a redeemed code).
    func currentEntitlement() async -> PushEntitlement?
}

/// Restore Purchases: the paywall's, and Settings › Push's when no
/// subscription shows.
protocol PushPurchaseRestoring: AnyObject, Sendable {
    /// Syncs with the App Store, then reads the entitlement again.
    func restore() async -> PushRestoreOutcome
}

/// Sells and reads the StackConnect Push subscription. Keeps StoreKit behind
/// a seam so the paywall's ViewModel is unit tested (and the DEBUG fake data
/// mode runs) with a fake.
protocol PushSubscriptionPurchasing: PushEntitlementReading, PushPurchaseRestoring {
    /// The plans on sale, with this Apple ID's trial eligibility. Throws
    /// when the App Store can't be reached (the paywall shows the catalog's
    /// prices then).
    func products() async throws -> [PushSubscriptionProduct]
    /// The active subscription, if any (a purchase, a trial, a redeemed code).
    func currentEntitlement() async -> PushEntitlement?
    /// Buys `plan`. Never throws: every StoreKit result and error is mapped.
    func purchase(_ plan: PushSubscriptionPlan) async -> PushPurchaseOutcome
    /// Restore Purchases: syncs with the App Store, then reads the
    /// entitlement again.
    func restore() async -> PushRestoreOutcome
    /// Shows the App Store's offer code sheet; the app never sees the code.
    func redeemOfferCode() async -> PushRedeemOutcome
}

// MARK: - Transaction

/// The verified StoreKit transaction behind a `PushEntitlement`, reduced to
/// what revenue reporting reads, so the paywall is unit tested without real
/// StoreKit transactions. Equal by id and product: the StoreKit value is
/// only carried to the analytics vendor.
struct PushTransaction: Equatable, Sendable {
    let id: UInt64
    let productID: String
    /// `nil` in tests.
    let storeKitTransaction: Transaction?

    init(id: UInt64, productID: String, storeKitTransaction: Transaction? = nil) {
        self.id = id
        self.productID = productID
        self.storeKitTransaction = storeKitTransaction
    }

    init(_ transaction: Transaction) {
        self.init(id: transaction.id, productID: transaction.productID, storeKitTransaction: transaction)
    }

    static func == (lhs: PushTransaction, rhs: PushTransaction) -> Bool {
        lhs.id == rhs.id && lhs.productID == rhs.productID
    }
}

// MARK: - StoreKit 2 implementation

actor StoreKitPushSubscriptionPurchasing: PushSubscriptionPurchasing {

    /// After the offer code sheet closes, how long the redeemed transaction
    /// may take to show in `Transaction.currentEntitlements`.
    private let redeemSettleAttempts: Int
    private let redeemSettleInterval: Duration
    private var productsByID: [String: Product] = [:]
    /// The push service's owner id, sent as the purchase's
    /// `appAccountToken` (plan `push-billing.md` A1). `nil`: no token (the
    /// screens that only read or restore).
    private let owner: (any PushPurchaseOwnerProviding)?

    init(redeemSettleAttempts: Int = 5, redeemSettleInterval: Duration = .seconds(1),
         owner: (any PushPurchaseOwnerProviding)? = nil) {
        self.redeemSettleAttempts = redeemSettleAttempts
        self.redeemSettleInterval = redeemSettleInterval
        self.owner = owner
    }

    func products() async throws -> [PushSubscriptionProduct] {
        let products = try await Product.products(for: PushSubscriptionCatalog.productIDs)
        productsByID = Dictionary(products.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        Log.print.info("[PushSubscription] Loaded \(products.count) of \(PushSubscriptionCatalog.productIDs.count) products")
        var mapped: [PushSubscriptionProduct] = []
        for product in products {
            guard let plan = PushSubscriptionPlan(productID: product.id) else { continue }
            mapped.append(await Self.map(product, plan: plan))
        }
        return PushSubscriptionPlan.allCases.compactMap { plan in mapped.first { $0.plan == plan } }
    }

    /// Only App Store-signed transactions count: a StoreKit testing one
    /// (Xcode) can never turn push on (the push service refuses it), so with
    /// nothing else the app shows "no subscription", never "Activating your
    /// subscription…" (`PushEntitlementTransactionFilter`).
    func currentEntitlement() async -> PushEntitlement? {
        var best: PushEntitlement?
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result,
                  PushEntitlementTransactionFilter.isReportable(transaction.environment),
                  let entitlement = Self.entitlement(of: transaction) else { continue }
            // Yearly wins over Monthly when both show (an upgrade in flight).
            if best == nil || entitlement.plan == .yearly { best = entitlement }
        }
        return best
    }

    func purchase(_ plan: PushSubscriptionPlan) async -> PushPurchaseOutcome {
        do {
            guard let product = try await product(for: plan.productID) else {
                Log.print.error("[PushSubscription] \(plan.rawValue, privacy: .public) is not available")
                return .failed(PushStoreFailure(.productUnavailable, code: "product_not_found"))
            }
            let result = try await product.purchase(options: await purchaseOptions())
            switch result {
            case .success(.verified(let transaction)):
                await transaction.finish()
                guard let entitlement = Self.entitlement(of: transaction) else {
                    return .failed(PushStoreFailure(.unknown, code: "no_entitlement"))
                }
                Log.print.notice("[PushSubscription] Purchased \(plan.rawValue, privacy: .public)")
                return .purchased(entitlement)
            case .success(.unverified(_, let error)):
                Log.print.error("[PushSubscription] Unverified transaction: \(error.localizedDescription, privacy: .public)")
                return .failed(PushStoreFailure(.verificationFailed, code: AnalyticsErrorType.describe(error)))
            case .userCancelled:
                return .cancelled
            case .pending:
                return .pending
            @unknown default:
                return .failed(PushStoreFailure(.unknown, code: "unknown_result"))
            }
        } catch {
            Log.print.error("[PushSubscription] Purchase failed: \(error.localizedDescription, privacy: .public)")
            return Self.failure(for: error)
        }
    }

    func restore() async -> PushRestoreOutcome {
        do {
            try await AppStore.sync()
        } catch {
            Log.print.error("[PushSubscription] Restore failed: \(error.localizedDescription, privacy: .public)")
            if case StoreKitError.userCancelled = error { return .nothingToRestore }
            return .failed(Self.storeFailure(for: error))
        }
        guard let entitlement = await currentEntitlement() else { return .nothingToRestore }
        return .restored(entitlement)
    }

    func redeemOfferCode() async -> PushRedeemOutcome {
        let before = await currentEntitlement()
        guard let scene = await Self.activeScene() else {
            Log.print.error("[PushSubscription] No window scene for the offer code sheet")
            return .failed(PushStoreFailure(.unknown, code: "no_window_scene"))
        }
        do {
            try await AppStore.presentOfferCodeRedeemSheet(in: scene)
        } catch {
            Log.print.error("[PushSubscription] Offer code sheet failed: \(error.localizedDescription, privacy: .public)")
            return .failed(Self.storeFailure(for: error))
        }
        // The sheet returns when it closes; the redeemed transaction can
        // reach the entitlements a moment later.
        for attempt in 0..<max(redeemSettleAttempts, 1) {
            if let entitlement = await currentEntitlement(), entitlement != before {
                return .redeemed(entitlement)
            }
            if attempt + 1 < redeemSettleAttempts { try? await Task.sleep(for: redeemSettleInterval) }
        }
        return .cancelled
    }

    /// `appAccountToken(ownerId)` when the device is (or could be)
    /// registered with the push service; nothing otherwise: the purchase
    /// never waits on the push service, and the subscription is reported
    /// afterwards (`PushEntitlementSync`).
    func purchaseOptions() async -> Set<Product.PurchaseOption> {
        guard let owner else { return [] }
        guard let token = await owner.appAccountToken() else {
            Log.print.notice("[PushSubscription] Purchasing without an account token: no push service owner")
            return []
        }
        return [.appAccountToken(token)]
    }

    // MARK: - Private

    private func product(for productID: String) async throws -> Product? {
        if let cached = productsByID[productID] { return cached }
        let product = try await Product.products(for: [productID]).first
        productsByID[productID] = product
        return product
    }

    @MainActor
    private static func activeScene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }

    private static func map(_ product: Product, plan: PushSubscriptionPlan) async -> PushSubscriptionProduct {
        var trialDays: Int?
        if let subscription = product.subscription, let offer = subscription.introductoryOffer, offer.paymentMode == .freeTrial,
           await subscription.isEligibleForIntroOffer {
            trialDays = days(of: offer.period)
        }
        var monthly: String?
        if plan == .yearly {
            let perMonth = (product.price / 12 as NSDecimalNumber).rounding(accordingToBehavior: NSDecimalNumberHandler(
                roundingMode: .down, scale: 2, raiseOnExactness: false, raiseOnOverflow: false, raiseOnUnderflow: false, raiseOnDivideByZero: false))
            monthly = (perMonth as Decimal).formatted(product.priceFormatStyle)
        }
        return PushSubscriptionProduct(plan: plan, displayPrice: product.displayPrice, price: product.price,
                                       monthlyEquivalent: monthly, trialDays: trialDays)
    }

    private static func days(of period: Product.SubscriptionPeriod) -> Int {
        switch period.unit {
        case .day:   return period.value
        case .week:  return period.value * 7
        case .month: return period.value * 30
        case .year:  return period.value * 365
        @unknown default: return period.value
        }
    }

    /// A live, unrevoked subscription of the group; `nil` otherwise.
    static func entitlement(of transaction: Transaction, now: Date = .now) -> PushEntitlement? {
        guard let plan = PushSubscriptionPlan(productID: transaction.productID), transaction.revocationDate == nil else { return nil }
        if let expiration = transaction.expirationDate, expiration <= now { return nil }
        let source = source(of: transaction)
        let isFree = source != .purchase
        return PushEntitlement(
            plan: plan, source: source,
            freeUntil: isFree ? transaction.expirationDate : nil,
            renewsAt: transaction.expirationDate,
            freeMonths: source == .offerCode
                ? transaction.expirationDate.flatMap { PushEntitlement.months(from: transaction.purchaseDate, to: $0) } : nil,
            transaction: PushTransaction(transaction))
    }

    /// Trial, offer code or paid: the transaction's offer.
    static func source(of transaction: Transaction) -> PushEntitlement.Source {
        if #available(iOS 17.2, *) {
            switch transaction.offer?.type {
            case .some(.code):          return .offerCode
            case .some(.introductory):  return transaction.offer?.paymentMode == .freeTrial ? .freeTrial : .purchase
            default:                    return .purchase
            }
        }
        switch transaction.offerType {
        case .some(.code):         return .offerCode
        case .some(.introductory): return .freeTrial
        default:                   return .purchase
        }
    }

    static func failure(for error: Error) -> PushPurchaseOutcome {
        if case StoreKitError.userCancelled = error { return .cancelled }
        return .failed(storeFailure(for: error))
    }

    /// Why `error` failed a purchase, a code or a restore, with its safe
    /// descriptor as the code (`AnalyticsErrorType`: type and case or
    /// domain and code, never the message).
    static func storeFailure(for error: Error) -> PushStoreFailure {
        PushStoreFailure(reason(for: error), code: AnalyticsErrorType.describe(error))
    }

    private static func reason(for error: Error) -> PushPurchaseFailure {
        if let storeKitError = error as? StoreKitError {
            switch storeKitError {
            case .networkError:             return .network
            case .notAvailableInStorefront: return .productUnavailable
            case .notEntitled:              return .notAllowed
            default:                        return .unknown
            }
        }
        if let purchaseError = error as? Product.PurchaseError {
            switch purchaseError {
            case .productUnavailable: return .productUnavailable
            case .purchaseNotAllowed: return .notAllowed
            default:                  return .unknown
            }
        }
        if error is URLError { return .network }
        return .unknown
    }
}

// MARK: - Entitlement reporting

/// Tells the push service that this device's owner holds a subscription
/// (plan `push-billing.md` A2: `POST /v1/entitlements` with the
/// transactions' JWS). Called after a purchase, a restore and a redeemed
/// code. Never throws and never blocks the caller on the push service: the
/// purchase itself already succeeded. Live: `RelayPushEntitlementReporter`.
protocol PushEntitlementReporting: Sendable {
    func report(_ entitlement: PushEntitlement) async
}

/// Logs and sends nothing: the DEBUG fake data mode and the unit tests that
/// don't look at the report.
struct PushEntitlementReportingStub: PushEntitlementReporting {
    func report(_ entitlement: PushEntitlement) async {
        Log.print.info("[PushSubscription] Entitlement \(entitlement.plan.rawValue, privacy: .public) (\(entitlement.source.rawValue, privacy: .public)) not sent (stub)")
    }
}
