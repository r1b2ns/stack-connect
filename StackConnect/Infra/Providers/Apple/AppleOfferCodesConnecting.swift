import Foundation
import StackCoreRust

/// The slice of `AppleAccountConnection` the subscription offer code screens
/// need (plan `offer-codes.md`): subscription groups, offers of a
/// subscription, their custom codes and one-time-use batches, create and
/// deactivate. Lets the offer code ViewModels be driven by a mock in tests.
///
/// A key whose role can't manage subscriptions gets `StackError.Http(403)`
/// (see `OfferCodeErrorMessage`).
protocol AppleOfferCodesConnecting: Sendable {
    /// Whether the account's provider has the `offerCodes` capability.
    func supportsOfferCodes() -> Bool

    /// The app's subscription groups with their auto-renewable subscriptions.
    func fetchSubscriptionGroups(appId: String) async throws -> [OfferCodeSubscriptionGroupModel]

    /// The offers of a subscription.
    func fetchOfferCodes(subscriptionId: String) async throws -> [OfferCodeModel]

    /// Creates a free offer in every territory of the subscription.
    func createFreeOfferCode(
        subscriptionId: String,
        name: String,
        eligibilities: [OfferCodeEligibility],
        stacking: OfferCodeStacking,
        duration: OfferCodeFreeDuration
    ) async throws -> OfferCodeModel

    /// Deactivates an offer and every code of it (irreversible).
    func deactivateOfferCode(offerCodeId: String) async throws -> OfferCodeModel

    func fetchCustomCodes(offerCodeId: String) async throws -> [OfferCodeCustomCodeModel]

    /// `expirationDate` is `YYYY-MM-DD`, or `nil` for no expiration.
    func createCustomCode(
        offerCodeId: String,
        code: String,
        numberOfCodes: Int,
        expirationDate: String?
    ) async throws -> OfferCodeCustomCodeModel

    func deactivateCustomCode(customCodeId: String) async throws -> OfferCodeCustomCodeModel

    func fetchOneTimeUseBatches(offerCodeId: String) async throws -> [OfferCodeBatchModel]

    /// `expirationDate` is `YYYY-MM-DD`. Production batches hold 500–25,000 codes.
    func createOneTimeUseBatch(
        offerCodeId: String,
        numberOfCodes: Int,
        expirationDate: String
    ) async throws -> OfferCodeBatchModel

    /// The code values of a batch, one per entry.
    func fetchOneTimeUseCodeValues(batchId: String) async throws -> [String]

    func deactivateOneTimeUseBatch(batchId: String) async throws -> OfferCodeBatchModel

    /// The App Store link that redeems `code` for the app.
    func redemptionURL(appId: String, code: String) -> String
}

extension AppleAccountConnection: AppleOfferCodesConnecting {}

// MARK: - Mapping

/// Maps the Rust core's offer code types to the app's models (and back for
/// the create arguments). The core does no date logic, so dates are parsed here.
enum OfferCodeCoreMapper {

    static func group(_ info: StackCoreRust.SubscriptionGroupInfo) -> OfferCodeSubscriptionGroupModel {
        OfferCodeSubscriptionGroupModel(
            id: info.id,
            name: info.referenceName,
            subscriptions: info.subscriptions.map(subscription)
        )
    }

    static func subscription(_ info: StackCoreRust.SubscriptionProductInfo) -> OfferCodeSubscriptionModel {
        OfferCodeSubscriptionModel(
            id: info.id,
            name: info.name,
            productId: info.productId,
            period: info.subscriptionPeriod,
            state: info.state
        )
    }

    static func offer(_ info: StackCoreRust.OfferCodeInfo) -> OfferCodeModel {
        OfferCodeModel(
            id: info.id,
            name: info.name,
            customerEligibilities: info.customerEligibilities.compactMap(eligibility),
            offerEligibility: info.offerEligibility.flatMap(stacking),
            mode: info.offerMode.flatMap(mode),
            duration: info.duration.flatMap(duration),
            numberOfPeriods: info.numberOfPeriods.map(Int.init),
            isActive: info.active ?? true,
            totalNumberOfCodes: info.totalNumberOfCodes.map(Int.init),
            productionCodeCount: info.productionCodeCount.map(Int.init),
            sandboxCodeCount: info.sandboxCodeCount.map(Int.init)
        )
    }

