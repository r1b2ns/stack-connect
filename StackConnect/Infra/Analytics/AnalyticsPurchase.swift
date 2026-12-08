import Foundation
import StoreKit

/// A verified, completed StoreKit 2 in-app purchase handed to analytics so the
/// vendor can record its revenue (GA4 `in_app_purchase`).
///
/// StoreKit 1 purchases are picked up by Firebase on its own; StoreKit 2 ones
/// are not, so every completed purchase must be handed over explicitly
/// (`AnalyticsRevenueLogging.logPurchase`).
struct AnalyticsPurchase: Sendable {
    /// StoreKit's transaction identifier. Used on device only (de-duplication,
    /// logs): never sent as an event parameter.
    let transactionID: UInt64
    /// The App Store product ID (a fixed catalog value, never user data).
    let productID: String
    /// The StoreKit transaction itself, which the Firebase SDK reads price,
    /// currency and quantity from. `nil` in tests, where none can be built:
    /// providers then have nothing to forward.
    let storeKitTransaction: Transaction?

    init(transactionID: UInt64, productID: String, storeKitTransaction: Transaction? = nil) {
        self.transactionID = transactionID
        self.productID = productID
        self.storeKitTransaction = storeKitTransaction
    }
}

/// Records the revenue of completed in-app purchases. Split from
/// `AnalyticsTracking` (interface segregation): only the purchase flows need it.
///
/// Implementations apply the same opt-out gate as `track`: nothing is handed
/// to a provider while the user turned analytics off.
@MainActor
protocol AnalyticsRevenueLogging: AnyObject {
    func logPurchase(_ purchase: AnalyticsPurchase)
}
