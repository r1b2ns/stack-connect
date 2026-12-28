#if DEBUG
import Foundation
import StackCoreRust

// Subscriptions and offer codes of the fake App Store Connect content:
// every app has a "Premium" group with a monthly and a yearly
// subscription; the monthly one has a free "Friends and Family" offer with a
// custom code and a batch of one-time-use codes, and an older offer that was
// deactivated. Codes are fictional.
extension FakeAppStoreConnectCatalog {

    static func addOfferCodes(app: FakeASCAppSeed, to state: inout FakeAppStoreConnectState, clock: FakeClock) {
        let appSlug = slug(app.name)
        let monthly = SubscriptionProductInfo(
            id: "sub-\(appSlug)-monthly", name: "\(app.name) Premium Monthly",
            productId: "\(app.bundleId).premium.monthly", subscriptionPeriod: "ONE_MONTH",
            state: "APPROVED", groupLevel: 2
        )
        let yearly = SubscriptionProductInfo(
            id: "sub-\(appSlug)-yearly", name: "\(app.name) Premium Yearly",
            productId: "\(app.bundleId).premium.yearly", subscriptionPeriod: "ONE_YEAR",
            state: "APPROVED", groupLevel: 1
        )
        state.subscriptionGroups[app.id] = [
            SubscriptionGroupInfo(id: "subgroup-\(appSlug)", referenceName: "Premium", subscriptions: [monthly, yearly])
        ]

        let friends = OfferCodeInfo(
            id: "offer-\(appSlug)-friends", name: "Friends and Family",
            customerEligibilities: [.new, .expired], offerEligibility: .stackWithIntroOffers,
            offerMode: .freeTrial, duration: .oneMonth, numberOfPeriods: 1, active: true,
            totalNumberOfCodes: 1_000, productionCodeCount: 1_000, sandboxCodeCount: 0
        )
        let launch = OfferCodeInfo(
            id: "offer-\(appSlug)-launch", name: "Launch Week",
            customerEligibilities: [.new], offerEligibility: .replaceIntroOffers,
            offerMode: .freeTrial, duration: .twoWeeks, numberOfPeriods: 1, active: false,
            totalNumberOfCodes: 500, productionCodeCount: 500, sandboxCodeCount: 0
        )
        state.offerCodes[monthly.id] = [friends, launch]
        state.offerCodes[yearly.id] = []

        state.offerCodeCustomCodes[friends.id] = [
            OfferCodeCustomCodeInfo(
                id: "custom-\(appSlug)-friends", customCode: "FRIENDS2027", numberOfCodes: 500,
                createdDate: clock.iso(daysAgo: 3), expirationDate: dayString(clock.date(daysFromNow: 60)), active: true
            )
        ]
        state.offerCodeCustomCodes[launch.id] = [
            OfferCodeCustomCodeInfo(
                id: "custom-\(appSlug)-launch", customCode: "LAUNCHWEEK", numberOfCodes: 500,
                createdDate: clock.iso(daysAgo: 90), expirationDate: nil, active: false
            )
        ]

        let batch = OfferCodeOneTimeUseBatchInfo(
            id: "batch-\(appSlug)-friends", numberOfCodes: 500, createdDate: clock.iso(daysAgo: 2),
            expirationDate: dayString(clock.date(daysFromNow: 30)), active: true, environment: .production
        )
        state.offerCodeBatches[friends.id] = [batch]
        state.offerCodeBatchValues[batch.id] = fakeCodeValues(seed: appSlug, count: 500)
    }

