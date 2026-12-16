import Foundation
import StoreKit

// Settings › Push's "Subscription" section: the plan of this Apple ID's
// StackConnect Push subscription and where it stands (free trial, renews,
// expires with auto-renew off, payment issue). Kept free of StoreKit types
// (`PushSubscriptionRenewalSnapshot` carries StoreKit's values in) so the
// mapping and the ViewModel are unit tested.

// MARK: - Status

/// The StackConnect Push subscription of this Apple ID, as Settings › Push
/// shows it.
struct PushSubscriptionStatus: Equatable, Sendable {

    enum State: Equatable, Sendable {
        /// In its free trial; it renews (and charges) at `endsAt`.
        case freeTrial(endsAt: Date)
        /// Free through an offer code; it renews (and charges) at `endsAt`.
        case freePeriod(endsAt: Date)
        /// Paying; renews on `date`.
        case renews(on: Date)
        /// Auto-renew is off: the subscription ends on `date`.
        case expires(on: Date)
        /// The renewal failed; push keeps working until `until` while the App
        /// Store retries.
        case gracePeriod(until: Date)
        /// The renewal failed and the App Store is retrying (no grace period
        /// date known).
        case billingRetry
        /// Subscribed, without a date to show.
        case active

        /// A failed renewal: the section warns about the payment method.
        var hasPaymentIssue: Bool {
            switch self {
            case .gracePeriod, .billingRetry: return true
            default:                          return false
            }
        }
    }

    let plan: PushSubscriptionPlan
    let state: State
}

// MARK: - Snapshot

/// What StoreKit says about one subscription of the group
/// (`Product.SubscriptionInfo.Status`, its transaction and renewal info), in
/// plain values.
struct PushSubscriptionRenewalSnapshot: Equatable, Sendable {

    /// `Product.SubscriptionInfo.RenewalState`.
    enum RenewalState: Equatable, Sendable {
        case subscribed
        case inGracePeriod
        case inBillingRetryPeriod
        case expired
        case revoked
    }

    var productID: String
    var renewalState: RenewalState
    /// `RenewalInfo.willAutoRenew`.
    var willAutoRenew: Bool
    /// The end of the current period (`Transaction.expirationDate`).
    var expirationDate: Date?
    /// `RenewalInfo.renewalDate`; falls back to `expirationDate`.
    var renewalDate: Date?
    /// `RenewalInfo.gracePeriodExpirationDate`.
    var gracePeriodExpirationDate: Date?
    /// Trial, offer code or paid (`Transaction.offer`).
    var source: PushEntitlement.Source
}

extension PushSubscriptionStatus {

    /// The status of `snapshot`; `nil` when it is not a StackConnect Push
    /// plan or no longer active (expired, refunded).
    init?(snapshot: PushSubscriptionRenewalSnapshot) {
        guard let plan = PushSubscriptionPlan(productID: snapshot.productID) else { return nil }
        let state: State
        switch snapshot.renewalState {
        case .expired, .revoked:
            return nil
        case .inBillingRetryPeriod:
            state = .billingRetry
        case .inGracePeriod:
            state = (snapshot.gracePeriodExpirationDate ?? snapshot.expirationDate).map { .gracePeriod(until: $0) } ?? .billingRetry
        case .subscribed:
            guard let periodEnd = snapshot.expirationDate else {
                state = .active
                break
            }
            if !snapshot.willAutoRenew {
                state = .expires(on: periodEnd)
            } else {
                switch snapshot.source {
                case .freeTrial: state = .freeTrial(endsAt: periodEnd)
                case .offerCode: state = .freePeriod(endsAt: periodEnd)
                case .purchase:  state = .renews(on: snapshot.renewalDate ?? periodEnd)
                }
            }
        }
        self.init(plan: plan, state: state)
    }

    /// The one to show when the group reports several (Family Sharing, an
    /// upgrade in flight): an active one before a payment issue, Yearly
    /// before Monthly.
    static func preferred(among statuses: [PushSubscriptionStatus]) -> PushSubscriptionStatus? {
        statuses.min { lhs, rhs in
            let left = (lhs.state.hasPaymentIssue ? 1 : 0, lhs.plan == .yearly ? 0 : 1)
            let right = (rhs.state.hasPaymentIssue ? 1 : 0, rhs.plan == .yearly ? 0 : 1)
            return left < right
        }
    }
}

// MARK: - Reading

/// Reads the StackConnect Push subscription's plan and renewal status.
protocol PushSubscriptionStatusReading: Sendable {
    /// The subscription of this Apple ID; `nil` when there is none active.
    /// Throws when the App Store can't be read.
    func currentStatus() async throws -> PushSubscriptionStatus?
}

/// StoreKit 2: the group's statuses (`Product.SubscriptionInfo.status`),
/// through one of the plans' products.
struct StoreKitPushSubscriptionStatusReader: PushSubscriptionStatusReading {

    func currentStatus() async throws -> PushSubscriptionStatus? {
        let products = try await Product.products(for: PushSubscriptionCatalog.productIDs)
        guard let subscription = products.lazy.compactMap(\.subscription).first else {
            Log.print.error("[PushSubscription] No subscription product loaded for the status")
            return nil
        }
        let statuses = try await subscription.status
        let mapped = statuses.compactMap(Self.snapshot(of:)).compactMap(PushSubscriptionStatus.init(snapshot:))
        Log.print.info("[PushSubscription] \(statuses.count) status(es), \(mapped.count) active")
        return PushSubscriptionStatus.preferred(among: mapped)
    }

    /// A verified status in plain values; `nil` when StoreKit couldn't verify
    /// it.
    private static func snapshot(of status: Product.SubscriptionInfo.Status) -> PushSubscriptionRenewalSnapshot? {
        guard case .verified(let transaction) = status.transaction,
              case .verified(let renewal) = status.renewalInfo else { return nil }
        return PushSubscriptionRenewalSnapshot(
            productID: transaction.productID,
            renewalState: renewalState(of: status.state),
            willAutoRenew: renewal.willAutoRenew,
            expirationDate: transaction.expirationDate,
            renewalDate: renewal.renewalDate,
            gracePeriodExpirationDate: renewal.gracePeriodExpirationDate,
            source: StoreKitPushSubscriptionPurchasing.source(of: transaction))
    }

    private static func renewalState(of state: Product.SubscriptionInfo.RenewalState) -> PushSubscriptionRenewalSnapshot.RenewalState {
        switch state {
        case .subscribed:           return .subscribed
        case .inGracePeriod:        return .inGracePeriod
        case .inBillingRetryPeriod: return .inBillingRetryPeriod
        case .revoked:              return .revoked
        default:                    return .expired
        }
    }
}
