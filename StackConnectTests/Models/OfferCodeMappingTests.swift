import XCTest
import StackCoreRust
@testable import StackConnect

/// Core → app mapping of offer codes, dates, the CSV export and the 403 message.
final class OfferCodeMappingTests: XCTestCase {

    func testOfferMapping() {
        let info = OfferCodeInfo(
            id: "o1", name: "Friends", customerEligibilities: [.new, .unknown(raw: "FUTURE"), .expired],
            offerEligibility: .replaceIntroOffers, offerMode: .freeTrial, duration: .twoWeeks,
            numberOfPeriods: 1, active: nil, totalNumberOfCodes: 510, productionCodeCount: 500, sandboxCodeCount: 10
        )

        let offer = OfferCodeCoreMapper.offer(info)

        XCTAssertEqual(offer.customerEligibilities, [.new, .expired])
        XCTAssertEqual(offer.offerEligibility, .replaceIntroOffers)
        XCTAssertEqual(offer.mode, .freeTrial)
        XCTAssertEqual(offer.duration, .twoWeeks)
        XCTAssertTrue(offer.isActive, "no active flag reads as active")
        XCTAssertEqual(offer.totalNumberOfCodes, 510)
        XCTAssertEqual(offer.summary, "\(OfferCodeOfferMode.freeTrial.title) · \(OfferCodeFreeDuration.twoWeeks.title)")
    }

    func testUnknownEnumsAreDropped() {
        XCTAssertNil(OfferCodeCoreMapper.duration(.unknown(raw: "TEN_YEARS")))
        XCTAssertNil(OfferCodeCoreMapper.mode(.unknown(raw: "X")))
        XCTAssertNil(OfferCodeCoreMapper.stacking(.unknown(raw: "X")))
        XCTAssertNil(OfferCodeCoreMapper.environment(.unknown(raw: "X")))
    }

    func testEveryAppEnumRoundTrips() {
        for value in OfferCodeFreeDuration.allCases {
            XCTAssertEqual(OfferCodeCoreMapper.duration(OfferCodeCoreMapper.core(value)), value)
        }
        for value in OfferCodeEligibility.allCases {
            XCTAssertEqual(OfferCodeCoreMapper.eligibility(OfferCodeCoreMapper.core(value)), value)
        }
        for value in OfferCodeStacking.allCases {
            XCTAssertEqual(OfferCodeCoreMapper.stacking(OfferCodeCoreMapper.core(value)), value)
        }
    }

    func testGroupAndBatchMapping() {
        let group = OfferCodeCoreMapper.group(SubscriptionGroupInfo(id: "g", referenceName: nil, subscriptions: [
            SubscriptionProductInfo(id: "s", name: nil, productId: "com.example.monthly", subscriptionPeriod: "ONE_MONTH", state: "APPROVED", groupLevel: 1)
        ]))
        XCTAssertEqual(group.subscriptions.first?.displayName, "com.example.monthly")

        let batch = OfferCodeCoreMapper.batch(OfferCodeOneTimeUseBatchInfo(
            id: "b", numberOfCodes: 500, createdDate: "2026-12-28T10:00:00Z", expirationDate: "2027-01-31",
            active: false, environment: .sandbox
        ))
        XCTAssertEqual(batch.numberOfCodes, 500)
        XCTAssertNotNil(batch.createdDate)
        XCTAssertEqual(batch.expirationDate.map { OfferCodeDate.apiDay($0, calendar: Self.utc) }, "2027-01-31")
        XCTAssertFalse(batch.isActive)
        XCTAssertEqual(batch.environment, .sandbox)
    }

    func testApiDay() {
        let date = Self.utc.date(from: DateComponents(year: 2027, month: 3, day: 5, hour: 23))!
        XCTAssertEqual(OfferCodeDate.apiDay(date, calendar: Self.utc), "2027-03-05")
        XCTAssertNil(OfferCodeDate.parse(""))
        XCTAssertNil(OfferCodeDate.parse(nil))
    }

    func testForbiddenMessage() {
        XCTAssertTrue(OfferCodeErrorMessage.isForbidden(StackError.Http(status: 403, message: "")))
        XCTAssertFalse(OfferCodeErrorMessage.isForbidden(StackError.Http(status: 404, message: "")))
        XCTAssertFalse(OfferCodeErrorMessage.isForbidden(StackError.PendingAgreements(message: "")))
        XCTAssertEqual(OfferCodeErrorMessage.message(for: StackError.Http(status: 403, message: "")), OfferCodeErrorMessage.forbidden)
    }

    func testCSVAndFileName() {
        XCTAssertEqual(OfferCodeBatchExporter.csv(["A1", "", " B2 "]), "code\nA1\nB2\n")
        XCTAssertEqual(OfferCodeBatchExporter.fileName(offerName: "Friends & Family", batchId: "b/1"), "offer-codes-friends-family-b1.csv")
        XCTAssertEqual(OfferCodeBatchExporter.fileName(offerName: "!!", batchId: "b1"), "offer-codes-b1.csv")
    }

    private static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }
}