    /// `count` fictional 11-character codes, the same on every launch.
    static func fakeCodeValues(seed: String, count: Int) -> [String] {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        var state: UInt64 = seed.unicodeScalars.reduce(1469598103934665603) { ($0 ^ UInt64($1.value)) &* 1099511628211 }
        func next() -> UInt64 {
            // SplitMix64
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
        return (0..<count).map { _ in
            String((0..<11).map { _ in alphabet[Int(next() % UInt64(alphabet.count))] })
        }
    }

    /// `YYYY-MM-DD` in UTC, App Store Connect's expiration format.
    static func dayString(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return OfferCodeDate.apiDay(date, calendar: calendar)
    }
}

// MARK: - Offer Codes capability

final class FakeASCOfferCodes: OfferCodes, @unchecked Sendable {

    private let team: FakeAppStoreConnectTeam
    private var state: FakeStateBox<FakeAppStoreConnectState> { team.state }

    init(team: FakeAppStoreConnectTeam) {
        self.team = team
        super.init(noHandle: .init())
    }

    required init(unsafeFromHandle handle: UInt64) {
        fatalError("Fake capabilities are never lifted from the FFI")
    }

    override func fetchSubscriptionGroups(appId: String) async throws -> [SubscriptionGroupInfo] {
        state.read { $0.subscriptionGroups[appId] ?? [] }
    }

    override func fetchSubscriptionTerritories(subscriptionId: String) async throws -> [String] {
        ["USA", "BRA", "DEU", "JPN"]
    }

    override func fetchOfferCodes(subscriptionId: String) async throws -> [OfferCodeInfo] {
        state.read { $0.offerCodes[subscriptionId] ?? [] }
    }

    override func createOfferCode(create: OfferCodeCreate) async throws -> OfferCodeInfo {
        try await createFreeOfferCode(
            subscriptionId: create.subscriptionId, name: create.name,
            customerEligibilities: create.customerEligibilities,
            offerEligibility: create.offerEligibility, duration: create.duration
        )
    }

    override func createFreeOfferCode(
        subscriptionId: String,
        name: String,
        customerEligibilities: [OfferCodeCustomerEligibility],
        offerEligibility: OfferCodeOfferEligibility,
        duration: OfferCodeDuration
    ) async throws -> OfferCodeInfo {
        try state.write { state in
            guard state.offerCodes[subscriptionId] != nil else {
                throw FakeCoreError.notFound("Subscription \(subscriptionId)")
            }
            let offer = OfferCodeInfo(
                id: FakeID.make("offer"), name: name, customerEligibilities: customerEligibilities,
                offerEligibility: offerEligibility, offerMode: .freeTrial, duration: duration,
                numberOfPeriods: 1, active: true, totalNumberOfCodes: 0, productionCodeCount: 0, sandboxCodeCount: 0
            )
            state.offerCodes[subscriptionId]?.append(offer)
            return offer
        }
    }

    override func deactivateOfferCode(offerCodeId: String) async throws -> OfferCodeInfo {
        try state.write { state in
            for (subscriptionId, offers) in state.offerCodes {
                guard let index = offers.firstIndex(where: { $0.id == offerCodeId }) else { continue }
                var offer = offers[index]
                offer.active = false
                state.offerCodes[subscriptionId]?[index] = offer
                state.offerCodeCustomCodes[offerCodeId] = state.offerCodeCustomCodes[offerCodeId]?.map { var code = $0; code.active = false; return code }
                state.offerCodeBatches[offerCodeId] = state.offerCodeBatches[offerCodeId]?.map { var batch = $0; batch.active = false; return batch }
                return offer
            }
            throw FakeCoreError.notFound("Offer code \(offerCodeId)")
        }
    }

    override func fetchCustomCodes(offerCodeId: String) async throws -> [OfferCodeCustomCodeInfo] {
        state.read { $0.offerCodeCustomCodes[offerCodeId] ?? [] }
    }

