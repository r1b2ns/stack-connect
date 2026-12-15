import XCTest
@testable import StackConnect

/// `RevenueEventRecorder` (shared with the Notification Service Extension):
/// a resolved revenue alert of either store becomes the event the Revenue
/// screen lists.
final class RevenueEventRecorderTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private let appStoreEntry = AppStoreRevenueHookEntry(hookId: "rev-1", accountId: "acc-1", appId: "6761390987",
                                                         appName: "Trailhead", url: "https://relay.test/revenue/rev-1",
                                                         enabledAt: Date(timeIntervalSince1970: 1_700_000_000))

    private let playEntry = GooglePlayRevenueHookEntry(hookId: "play-1", accountId: "play-acc", projectId: "proj",
                                                       subscriptionId: "sub", apps: [GooglePlayRevenueHookApp(packageName: "com.acme.trail", name: "Trail")],
                                                       categories: [:], enabledAt: Date(timeIntervalSince1970: 1_700_000_000),
                                                       testReceived: false, lastTestAt: nil)

    private func appStoreUserInfo(_ extra: [String: Any] = [:]) -> [AnyHashable: Any] {
        var sc: [String: Any] = ["v": 1, "kind": "revenue", "host": "appStoreConnect", "hookId": "rev-1", "event": "SUBSCRIBED",
                                 "subtype": "INITIAL_BUY", "environment": "Production", "productId": "pro.monthly", "price": 9990,
                                 "currency": "usd", "storefront": "deu"]
        sc.merge(extra) { _, new in new }
        return ["sc": sc]
    }

    private func playUserInfo(_ extra: [String: Any] = [:]) -> [AnyHashable: Any] {
        var sc: [String: Any] = ["v": 1, "kind": "revenue", "host": "googlePlay", "store": "googlePlay", "hookId": "play-1",
                                 "event": "SUBSCRIPTION_PURCHASED", "category": "subscription", "accountId": "play-acc",
                                 "appId": "com.acme.trail", "productId": "pro.yearly"]
        sc.merge(extra) { _, new in new }
        return ["sc": sc]
    }

    private func appStoreEvent(_ extra: [String: Any] = [:]) throws -> RevenueEvent? {
        let payload = try XCTUnwrap(AppStoreRevenueAlertPayload(userInfo: appStoreUserInfo(extra)))
        return RevenueEventRecorder.event(from: payload, entry: appStoreEntry, notificationId: "n-1", now: now)
    }

    private func playEvent(_ extra: [String: Any] = [:]) throws -> RevenueEvent? {
        let payload = try XCTUnwrap(GooglePlayRevenueAlertPayload(userInfo: playUserInfo(extra)))
        return RevenueEventRecorder.event(from: payload, entry: playEntry, notificationId: "n-2", now: now)
    }

    // MARK: - App Store

    func testAnAppStoreAlertBecomesAnEventOfItsHooksApp() throws {
        let event = try XCTUnwrap(try appStoreEvent())

        XCTAssertEqual(event, RevenueEvent(id: "appStore:n-1", provider: .appStore, accountId: "acc-1", appId: "6761390987",
                                           kind: .newSubscription, productId: "pro.monthly", price: 9990, currency: "USD",
                                           storefront: "DEU", transactionId: nil, orderId: nil, isSandbox: false, date: now))
    }

    func testEveryAppStoreKindIsMapped() throws {
        let cases: [(String, String?, RevenueEventKind)] = [
            ("SUBSCRIBED", "INITIAL_BUY", .newSubscription),
            ("DID_RENEW", nil, .renewal),
            ("ONE_TIME_CHARGE", nil, .purchase),
            ("REFUND", nil, .refund),
            ("DID_CHANGE_RENEWAL_STATUS", "AUTO_RENEW_DISABLED", .cancellation),
            ("DID_FAIL_TO_RENEW", nil, .billingProblem)
        ]
        for (event, subtype, kind) in cases {
            var extra: [String: Any] = ["event": event]
            extra["subtype"] = subtype ?? ""
            XCTAssertEqual(try appStoreEvent(extra)?.kind, kind, event)
        }
    }

    func testTestAndUnknownAppStoreAlertsAreNotRecorded() throws {
        XCTAssertNil(try appStoreEvent(["event": "TEST"]))
        XCTAssertNil(try appStoreEvent(["event": "PRICE_INCREASE"]))
        XCTAssertNil(try appStoreEvent(["event": "DID_CHANGE_RENEWAL_STATUS", "subtype": "AUTO_RENEW_ENABLED"]))
    }

    func testASandboxAlertIsMarked() throws {
        XCTAssertEqual(try appStoreEvent(["environment": "Sandbox"])?.isSandbox, true)
    }

    func testTheTransactionIdNamesTheEventWhenSent() throws {
        let event = try XCTUnwrap(try appStoreEvent(["event": "REFUND", "transactionId": 2_000_000_123_456_789, "originalTransactionId": "1"]))

        XCTAssertEqual(event.transactionId, "2000000123456789")
        XCTAssertEqual(event.id, "appStore:refund:2000000123456789")
    }

    func testTheOriginalTransactionIdStandsInForAMissingTransactionId() throws {
        XCTAssertEqual(try appStoreEvent(["originalTransactionId": "2000000000000001"])?.transactionId, "2000000000000001")
    }

    func testMissingAppStoreFieldsStayEmpty() throws {
        let payload = AppStoreRevenueAlertPayload(hookId: "rev-1", event: "DID_RENEW")
        let event = try XCTUnwrap(RevenueEventRecorder.event(from: payload, entry: appStoreEntry, notificationId: "n", now: now))

        XCTAssertNil(event.productId)
        XCTAssertNil(event.price)
        XCTAssertNil(event.currency)
        XCTAssertNil(event.storefront)
        XCTAssertNil(event.transactionId)
        XCTAssertFalse(event.isSandbox)
    }

    // MARK: - Google Play

    func testAGooglePlayAlertBecomesAnEventOfItsPackage() throws {
        let event = try XCTUnwrap(try playEvent())

        XCTAssertEqual(event, RevenueEvent(id: "googlePlay:n-2", provider: .googlePlay, accountId: "play-acc", appId: "com.acme.trail",
                                           kind: .newSubscription, productId: "pro.yearly", isSandbox: false, date: now))
        XCTAssertNil(event.price, "Google Play's alerts carry no price")
    }

    func testEveryGooglePlayKindIsMapped() throws {
        let cases: [(String, RevenueEventKind)] = [
            ("SUBSCRIPTION_PURCHASED", .newSubscription),
            ("SUBSCRIPTION_RENEWED", .renewal),
            ("ONE_TIME_PRODUCT_PURCHASED", .purchase),
            ("VOIDED_PURCHASE", .refund),
            ("SUBSCRIPTION_CANCELED", .cancellation),
            ("SUBSCRIPTION_ON_HOLD", .billingProblem)
        ]
        for (event, kind) in cases {
            XCTAssertEqual(try playEvent(["event": event, "category": ""])?.kind, kind, event)
        }
    }

    func testAnUnknownGooglePlayEventIsNotRecorded() throws {
        XCTAssertNil(try playEvent(["event": "SOMETHING_NEW", "category": ""]))
    }

    func testAGooglePlayAlertWithoutItsPackageIsNotRecorded() throws {
        XCTAssertNil(try playEvent(["appId": ""]))
    }

    func testTheOrderIdAndTheEventTimeAreReadWhenSent() throws {
        let event = try XCTUnwrap(try playEvent(["orderId": "GPA.3389-1234-5678-90123", "eventTimeMillis": "1799999940000"]))

        XCTAssertEqual(event.orderId, "GPA.3389-1234-5678-90123")
        XCTAssertEqual(event.id, "googlePlay:newSubscription:GPA.3389-1234-5678-90123")
        XCTAssertEqual(event.date, Date(timeIntervalSince1970: 1_799_999_940))
    }

    func testTheEventTimeMayBeANumber() throws {
        XCTAssertEqual(try playEvent(["eventTimeMillis": 1_799_999_940_000])?.date, Date(timeIntervalSince1970: 1_799_999_940))
    }

    // MARK: - Record

    func testRecordingTwiceTheSameAlertKeepsOneEvent() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("RevenueEventRecorderTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = RevenueEventStore(fileURL: folder.appendingPathComponent(RevenueEventStore.fileName))
        let event = try appStoreEvent()

        RevenueEventRecorder.record(event, in: store, now: now)
        RevenueEventRecorder.record(event, in: store, now: now)
        RevenueEventRecorder.record(nil, in: store, now: now)

        XCTAssertEqual(store.allEvents().map(\.id), ["appStore:n-1"])
    }
}
