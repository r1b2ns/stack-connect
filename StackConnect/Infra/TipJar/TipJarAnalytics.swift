import Foundation
import StackProtocols

// MARK: - Origin

/// Where the tip jar was opened from, reported as `source` on its purchase
/// events when not the Home.
enum TipJarOrigin: String, Equatable, Sendable {
    /// Home (`HomeRoute.tipJar`): no `source`.
    case home
    /// "Send a Tip" on the `tipJar` support sheet (`SupportSheetCoordinator`).
    case supportSheet = "support_sheet"

    /// The `source` parameter of its purchase events (none from the Home).
    var analyticsParameters: [String: AnalyticsValue] {
        self == .home ? [:] : [AnalyticsParameterKey.source: .string(rawValue)]
    }
}

// MARK: - Events

extension AnalyticsEvent {

    /// `purchase_tip` with its outcome and `product_id`; `error_category` on
    /// `failure`. A tip completed outside the purchase flow (Ask to Buy
    /// approval, interrupted purchase) is sent without a screen and with
    /// `trigger=background`. `source=support_sheet` when the tip jar was
    /// opened from the support sheet (`origin`). Never a price, receipt or
    /// transaction identifier.
    static func purchaseTip(
        productID: String,
        result: AnalyticsResult,
        errorCategory: AnalyticsErrorCategory? = nil,
        isDeferred: Bool = false,
        origin: TipJarOrigin = .home
    ) -> AnalyticsEvent {
        var parameters: [String: AnalyticsValue] = origin.analyticsParameters
        parameters[AnalyticsParameterKey.productId] = .string(productID)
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