    override func createCustomCode(
        offerCodeId: String,
        customCode: String,
        numberOfCodes: UInt32,
        expirationDate: String?
    ) async throws -> OfferCodeCustomCodeInfo {
        // Like App Store Connect: a custom code needs at least 500 redemptions.
        guard numberOfCodes >= 500 else {
            throw StackError.Http(status: 409, message: "{\"errors\":[{\"status\":\"409\",\"code\":\"ENTITY_ERROR.ATTRIBUTE.INVALID\",\"title\":\"An attribute value is invalid.\",\"detail\":\"The given number of codes \(numberOfCodes) is invalid\"}]}")
        }
        let created = OfferCodeCustomCodeInfo(
            id: FakeID.make("custom"), customCode: customCode, numberOfCodes: numberOfCodes,
            createdDate: FakeClock.iso(Date()), expirationDate: expirationDate, active: true
        )
        state.write { state in
            state.offerCodeCustomCodes[offerCodeId, default: []].append(created)
            Self.bumpCodeCount(offerCodeId: offerCodeId, by: Int(numberOfCodes), in: &state)
        }
        return created
    }

    override func deactivateCustomCode(customCodeId: String) async throws -> OfferCodeCustomCodeInfo {
        try state.write { state in
            for (offerId, codes) in state.offerCodeCustomCodes {
                guard let index = codes.firstIndex(where: { $0.id == customCodeId }) else { continue }
                var code = codes[index]
                code.active = false
                state.offerCodeCustomCodes[offerId]?[index] = code
                return code
            }
            throw FakeCoreError.notFound("Custom code \(customCodeId)")
        }
    }

    override func fetchOneTimeUseBatches(offerCodeId: String) async throws -> [OfferCodeOneTimeUseBatchInfo] {
        state.read { $0.offerCodeBatches[offerCodeId] ?? [] }
    }

    override func createOneTimeUseBatch(
        offerCodeId: String,
        numberOfCodes: UInt32,
        expirationDate: String,
        environment: StackCoreRust.OfferCodeBatchEnvironment?
    ) async throws -> OfferCodeOneTimeUseBatchInfo {
        let created = OfferCodeOneTimeUseBatchInfo(
            id: FakeID.make("batch"), numberOfCodes: numberOfCodes, createdDate: FakeClock.iso(Date()),
            expirationDate: expirationDate, active: true, environment: environment ?? .production
        )
        state.write { state in
            state.offerCodeBatches[offerCodeId, default: []].append(created)
            state.offerCodeBatchValues[created.id] = FakeAppStoreConnectCatalog.fakeCodeValues(seed: created.id, count: Int(numberOfCodes))
            Self.bumpCodeCount(offerCodeId: offerCodeId, by: Int(numberOfCodes), in: &state)
        }
        return created
    }

    override func fetchOneTimeUseCodeValues(batchId: String) async throws -> [String] {
        try state.read { state in
            guard let values = state.offerCodeBatchValues[batchId] else {
                throw FakeCoreError.notFound("One-time-use batch \(batchId)")
            }
            return values
        }
    }

    override func deactivateOneTimeUseBatch(batchId: String) async throws -> OfferCodeOneTimeUseBatchInfo {
        try state.write { state in
            for (offerId, batches) in state.offerCodeBatches {
                guard let index = batches.firstIndex(where: { $0.id == batchId }) else { continue }
                var batch = batches[index]
                batch.active = false
                state.offerCodeBatches[offerId]?[index] = batch
                return batch
            }
            throw FakeCoreError.notFound("One-time-use batch \(batchId)")
        }
    }

    private static func bumpCodeCount(offerCodeId: String, by count: Int, in state: inout FakeAppStoreConnectState) {
        for (subscriptionId, offers) in state.offerCodes {
            guard let index = offers.firstIndex(where: { $0.id == offerCodeId }) else { continue }
            let total = Int(offers[index].totalNumberOfCodes ?? 0) + count
            let production = Int(offers[index].productionCodeCount ?? 0) + count
            state.offerCodes[subscriptionId]?[index].totalNumberOfCodes = UInt32(total)
            state.offerCodes[subscriptionId]?[index].productionCodeCount = UInt32(production)
            return
        }
    }
}
#endif
