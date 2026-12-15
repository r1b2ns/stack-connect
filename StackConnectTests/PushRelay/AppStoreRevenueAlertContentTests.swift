import XCTest
import UserNotifications
@testable import StackConnect

/// `AppStoreRevenueAlertPayload` / `AppStoreRevenueAlertContent` (shared with
/// the Notification Service Extension): a relay revenue push read, worded
/// per event with the product and the price in the person's locale, the
/// sandbox mark, and the app's detail as the tap.
final class AppStoreRevenueAlertContentTests: XCTestCase {

    private let enUS = Locale(identifier: "en_US")

    private let entry = AppStoreRevenueHookEntry(hookId: "rev-1", accountId: "acc-1", appId: "6761390987", appName: "Trailhead",
                                                 url: "https://relay.test/revenue/rev-1",
                                                 enabledAt: Date(timeIntervalSince1970: 1_800_000_000))

    private func userInfo(kind: String = "revenue", host: String = "appStoreConnect", hookId: String? = "rev-1",
                          extra: [String: Any] = [:]) -> [AnyHashable: Any] {
        var sc: [String: Any] = ["v": 1, "kind": kind, "host": host, "event": "SUBSCRIBED", "subtype": "INITIAL_BUY",
                                 "environment": "Production", "productId": "pro.monthly", "price": 9990, "currency": "USD",
                                 "storefront": "USA"]
        if let hookId { sc["hookId"] = hookId }
        sc.merge(extra) { _, new in new }
        return ["aps": ["alert": ["title-loc-key": "App Store Connect", "loc-key": "New subscription: %1$@"], "category": "ASC_REVENUE"],
                "sc": sc]
    }

    private func payload(event: String, subtype: String? = nil, environment: String? = "Production", productId: String? = "pro.monthly",
                         price: Int64? = 9990, currency: String? = "USD") -> AppStoreRevenueAlertPayload {
        AppStoreRevenueAlertPayload(hookId: "rev-1", event: event, subtype: subtype, environment: environment, productId: productId,
                                    price: price, currency: currency)
    }

    // MARK: - Payload

    func testParsesARevenuePush() throws {
        let parsed = try XCTUnwrap(AppStoreRevenueAlertPayload(userInfo: userInfo()))

        XCTAssertEqual(parsed, AppStoreRevenueAlertPayload(kind: "revenue", hookId: "rev-1", event: "SUBSCRIBED", subtype: "INITIAL_BUY",
                                                           environment: "Production", productId: "pro.monthly", price: 9990,
                                                           currency: "USD", storefront: "USA"))
        XCTAssertFalse(parsed.isSandbox)
    }

    func testParsesARenewalsPushAndAPriceSentAsAString() throws {
        let parsed = try XCTUnwrap(AppStoreRevenueAlertPayload(userInfo: userInfo(kind: "revenue_renewals",
                                                                                  extra: ["event": "DID_RENEW", "price": "4990"])))

        XCTAssertEqual(parsed.kind, "revenue_renewals")
        XCTAssertEqual(parsed.price, 4990)
        XCTAssertEqual(parsed.eventKind, .renewal)
    }

    func testOtherPushesAreNotRevenuePushes() {
        XCTAssertNil(AppStoreRevenueAlertPayload(userInfo: userInfo(kind: "app_version_status")))
        XCTAssertNil(AppStoreRevenueAlertPayload(userInfo: userInfo(host: "github")))
        XCTAssertNil(AppStoreRevenueAlertPayload(userInfo: userInfo(hookId: nil)))
        XCTAssertNil(AppStoreRevenueAlertPayload(userInfo: userInfo(hookId: "")))
        XCTAssertNil(AppStoreRevenueAlertPayload(userInfo: ["aps": [:]]))
    }

    func testBlankOptionalFieldsAreNil() throws {
        let parsed = try XCTUnwrap(AppStoreRevenueAlertPayload(userInfo: userInfo(extra: ["productId": " ", "currency": ""])))

        XCTAssertNil(parsed.productId)
        XCTAssertNil(parsed.currency)
    }

    // MARK: - Events

