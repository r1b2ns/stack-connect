import Foundation
import StackProtocols

// MARK: - Events

extension AnalyticsEvent {

    /// `purchase_tip` with its outcome and `product_id`; `error_category` on
    /// `failure`. A tip completed outside the purchase flow (Ask to Buy
    /// approval, interrupted purchase) is sent without a screen and with
    /// `trigger=background`. Never a price, receipt or transaction identifier.
    static func purchaseTip(
        productID: String,
        result: AnalyticsResult,
        errorCategory: AnalyticsErrorCategory? = nil,
        isDeferred: Bool = false
    ) -> AnalyticsEvent {
        var parameters: [String: AnalyticsValue] = [AnalyticsParameterKey.productId: .string(productID)]
        if let errorCategory {
            parameters.merge(errorCategory.parameters) { _, category in category }
        }
        if isDeferred {
            parameters[AnalyticsParameterKey.trigger] = .string(SyncTrigger.background.rawValue)
        }
        return .action(.purchaseTip, on: isDeferred ? nil : .tipJar, result: result, parameters: parameters)
    }
}

// MARK: - Error categories

extension AnalyticsErrorCategory {

    /// Classifies a failed tip purchase.
    init(tipFailure failure: TipPurchaseFailure) {
        switch failure {
        case .network: self = .network
        case .notAllowed: self = .forbidden
        // The App Store answered a transaction that failed verification.
        case .verificationFailed: self = .server
        case .productUnavailable, .unknown: self = .unknown
        }
    }

    /// Classifies an error thrown while loading the tips.
    init(tipLoadError error: Error) {
        if case .failed(let failure) = TipPurchaseOutcomeMapper.outcome(for: error) {
            self.init(tipFailure: failure)
        } else {
            self = .unknown
        }
    }
}
