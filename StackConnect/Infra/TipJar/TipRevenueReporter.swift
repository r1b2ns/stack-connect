import Foundation
import StackProtocols
import StoreKit

// MARK: - Transaction

/// A verified tip transaction, reduced to what revenue reporting reads, so the
/// completion logic is unit tested without real StoreKit transactions.
struct TipTransaction: Sendable {
    let id: UInt64
    let productID: String
    /// Refunded or revoked by the App Store: never counted as revenue.
    let isRevoked: Bool
    /// `nil` in tests.
    let storeKitTransaction: Transaction?

    init(id: UInt64, productID: String, isRevoked: Bool = false, storeKitTransaction: Transaction? = nil) {
        self.id = id
        self.productID = productID
        self.isRevoked = isRevoked
        self.storeKitTransaction = storeKitTransaction
    }

    init(_ transaction: Transaction) {
        self.init(
            id: transaction.id,
            productID: transaction.productID,
            isRevoked: transaction.revocationDate != nil,
            storeKitTransaction: transaction
        )
    }
}

// MARK: - Protocol

/// Reports the revenue of each completed tip to analytics exactly once, even
/// when both the purchase flow (`StoreKitTipJarService`) and the transaction
/// observer (`TipJarTransactionObserver`) see the same transaction.
protocol TipRevenueReporting: Sendable {
    /// Logs `transaction`'s revenue unless it is revoked or was already
    /// reported. Returns `true` only when this call reported it, so the caller
    /// knows it is the first to see the completed tip.
    func reportCompletedTip(_ transaction: TipTransaction) async -> Bool
}

// MARK: - Implementation

/// The ids of reported transactions are persisted (the most recent
/// `maxRememberedIDs`), so a purchase reported right before the app was
/// killed, and delivered again by `Transaction.unfinished` on the next launch,
/// is not logged twice.
///
/// The claim happens whatever the analytics setting: the opt-out gate lives in
/// `AnalyticsRevenueLogging` (`AnalyticsService.logPurchase`), so an opted-out
/// user's purchase is claimed but never sent.
///
/// `@unchecked Sendable`: the only mutable state (the persisted ids) is read
/// and written under `lock`.
final class TipRevenueReporter: TipRevenueReporting, @unchecked Sendable {

    typealias PurchaseLogger = @MainActor @Sendable (AnalyticsPurchase) -> Void

    static let shared = TipRevenueReporter()

    /// `UserDefaults` key: the ids (as strings) of the reported transactions.
    static let reportedTransactionIDsKey = "tipJar.reportedTransactionIDs"
    /// How many ids are kept. Tips are rare: this covers far more than the
    /// window in which StoreKit can deliver one transaction twice.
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

    func reportCompletedTip(_ transaction: TipTransaction) async -> Bool {
        guard !transaction.isRevoked else {
            Log.print.notice("[TipJar] Not reporting revoked transaction for \(transaction.productID, privacy: .public)")
            return false
        }
        guard claim(transaction.id) else {
            Log.print.info("[TipJar] Transaction for \(transaction.productID, privacy: .public) already reported")
            return false
        }
        await logPurchase(AnalyticsPurchase(
            transactionID: transaction.id,
            productID: transaction.productID,
            storeKitTransaction: transaction.storeKitTransaction
        ))
        Log.print.info("[TipJar] Reported revenue for \(transaction.productID, privacy: .public)")
        return true
    }

    // MARK: - Private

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

// MARK: - Completion

/// The StoreKit-free completion steps shared by the purchase flow and the
/// transaction observer: report the revenue (once), then finish.
enum TipTransactionCompletion {

    /// Purchase flow: a verified result is reported then finished; every other
    /// result reports nothing (an unverified one also stays unfinished).
    static func completePurchase(
        _ result: TipPurchaseOutcomeMapper.StoreResult,
        transaction: TipTransaction?,
        reporter: any TipRevenueReporting,
        finish: @Sendable () async -> Void
    ) async -> TipPurchaseOutcome {
        if result == .verified, let transaction {
            _ = await reporter.reportCompletedTip(transaction)
            await finish()
        }
        return TipPurchaseOutcomeMapper.outcome(for: result)
    }

    /// Observer: a verified tip transaction delivered by `Transaction.updates`
    /// or `Transaction.unfinished`. Reports its revenue unless the purchase
    /// flow already did, finishes it, records a completed (not revoked) tip,
    /// and tracks `purchase_tip` `success` only when this is the first report
    /// (a deferred completion the purchase flow never saw succeed).
    static func completeObserved(
        _ transaction: TipTransaction,
        reporter: any TipRevenueReporting,
        finish: @Sendable () async -> Void,
        onTipCompleted: @Sendable () async -> Void,
        track: @escaping @MainActor @Sendable (AnalyticsEvent) -> Void
    ) async {
        let isFirstReport = await reporter.reportCompletedTip(transaction)
        await finish()
        guard !transaction.isRevoked else { return }
        await onTipCompleted()
        if isFirstReport {
            await track(.purchaseTip(productID: transaction.productID, result: .success, isDeferred: true))
        }
    }
}