    func testEveryEventIsWorded() {
        XCTAssertEqual(AppStoreRevenueAlertContent.body(for: payload(event: "SUBSCRIBED", subtype: "INITIAL_BUY"), locale: enUS),
                       "New subscription: pro.monthly · $9.99")
        XCTAssertEqual(AppStoreRevenueAlertContent.body(for: payload(event: "SUBSCRIBED", subtype: "RESUBSCRIBE"), locale: enUS),
                       "New subscription: pro.monthly · $9.99")
        XCTAssertEqual(AppStoreRevenueAlertContent.body(for: payload(event: "ONE_TIME_CHARGE", productId: "coins.100", price: 990), locale: enUS),
                       "New purchase: coins.100 · $0.99")
        XCTAssertEqual(AppStoreRevenueAlertContent.body(for: payload(event: "DID_RENEW"), locale: enUS),
                       "Subscription renewed: pro.monthly · $9.99")
        XCTAssertEqual(AppStoreRevenueAlertContent.body(for: payload(event: "REFUND"), locale: enUS),
                       "Refund: pro.monthly · $9.99")
        XCTAssertEqual(AppStoreRevenueAlertContent.body(for: payload(event: "DID_CHANGE_RENEWAL_STATUS", subtype: "AUTO_RENEW_DISABLED"), locale: enUS),
                       "Subscription canceled: pro.monthly · $9.99")
        XCTAssertEqual(AppStoreRevenueAlertContent.body(for: payload(event: "DID_FAIL_TO_RENEW", subtype: "GRACE_PERIOD"), locale: enUS),
                       "Billing problem: pro.monthly · $9.99")
        XCTAssertEqual(AppStoreRevenueAlertContent.body(for: payload(event: "TEST", productId: nil, price: nil), locale: enUS),
                       "Test notification from the App Store")
    }

    func testEventsTheDeviceDoesNotWordKeepTheRelayText() {
        XCTAssertNil(AppStoreRevenueAlertContent.body(for: payload(event: "DID_CHANGE_RENEWAL_STATUS", subtype: "AUTO_RENEW_ENABLED")))
        XCTAssertNil(AppStoreRevenueAlertContent.body(for: payload(event: "PRICE_INCREASE")))

        let text = AppStoreRevenueAlertContent.resolve(payload(event: "CONSUMPTION_REQUEST"), entry: entry,
                                                      fallbackBody: "Relay text", locale: enUS)

        XCTAssertEqual(text?.title, "Trailhead")
        XCTAssertEqual(text?.body, "Relay text")
    }

    // MARK: - Price

    func testMissingPriceShowsTheProductOnly() {
        XCTAssertEqual(AppStoreRevenueAlertContent.body(for: payload(event: "REFUND", price: nil), locale: enUS), "Refund: pro.monthly")
    }

    func testMissingProductShowsThePriceOnly() {
        XCTAssertEqual(AppStoreRevenueAlertContent.body(for: payload(event: "DID_RENEW", productId: nil), locale: enUS),
                       "Subscription renewed: $9.99")
    }

    func testNeitherProductNorPriceShowsTheNotificationType() {
        XCTAssertEqual(AppStoreRevenueAlertContent.body(for: payload(event: "REFUND", productId: nil, price: nil), locale: enUS),
                       "Refund: REFUND")
    }

    func testAPriceWithoutACurrencyIsThePlainAmount() {
        XCTAssertEqual(AppStoreRevenueAlertContent.formattedPrice(payload(event: "DID_RENEW", currency: nil), locale: enUS), "9.99")
    }

    func testThePriceFollowsTheLocaleAndTheCurrency() throws {
        let german = try XCTUnwrap(AppStoreRevenueAlertContent.formattedPrice(payload(event: "DID_RENEW", price: 4990, currency: "EUR"),
                                                                              locale: Locale(identifier: "de_DE")))
        XCTAssertTrue(german.contains("4,99"), german)
        XCTAssertTrue(german.contains("€"), german)
        XCTAssertEqual(AppStoreRevenueAlertContent.formattedPrice(payload(event: "DID_RENEW", price: 1200000, currency: "JPY"), locale: enUS),
                       "¥1,200")
        XCTAssertEqual(AppStoreRevenueAlertContent.formattedPrice(payload(event: "DID_RENEW", price: 9990, currency: "usd"), locale: enUS),
                       "$9.99")
    }

