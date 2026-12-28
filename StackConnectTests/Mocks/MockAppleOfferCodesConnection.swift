import Foundation
@testable import StackConnect

/// Drives the offer code ViewModels without the network. Records every call.
final class MockAppleOfferCodesConnection: AppleOfferCodesConnecting, @unchecked Sendable {

    struct CreatedOffer: Equatable {
        let subscriptionId: String
        let name: String
        let eligibilities: [OfferCodeEligibility]
        let stacking: OfferCodeStacking
        let duration: OfferCodeFreeDuration
    }

    struct CreatedCustomCode: Equatable {
        let offerCodeId: String
        let code: String
        let numberOfCodes: Int
        let expirationDate: String?
    }

    struct CreatedBatch: Equatable {
        let offerCodeId: String
        let numberOfCodes: Int
        let expirationDate: String
    }

    var supports = true
    var groups: [OfferCodeSubscriptionGroupModel] = []
    var offersBySubscription: [String: [OfferCodeModel]] = [:]
    var customCodes: [OfferCodeCustomCodeModel] = []
    var batches: [OfferCodeBatchModel] = []
    var codeValues: [String] = []

    var groupsError: Error?
    var offersError: Error?
    var codesError: Error?
    var createError: Error?
    var deactivateError: Error?
    var valuesError: Error?

    var createdOfferResult: OfferCodeModel?
    private(set) var createdOffers: [CreatedOffer] = []
    private(set) var createdCustomCodes: [CreatedCustomCode] = []
    private(set) var createdBatches: [CreatedBatch] = []
    private(set) var deactivatedOffers: [String] = []
    private(set) var deactivatedCustomCodes: [String] = []
    private(set) var deactivatedBatches: [String] = []
    private(set) var groupRequests: [String] = []
    private(set) var offerRequests: [String] = []

    func supportsOfferCodes() -> Bool { supports }

    func fetchSubscriptionGroups(appId: String) async throws -> [OfferCodeSubscriptionGroupModel] {
        groupRequests.append(appId)
        if let groupsError { throw groupsError }
        return groups
    }

    func fetchOfferCodes(subscriptionId: String) async throws -> [OfferCodeModel] {
        offerRequests.append(subscriptionId)
        if let offersError { throw offersError }
        return offersBySubscription[subscriptionId] ?? []
    }

    func createFreeOfferCode(
        subscriptionId: String,
        name: String,
        eligibilities: [OfferCodeEligibility],
        stacking: OfferCodeStacking,
        duration: OfferCodeFreeDuration
    ) async throws -> OfferCodeModel {
        createdOffers.append(CreatedOffer(subscriptionId: subscriptionId, name: name, eligibilities: eligibilities,
                                          stacking: stacking, duration: duration))
        if let createError { throw createError }
        return createdOfferResult ?? .stub(id: "created", name: name, duration: duration)
    }

    func deactivateOfferCode(offerCodeId: String) async throws -> OfferCodeModel {
        deactivatedOffers.append(offerCodeId)
        if let deactivateError { throw deactivateError }
        return .stub(id: offerCodeId, isActive: false)
    }

    func fetchCustomCodes(offerCodeId: String) async throws -> [OfferCodeCustomCodeModel] {
        if let codesError { throw codesError }
        return customCodes
    }

    func createCustomCode(offerCodeId: String, code: String, numberOfCodes: Int, expirationDate: String?) async throws -> OfferCodeCustomCodeModel {
        createdCustomCodes.append(CreatedCustomCode(offerCodeId: offerCodeId, code: code, numberOfCodes: numberOfCodes,
                                                    expirationDate: expirationDate))
        if let createError { throw createError }
        return OfferCodeCustomCodeModel(id: "custom-new", code: code, numberOfCodes: numberOfCodes,
                                        createdDate: Date(), expirationDate: nil, isActive: true)
    }

    func deactivateCustomCode(customCodeId: String) async throws -> OfferCodeCustomCodeModel {
        deactivatedCustomCodes.append(customCodeId)
        if let deactivateError { throw deactivateError }
        return OfferCodeCustomCodeModel(id: customCodeId, code: "CODE", numberOfCodes: 1, createdDate: nil,
                                        expirationDate: nil, isActive: false)
    }

    func fetchOneTimeUseBatches(offerCodeId: String) async throws -> [OfferCodeBatchModel] {
        if let codesError { throw codesError }
        return batches
    }

    func createOneTimeUseBatch(offerCodeId: String, numberOfCodes: Int, expirationDate: String) async throws -> OfferCodeBatchModel {
        createdBatches.append(CreatedBatch(offerCodeId: offerCodeId, numberOfCodes: numberOfCodes, expirationDate: expirationDate))
        if let createError { throw createError }
        return OfferCodeBatchModel(id: "batch-new", numberOfCodes: numberOfCodes, createdDate: Date(),
                                   expirationDate: nil, isActive: true, environment: .production)
    }

    func fetchOneTimeUseCodeValues(batchId: String) async throws -> [String] {
        if let valuesError { throw valuesError }
        return codeValues
    }

    func deactivateOneTimeUseBatch(batchId: String) async throws -> OfferCodeBatchModel {
        deactivatedBatches.append(batchId)
        if let deactivateError { throw deactivateError }
        return OfferCodeBatchModel(id: batchId, numberOfCodes: 500, createdDate: nil, expirationDate: nil,
                                   isActive: false, environment: .production)
    }

    func redemptionURL(appId: String, code: String) -> String {
        "https://apps.apple.com/redeem?ctx=offercodes&id=\(appId)&code=\(code)"
    }
}

extension OfferCodeModel {
    static func stub(
        id: String,
        name: String? = "Offer",
        duration: OfferCodeFreeDuration = .oneMonth,
        isActive: Bool = true,
        total: Int? = 10
    ) -> OfferCodeModel {
        OfferCodeModel(
            id: id, name: name, customerEligibilities: [.new], offerEligibility: .stackWithIntroOffers,
            mode: .freeTrial, duration: duration, numberOfPeriods: 1, isActive: isActive,
            totalNumberOfCodes: total, productionCodeCount: total, sandboxCodeCount: 0
        )
    }
}

extension OfferCodeSubscriptionModel {
    static func stub(id: String, name: String = "Premium Monthly") -> OfferCodeSubscriptionModel {
        OfferCodeSubscriptionModel(id: id, name: name, productId: "com.example.\(id)", period: "ONE_MONTH", state: "APPROVED")
    }
}
