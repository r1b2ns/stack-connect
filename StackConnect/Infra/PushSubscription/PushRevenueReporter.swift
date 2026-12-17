import Foundation

// MARK: - Protocol

/// Reports the revenue of a completed StackConnect Push purchase (or a
/// redeemed offer code) to analytics exactly once per transaction: GA4
/// `in_app_purchase`, read from the StoreKit transaction (price, currency).
/// StoreKit 2 purchases are not picked up by the Firebase SDK on its own.
protocol PushRevenueReporting: Sendable {
    /// Logs `transaction`'s revenue unless it was already reported. Returns
    /// `true` only when this call reported it.
    @discardableResult
    func reportCompletedPurchase(_ transaction: PushTransaction) async -> Bool
}

// MARK: - Implementation

/// Like `TipRevenueReporter`: the ids of reported transactions are persisted
/// (the most recent `maxRememberedIDs`), so a transaction seen again (a
/// second purchase attempt of an already active plan, a relaunch) is never
/// logged twice. The opt-out gate lives in `AnalyticsRevenueLogging`
/// (`AnalyticsService.logPurchase`).
///
/// `@unchecked Sendable`: the only mutable state (the persisted ids) is read
/// and written under `lock`.
final class PushRevenueReporter: PushRevenueReporting, @unchecked Sendable {

    typealias PurchaseLogger = @MainActor @Sendable (AnalyticsPurchase) -> Void

    static let shared = PushRevenueReporter()

    /// `UserDefaults` key: the ids (as strings) of the reported transactions.
    /// Kept by Delete All Accounts (`AppPreferencesWipePolicy`), like the tips'.
    static let reportedTransactionIDsKey = "pushSubscription.reportedTransactionIDs"
    static let maxRememberedIDs = 50

    private let defaults: UserDefaults
    private let logPurchase: PurchaseLogger
    private let lock = NSLock()

    init(
        defaults: UserDefaults = .standard,
        logPurchase: @escaping PurchaseLogger = { AnalyticsService.shared.logPurchase($0) }
    ) {
        self.defaults = defaults
        self.logPurchase = logPurchase
    }

    @discardableResult
    func reportCompletedPurchase(_ transaction: PushTransaction) async -> Bool {
        guard claim(transaction.id) else {
            Log.print.info("[PushSubscription] Transaction for \(transaction.productID, privacy: .public) already reported")
            return false
        }
        await logPurchase(AnalyticsPurchase(
            transactionID: transaction.id,
            productID: transaction.productID,
            storeKitTransaction: transaction.storeKitTransaction
        ))
        Log.print.info("[PushSubscription] Reported revenue for \(transaction.productID, privacy: .public)")
        return true
    }

    /// Atomically records `id`. `false` when it was already recorded.
    private func claim(_ id: UInt64) -> Bool {
        lock.withLock {
            var ids = defaults.stringArray(forKey: Self.reportedTransactionIDsKey) ?? []
            let key = String(id)
            guard !ids.contains(key) else { return false }
            ids.append(key)
            if ids.count > Self.maxRememberedIDs {
                ids.removeFirst(ids.count - Self.maxRememberedIDs)
            }
            defaults.set(ids, forKey: Self.reportedTransactionIDsKey)
            return true
        }
    }
}

/// Reports nothing: the DEBUG fake data mode and the default of
/// `PushOnboardingDependencies` (no real transaction to log).
struct NoPushRevenueReporting: PushRevenueReporting {
    @discardableResult
    func reportCompletedPurchase(_ transaction: PushTransaction) async -> Bool { false }
}