    // MARK: - Resolve

    func testResolveNamesTheAppAndOpensItsDetail() throws {
        let text = try XCTUnwrap(AppStoreRevenueAlertContent.resolve(payload(event: "SUBSCRIBED"), entry: entry,
                                                                    fallbackBody: "Relay text", locale: enUS))

        XCTAssertEqual(text.title, "Trailhead")
        XCTAssertEqual(text.body, "New subscription: pro.monthly · $9.99")
        XCTAssertEqual(text.deepLink, DeepLink.revenue(accountId: "acc-1", appId: "6761390987").url, "Opens the app's Revenue screen")
    }

    func testSandboxIsMarked() throws {
        let text = try XCTUnwrap(AppStoreRevenueAlertContent.resolve(payload(event: "SUBSCRIBED", environment: "Sandbox"), entry: entry,
                                                                    fallbackBody: "Relay text", locale: enUS))

        XCTAssertEqual(text.body, "[Sandbox] New subscription: pro.monthly · $9.99")
        XCTAssertTrue(payload(event: "TEST", environment: "sandbox").isSandbox)
        XCTAssertFalse(payload(event: "TEST", environment: nil).isSandbox)
    }

    func testAnUnknownHookKeepsTheRelayText() {
        XCTAssertNil(AppStoreRevenueAlertContent.resolve(payload(event: "SUBSCRIBED"), entry: nil, fallbackBody: "Relay text"))
    }

    func testAnAppWithoutANameIsAppStoreConnect() throws {
        var unnamed = entry
        unnamed.appName = ""

        let text = try XCTUnwrap(AppStoreRevenueAlertContent.resolve(payload(event: "REFUND"), entry: unnamed, fallbackBody: "", locale: enUS))

        XCTAssertEqual(text.title, "App Store Connect")
    }

    // MARK: - Directory

    func testTheDirectoryRoundTripsAndFindsAHook() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let directory = AppStoreRevenueHookDirectory(fileURL: folder.appendingPathComponent(AppStoreRevenueHookDirectory.fileName))

        try directory.write([entry])

        XCTAssertEqual(directory.allEntries(), [entry])
        XCTAssertEqual(directory.entry(hookId: "rev-1"), entry)
        XCTAssertNil(directory.entry(hookId: "asc-1"))

        try directory.write([])

        XCTAssertTrue(directory.allEntries().isEmpty)
    }

    func testTheDirectoryLivesNextToTheWebhookDirectory() {
        XCTAssertEqual(AppStoreRevenueHookDirectory.defaultFileURL?.deletingLastPathComponent(),
                       AppStoreHookDirectory.defaultFileURL?.deletingLastPathComponent())
    }

    // MARK: - Tap

    func testATapOnARevenuePushTheExtensionDidNotRewriteOpensTheApp() {
        let url = DeepLink.app(accountId: "acc-1", appId: "6761390987").url

        let outcome = NotificationResponseRouter.outcome(userInfo: userInfo(), actionIdentifier: UNNotificationDefaultActionIdentifier,
                                                         appStoreHookLink: { _ in XCTFail("Not a webhook hook"); return nil },
                                                         revenueHookLink: { $0 == "rev-1" ? url : nil })

        XCTAssertEqual(outcome, .open(url))
    }

    func testATapOnAnUnknownRevenueHookDoesNothing() {
        let outcome = NotificationResponseRouter.outcome(userInfo: userInfo(), actionIdentifier: UNNotificationDefaultActionIdentifier,
                                                         appStoreHookLink: { _ in nil },
                                                         revenueHookLink: { _ in nil })

        XCTAssertEqual(outcome, NotificationResponseOutcome.none)
    }

    func testTheRevenueCategoryIsRegistered() {
        XCTAssertEqual(PushNotificationCategory.revenue, "ASC_REVENUE")
        XCTAssertTrue(PushNotificationCategory.all.contains { $0.identifier == "ASC_REVENUE" })
    }
}
