import XCTest
import StoreKit
import StackProtocols
@testable import StackConnect

/// The subscription's catalog, the StoreKit error mapping and the fake the
/// fake data mode and the paywall tests use.
final class PushSubscriptionPurchasingTests: XCTestCase {

    // MARK: Catalog

    func testPlansMapToTheirProductIDs() {
        XCTAssertEqual(PushSubscriptionPlan.monthly.productID, "zeroSixteen.stackconnect.push.monthly")
        XCTAssertEqual(PushSubscriptionPlan.yearly.productID, "zeroSixteen.stackconnect.push.yearly")
        for plan in PushSubscriptionPlan.allCases {
            XCTAssertEqual(PushSubscriptionPlan(productID: plan.productID), plan)
        }
        XCTAssertNil(PushSubscriptionPlan(productID: "zeroSixteen.stackconnect.tip.coffee"))
    }

    func testTheFallbackPricesAreTheCatalogs() {
        let yearly = PushSubscriptionCatalog.fallback(.yearly)
        XCTAssertEqual(yearly.displayPrice, "US$ 9.99")
        XCTAssertEqual(yearly.monthlyEquivalent, "US$ 0.83")
        XCTAssertEqual(yearly.trialDays, 14)
        XCTAssertTrue(yearly.hasFreeTrial)
        let monthly = PushSubscriptionCatalog.fallback(.monthly)
        XCTAssertEqual(monthly.displayPrice, "US$ 0.99")
        XCTAssertNil(monthly.monthlyEquivalent)
        XCTAssertEqual(PushSubscriptionCatalog.fallbackProducts.map(\.plan), [.monthly, .yearly])
    }