    static func batch(_ info: StackCoreRust.OfferCodeOneTimeUseBatchInfo) -> OfferCodeBatchModel {
        OfferCodeBatchModel(
            id: info.id,
            numberOfCodes: info.numberOfCodes.map(Int.init),
            createdDate: OfferCodeDate.parse(info.createdDate),
            expirationDate: OfferCodeDate.parse(info.expirationDate),
            isActive: info.active ?? true,
            environment: info.environment.flatMap(environment)
        )
    }

    static func customCode(_ info: StackCoreRust.OfferCodeCustomCodeInfo) -> OfferCodeCustomCodeModel {
        OfferCodeCustomCodeModel(
            id: info.id,
            code: info.customCode,
            numberOfCodes: info.numberOfCodes.map(Int.init),
            createdDate: OfferCodeDate.parse(info.createdDate),
            expirationDate: OfferCodeDate.parse(info.expirationDate),
            isActive: info.active ?? true
        )
    }

    // MARK: Enums (core → app; unknown values are dropped)

    static func eligibility(_ value: StackCoreRust.OfferCodeCustomerEligibility) -> OfferCodeEligibility? {
        switch value {
        case .new: return .new
        case .existing: return .existing
        case .expired: return .expired
        case .unknown: return nil
        }
    }

    static func stacking(_ value: StackCoreRust.OfferCodeOfferEligibility) -> OfferCodeStacking? {
        switch value {
        case .stackWithIntroOffers: return .stackWithIntroOffers
        case .replaceIntroOffers: return .replaceIntroOffers
        case .unknown: return nil
        }
    }

    static func mode(_ value: StackCoreRust.OfferCodeMode) -> OfferCodeOfferMode? {
        switch value {
        case .freeTrial: return .freeTrial
        case .payAsYouGo: return .payAsYouGo
        case .payUpFront: return .payUpFront
        case .unknown: return nil
        }
    }

    static func duration(_ value: StackCoreRust.OfferCodeDuration) -> OfferCodeFreeDuration? {
        switch value {
        case .threeDays: return .threeDays
        case .oneWeek: return .oneWeek
        case .twoWeeks: return .twoWeeks
        case .oneMonth: return .oneMonth
        case .twoMonths: return .twoMonths
        case .threeMonths: return .threeMonths
        case .sixMonths: return .sixMonths
        case .oneYear: return .oneYear
        case .unknown: return nil
        }
    }

    static func environment(_ value: StackCoreRust.OfferCodeBatchEnvironment) -> OfferCodeBatchEnvironment? {
        switch value {
        case .production: return .production
        case .sandbox: return .sandbox
        case .unknown: return nil
        }
    }

    // MARK: Enums (app → core)

    static func core(_ value: OfferCodeEligibility) -> StackCoreRust.OfferCodeCustomerEligibility {
        switch value {
        case .new: return .new
        case .existing: return .existing
        case .expired: return .expired
        }
    }

    static func core(_ value: OfferCodeStacking) -> StackCoreRust.OfferCodeOfferEligibility {
        switch value {
        case .stackWithIntroOffers: return .stackWithIntroOffers
        case .replaceIntroOffers: return .replaceIntroOffers
        }
    }

    static func core(_ value: OfferCodeFreeDuration) -> StackCoreRust.OfferCodeDuration {
        switch value {
        case .threeDays: return .threeDays
        case .oneWeek: return .oneWeek
        case .twoWeeks: return .twoWeeks
        case .oneMonth: return .oneMonth
        case .twoMonths: return .twoMonths
        case .threeMonths: return .threeMonths
        case .sixMonths: return .sixMonths
        case .oneYear: return .oneYear
        }
    }
}

// MARK: - Errors

/// The message of a failed offer code call: a 403 means the key's role can't
/// manage subscriptions (plan D7/D10); anything else goes through
/// `AppleAPIErrorTranslator`. `PendingAgreements` keeps its own message.
enum OfferCodeErrorMessage {

    static func message(for error: Error) -> String {
        if isForbidden(error) {
            return forbidden
        }
        return AppleAPIErrorTranslator.friendlyMessage(for: error)
    }

    static func isForbidden(_ error: Error) -> Bool {
        guard case StackCoreRust.StackError.Http(let status, _) = error else { return false }
        return status == 403
    }

    static var forbidden: String {
        String(localized: "Your key's role can't manage subscriptions. Use a key with the Admin or App Manager role.",
               comment: "Offer codes: error when App Store Connect answers 403 (the API key's role can't manage subscriptions).")
    }
}
