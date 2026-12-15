#if DEBUG
import Foundation

/// StackConnect Push without the App Store: the DEBUG fake data mode's
/// purchases (launch arguments, `FakePushOnboardingScenario`) and the unit
/// tests' double. Every answer is scripted; the entitlement it grants is kept
/// so a later read sees it, as StoreKit would.
final class FakePushSubscriptionPurchasing: PushSubscriptionPurchasing, @unchecked Sendable {

    enum PurchaseResult: String, CaseIterable, Sendable {
        case success
        case cancelled
        case pending
        case failed
    }

    enum RedeemResult: String, CaseIterable, Sendable {
        case redeemed
        case cancelled
        case failed
    }

    enum RestoreResult: String, CaseIterable, Sendable {
        case restored
        case none
        case failed
    }

    /// The free period an offer code gives in the fake (the prototype's
    /// "3 months free"), and the fixed dates the screens show.
    static let codeMonths = 3
    static let referenceDate = Date(timeIntervalSince1970: 1_765_756_800) // Dec 15, 2025, 00:00 UTC
    static var codeEnds: Date { Calendar(identifier: .gregorian).date(byAdding: .month, value: codeMonths, to: referenceDate) ?? referenceDate }

    private let lock = NSLock()
    private var entitlement: PushEntitlement?
    private let isTrialEligible: Bool
    private let productsFail: Bool
    private let purchaseResult: PurchaseResult
    private let redeemResult: RedeemResult
    private let restoreResult: RestoreResult
    private let delay: Duration

    private(set) var purchasedPlans: [PushSubscriptionPlan] = []
    private(set) var redeemCount = 0
    private(set) var restoreCount = 0

    init(entitlement: PushEntitlement? = nil,
         isTrialEligible: Bool = true,
         productsFail: Bool = false,
         purchaseResult: PurchaseResult = .success,
         redeemResult: RedeemResult = .redeemed,
         restoreResult: RestoreResult = .none,
         delay: Duration = .zero) {
        self.entitlement = entitlement
        self.isTrialEligible = isTrialEligible
        self.productsFail = productsFail
        self.purchaseResult = purchaseResult
        self.redeemResult = redeemResult
        self.restoreResult = restoreResult
        self.delay = delay
    }

    /// An offer code redeemed before the onboarding (the "Already
    /// subscribed" path): Yearly, free for three months.
    static var redeemedCodeEntitlement: PushEntitlement {
        PushEntitlement(plan: .yearly, source: .offerCode, freeUntil: codeEnds, renewsAt: codeEnds, freeMonths: codeMonths)
    }

    func products() async throws -> [PushSubscriptionProduct] {
        await wait()
        if productsFail { throw URLError(.notConnectedToInternet) }
        return PushSubscriptionCatalog.fallbackProducts.map { product in
            PushSubscriptionProduct(plan: product.plan, displayPrice: product.displayPrice, price: product.price,
                                    monthlyEquivalent: product.monthlyEquivalent,
                                    trialDays: isTrialEligible ? PushSubscriptionCatalog.trialDays : nil)
        }
    }

    func currentEntitlement() async -> PushEntitlement? {
        lock.withLock { entitlement }
    }

    func purchase(_ plan: PushSubscriptionPlan) async -> PushPurchaseOutcome {
        await wait()
        lock.withLock { purchasedPlans.append(plan) }
        switch purchaseResult {
        case .success:
            let trialEnds = Calendar(identifier: .gregorian).date(byAdding: .day, value: PushSubscriptionCatalog.trialDays, to: Self.referenceDate)
            let granted = isTrialEligible
                ? PushEntitlement(plan: plan, source: .freeTrial, freeUntil: trialEnds, renewsAt: trialEnds)
                : PushEntitlement(plan: plan, source: .purchase, renewsAt: Self.referenceDate)
            lock.withLock { entitlement = granted }
            return .purchased(granted)
        case .cancelled: return .cancelled
        case .pending:   return .pending
        case .failed:    return .failed(.network)
        }
    }

    func restore() async -> PushRestoreOutcome {
        await wait()
        lock.withLock { restoreCount += 1 }
        switch restoreResult {
        case .restored:
            let restored = lock.withLock { () -> PushEntitlement in
                let value = entitlement ?? PushEntitlement(plan: .yearly, source: .purchase, renewsAt: Self.codeEnds)
                entitlement = value
                return value
            }
            return .restored(restored)
        case .none:   return .nothingToRestore
        case .failed: return .failed
        }
    }

    func redeemOfferCode() async -> PushRedeemOutcome {
        await wait()
        lock.withLock { redeemCount += 1 }
        switch redeemResult {
        case .redeemed:
            let granted = Self.redeemedCodeEntitlement
            lock.withLock { entitlement = granted }
            return .redeemed(granted)
        case .cancelled: return .cancelled
        case .failed:    return .failed
        }
    }

    private func wait() async {
        guard delay > .zero else { return }
        try? await Task.sleep(for: delay)
    }
}

/// Records what would be sent to the push service.
final class RecordingPushEntitlementReporter: PushEntitlementReporting, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [PushEntitlement] = []
    var reported: [PushEntitlement] { lock.withLock { stored } }

    func report(_ entitlement: PushEntitlement) async {
        lock.withLock { stored.append(entitlement) }
    }
}
#endif