    func testTheStoreKitConfigurationListsTheSubscriptionGroup() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Configs/TipJar.storekit")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let groups = try XCTUnwrap(json["subscriptionGroups"] as? [[String: Any]])
        let group = try XCTUnwrap(groups.first { $0["name"] as? String == "StackConnect Push" })
        let subscriptions = try XCTUnwrap(group["subscriptions"] as? [[String: Any]])
        XCTAssertEqual(Set(subscriptions.compactMap { $0["productID"] as? String }), Set(PushSubscriptionCatalog.productIDs))
        for subscription in subscriptions {
            let intro = try XCTUnwrap(subscription["introductoryOffer"] as? [String: Any])
            XCTAssertEqual(intro["paymentMode"] as? String, "free")
            XCTAssertEqual(intro["subscriptionPeriod"] as? String, "P2W", "14-day trial")
            XCTAssertFalse((subscription["codeOffers"] as? [Any] ?? []).isEmpty, "An offer code")
        }
    }

    // MARK: Entitlement

    func testAnOfferCodesFreeMonthsRoundToTheNearestMonth() {
        let calendar = Calendar(identifier: .gregorian)
        let start = Date(timeIntervalSince1970: 1_765_756_800)
        let threeMonths = calendar.date(byAdding: .month, value: 3, to: start)!
        XCTAssertEqual(PushEntitlement.months(from: start, to: threeMonths, calendar: calendar), 3)
        XCTAssertEqual(PushEntitlement.months(from: start, to: calendar.date(byAdding: .day, value: 20, to: threeMonths)!, calendar: calendar), 4)
        XCTAssertNil(PushEntitlement.months(from: start, to: calendar.date(byAdding: .day, value: 5, to: start)!, calendar: calendar))
        XCTAssertNil(PushEntitlement.months(from: threeMonths, to: start, calendar: calendar))
    }

    // MARK: StoreKit errors

    func testStoreKitErrorsMapToOutcomes() {
        XCTAssertEqual(StoreKitPushSubscriptionPurchasing.failure(for: StoreKitError.userCancelled), .cancelled)
        XCTAssertEqual(reason(StoreKitError.notAvailableInStorefront), .productUnavailable)
        XCTAssertEqual(reason(StoreKitError.notEntitled), .notAllowed)
        XCTAssertEqual(reason(Product.PurchaseError.purchaseNotAllowed), .notAllowed)
        XCTAssertEqual(reason(Product.PurchaseError.productUnavailable), .productUnavailable)
        XCTAssertEqual(reason(URLError(.timedOut)), .network)
        XCTAssertEqual(reason(NSError(domain: "x", code: 1)), .unknown)
    }

    /// The store's error code travels with the failure, as a safe descriptor
    /// (type and case or code, never the message).
    func testStoreKitFailuresCarryASafeErrorCode() {
        XCTAssertEqual(StoreKitPushSubscriptionPurchasing.failure(for: URLError(.timedOut)),
                       .failed(PushStoreFailure(.network, code: "URLError.-1001")))
        XCTAssertEqual(StoreKitPushSubscriptionPurchasing.failure(for: NSError(domain: "SKErrorDomain", code: 2)),
                       .failed(PushStoreFailure(.unknown, code: "NSError.SKErrorDomain.2")))
        let storeKit = StoreKitPushSubscriptionPurchasing.storeFailure(for: StoreKitError.notEntitled)
        XCTAssertEqual(storeKit.reason, .notAllowed)
        XCTAssertTrue(storeKit.code?.hasPrefix("StoreKitError") == true, storeKit.code ?? "nil")
        XCTAssertNotNil(AnalyticsServerError.safeCode(storeKit.code), "Sendable as error_code")
    }

    func testStoreFailureAnalyticsParameters() {
        XCTAssertEqual(PushStoreFailure(.notAllowed, code: "StoreKitError.notEntitled").analyticsParameters, [
            AnalyticsParameterKey.errorCategory: .string("forbidden"),
            AnalyticsParameterKey.errorCode: .string("StoreKitError.notEntitled")
        ])
        XCTAssertEqual(PushStoreFailure.network.analyticsParameters, [AnalyticsParameterKey.errorCategory: .string("network")])
        XCTAssertEqual(PushStoreFailure.verificationFailed.category, .server)
        XCTAssertEqual(PushStoreFailure.productUnavailable.category, .unknown)
        XCTAssertNil(PushStoreFailure(.unknown, code: "free text with spaces").analyticsParameters[AnalyticsParameterKey.errorCode],
                     "Only a machine code is sent")
    }

    private func reason(_ error: Error) -> PushPurchaseFailure? {
        guard case .failed(let failure) = StoreKitPushSubscriptionPurchasing.failure(for: error) else { return nil }
        return failure.reason
    }

    // MARK: Fake

    func testTheFakeSellsWithTheTrialWhenEligible() async throws {
        let fake = FakePushSubscriptionPurchasing()
        let products = try await fake.products()
        XCTAssertTrue(products.allSatisfy(\.hasFreeTrial))
        let value1 = await fake.currentEntitlement()
        XCTAssertNil(value1)

        let outcome = await fake.purchase(.monthly)

        guard case .purchased(let entitlement) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(entitlement.plan, .monthly)
        XCTAssertEqual(entitlement.source, .freeTrial)
        XCTAssertNotNil(entitlement.freeUntil)
        let value2 = await fake.currentEntitlement()
        XCTAssertEqual(value2, entitlement, "Kept, as StoreKit would")
        XCTAssertEqual(fake.purchasedPlans, [.monthly])
    }

    func testTheFakeWithoutTrialSellsAPaidPlan() async throws {
        let fake = FakePushSubscriptionPurchasing(isTrialEligible: false)
        let value3 = try await fake.products().contains(where: \.hasFreeTrial)
        XCTAssertFalse(value3)
        guard case .purchased(let entitlement) = await fake.purchase(.yearly) else { return XCTFail() }
        XCTAssertEqual(entitlement.source, .purchase)
        XCTAssertNil(entitlement.freeUntil)
    }

    func testTheFakesScriptedOutcomes() async {
        let cancelled = FakePushSubscriptionPurchasing(purchaseResult: .cancelled, redeemResult: .cancelled)
        let value4 = await cancelled.purchase(.yearly)
        XCTAssertEqual(value4, .cancelled)
        let value5 = await cancelled.redeemOfferCode()
        XCTAssertEqual(value5, .cancelled)
        let value6 = await cancelled.currentEntitlement()
        XCTAssertNil(value6)

        let pending = FakePushSubscriptionPurchasing(purchaseResult: .pending)
        let value7 = await pending.purchase(.yearly)
        XCTAssertEqual(value7, .pending)

        let failing = FakePushSubscriptionPurchasing(productsFail: true, purchaseResult: .failed, redeemResult: .failed, restoreResult: .failed)
        do {
            _ = try await failing.products()
            XCTFail("Products should throw")
        } catch {}
        let value8 = await failing.purchase(.monthly)
        XCTAssertEqual(value8, .failed(.network))
        let value9 = await failing.redeemOfferCode()
        XCTAssertEqual(value9, .failed(.unknown))
        let value10 = await failing.restore()
        XCTAssertEqual(value10, .failed(.unknown))
    }

    func testTheFakeRedeemsThreeFreeMonths() async {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let fake = FakePushSubscriptionPurchasing(now: { now })
        let outcome = await fake.redeemOfferCode()
        XCTAssertEqual(outcome, .redeemed(FakePushSubscriptionPurchasing.redeemedCodeEntitlement(now: now)))
        XCTAssertEqual(FakePushSubscriptionPurchasing.redeemedCodeEntitlement(now: now).freeMonths, 3)
        XCTAssertEqual(FakePushSubscriptionPurchasing.redeemedCodeEntitlement(now: now).plan, .yearly)
        XCTAssertEqual(fake.redeemCount, 1)
        let value11 = await fake.currentEntitlement()
        XCTAssertNotNil(value11)
    }

    func testTheFakeRestores() async {
        let value12 = await FakePushSubscriptionPurchasing().restore()
        XCTAssertEqual(value12, .nothingToRestore)
        let existing = FakePushSubscriptionPurchasing.redeemedCodeEntitlement()
        let fake = FakePushSubscriptionPurchasing(entitlement: existing, restoreResult: .restored)
        let value13 = await fake.restore()
        XCTAssertEqual(value13, .restored(existing))
        XCTAssertEqual(fake.restoreCount, 1)
    }

    func testTheEntitlementStubSendsNothing() async {
        // Billing comes last: the seam exists, the stub only logs.
        await PushEntitlementReportingStub().report(FakePushSubscriptionPurchasing.redeemedCodeEntitlement())
        let recorder = RecordingPushEntitlementReporter()
        await recorder.report(FakePushSubscriptionPurchasing.redeemedCodeEntitlement())
        XCTAssertEqual(recorder.reported.count, 1)
    }
}

// MARK: - Fake dates follow today

/// Regression: the fake's dates were fixed in Dec 2025, so "Free until"
/// showed a past date once that day was behind.
final class FakePushSubscriptionDatesTests: XCTestCase {

    private let calendar = Calendar.current
    private let now = Date(timeIntervalSince1970: 1_800_000_000) // Jan 15, 2027

    private func startOfToday() -> Date { calendar.startOfDay(for: now) }

    func testTheCodeIsFreeForThreeMonthsFromToday() async throws {
        let fake = FakePushSubscriptionPurchasing(now: { [now] in now })

        guard case .redeemed(let entitlement) = await fake.redeemOfferCode() else { return XCTFail("Redeemed") }

        let freeUntil = try XCTUnwrap(entitlement.freeUntil)
        XCTAssertGreaterThan(freeUntil, now)
        XCTAssertEqual(freeUntil, calendar.date(byAdding: .month, value: 3, to: startOfToday()))
        XCTAssertEqual(entitlement.renewsAt, freeUntil)
        XCTAssertEqual(entitlement.freeMonths, 3)
    }

    func testAlreadySubscribedIsStillFreeToday() throws {
        let entitlement = FakePushSubscriptionPurchasing.redeemedCodeEntitlement()
        let freeUntil = try XCTUnwrap(entitlement.freeUntil)
        XCTAssertGreaterThan(freeUntil, Date(), "Never a date in the past, whatever today is")
    }

    func testTheTrialEndsFourteenDaysFromToday() async throws {
        let fake = FakePushSubscriptionPurchasing(now: { [now] in now })

        guard case .purchased(let entitlement) = await fake.purchase(.yearly) else { return XCTFail("Purchased") }

        let freeUntil = try XCTUnwrap(entitlement.freeUntil)
        XCTAssertGreaterThan(freeUntil, now)
        XCTAssertEqual(freeUntil, calendar.date(byAdding: .day, value: PushSubscriptionCatalog.trialDays, to: startOfToday()))
    }

    func testAPurchaseWithoutTrialRenewsOnePeriodFromToday() async {
        let yearly = FakePushSubscriptionPurchasing(isTrialEligible: false, now: { [now] in now })
        let monthly = FakePushSubscriptionPurchasing(isTrialEligible: false, now: { [now] in now })

        guard case .purchased(let year) = await yearly.purchase(.yearly),
              case .purchased(let month) = await monthly.purchase(.monthly) else { return XCTFail("Purchased") }

        XCTAssertEqual(year.renewsAt, calendar.date(byAdding: .year, value: 1, to: startOfToday()))
        XCTAssertEqual(month.renewsAt, calendar.date(byAdding: .month, value: 1, to: startOfToday()))
        XCTAssertGreaterThan(month.renewsAt ?? .distantPast, now)
    }

    func testARestoredSubscriptionRenewsInTheFuture() async {
        let fake = FakePushSubscriptionPurchasing(restoreResult: .restored, now: { [now] in now })
        guard case .restored(let entitlement) = await fake.restore() else { return XCTFail("Restored") }
        XCTAssertGreaterThan(entitlement.renewsAt ?? .distantPast, now)
    }
}
