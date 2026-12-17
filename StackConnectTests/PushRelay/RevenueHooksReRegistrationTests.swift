import XCTest
@testable import StackConnect

/// Regression: after the relay forgot the device and the client registered
/// it again, the revenue hooks of the old owner were gone and revenue alerts
/// stopped for good. The rebuild gives every stored entry a new relay hook
/// and points Apple's / Google's side at it through their APIs.
@MainActor
final class AppStoreRevenueReRegistrationTests: XCTestCase {

    private var relay: MockPushRelayClient!
    private var manager: InMemoryAppStoreWebhookManager!
    private var store: InMemoryAppStoreRevenueHookStore!
    private var alerts: MockAlertTokenRefresher!
    private var storage: MockPersistentStorable!
    private let account = AccountModel(name: "Northwind", providerType: .apple)
    private let oldURL = "https://relay.test/revenue/rev-9"
    private let ownServer = "https://payments.example.com/asn"

    override func setUp() async throws {
        try await super.setUp()
        relay = MockPushRelayClient(identity: .fixture)
        manager = InMemoryAppStoreWebhookManager()
        store = InMemoryAppStoreRevenueHookStore([.fixture(hookId: "rev-9", accountId: account.id, url: oldURL)])
        alerts = MockAlertTokenRefresher()
        storage = MockPersistentStorable()
        try await storage.save(account, id: account.id)
    }

    private func makeService() -> AppStoreRevenueAlertService {
        AppStoreRevenueAlertService(relay: relay, managers: StubAppStoreWebhookManagerFactory(manager: manager), store: store,
                                    alerts: alerts, keychain: MockKeyStorable(), relayBaseURL: nil, storage: storage)
    }

    private func setURLs(production: String?, sandbox: String?) {
        manager.serverNotificationURLsByApp["app-1"] = AppStoreServerNotificationURLs(
            productionUrl: production, productionVersion: production == nil ? nil : "V2",
            sandboxUrl: sandbox, sandboxVersion: sandbox == nil ? nil : "V2")
    }

    func testRebuildPointsTheAppAtANewRevenueHook() async throws {
        setURLs(production: oldURL, sandbox: oldURL)

        await makeService().rebuildHooksAfterReRegistration()

        let urls = try XCTUnwrap(manager.serverNotificationURLsByApp["app-1"])
        XCTAssertEqual(urls.productionUrl, "https://relay.test/revenue/rev-1")
        XCTAssertEqual(urls.sandboxUrl, "https://relay.test/revenue/rev-1")
        let entry = try XCTUnwrap(store.items.first)
        XCTAssertEqual(store.items.count, 1)
        XCTAssertEqual(entry.hookId, "rev-1")
        XCTAssertEqual(entry.url, "https://relay.test/revenue/rev-1")
        XCTAssertEqual(entry.enabledAt, Date(timeIntervalSince1970: 1_800_000_000), "The enabled date is kept")
        XCTAssertEqual(alerts.refreshCalls, 1)
    }

    func testRebuildNeverTouchesTheDevelopersOwnURL() async throws {
        setURLs(production: oldURL, sandbox: ownServer)

        await makeService().rebuildHooksAfterReRegistration()

        let urls = try XCTUnwrap(manager.serverNotificationURLsByApp["app-1"])
        XCTAssertEqual(urls.productionUrl, "https://relay.test/revenue/rev-1")
        XCTAssertEqual(urls.sandboxUrl, ownServer)
        XCTAssertEqual(store.items.first?.hookId, "rev-1")
    }

    func testRebuildDropsTheMappingWhenNoURLIsOursAnyMore() async throws {
        setURLs(production: ownServer, sandbox: nil)

        await makeService().rebuildHooksAfterReRegistration()

        XCTAssertTrue(store.items.isEmpty)
        XCTAssertTrue(relay.createdRevenueHookIds.isEmpty, "No hook for an app that isn't ours")
        XCTAssertEqual(manager.serverNotificationURLsByApp["app-1"]?.productionUrl, ownServer)
    }

    func testRebuildKeepsTheRowWhenTheURLsCannotBeChanged() async throws {
        setURLs(production: oldURL, sandbox: oldURL)
        manager.updateServerNotificationURLsError = .forbidden
        let old = store.items

        await makeService().rebuildHooksAfterReRegistration()

        XCTAssertEqual(store.items, old)
        XCTAssertEqual(relay.deletedRevenueHookIds, ["rev-1"], "No orphan relay hook")
    }

    func testReRegistrationNotificationRebuildsTheHooks() async throws {
        setURLs(production: oldURL, sandbox: oldURL)
        let service = makeService()
        let center = NotificationCenter()
        service.startObservingRelayReRegistration(center: center)

        center.post(name: .pushRelayDeviceReRegistered, object: nil)

        for _ in 0..<200 where store.items.first?.hookId != "rev-1" {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertEqual(store.items.first?.hookId, "rev-1")
    }
}

@MainActor
final class GooglePlayRevenueReRegistrationTests: XCTestCase {

    private var relay: MockPushRelayClient!
    private var client: MockPubSubClient!
    private var store: InMemoryGooglePlayRevenueHookStore!
    private var alerts: MockAlertTokenRefresher!
    private var storage: MockPersistentStorable!
    private let account = AccountModel(name: "Acme Play", providerType: .googlePlay)
    private let newURL = "https://relay.test/rtdn/f00dcafe-new?token=s3cr3t"

    override func setUp() async throws {
        try await super.setUp()
        relay = MockPushRelayClient(identity: .fixture)
        relay.playHookToReturn = PushRelayGooglePlayHook(hookId: "f00dcafe-new", url: newURL, categories: ["refund": false], isNew: true)
        client = MockPubSubClient()
        var old = GooglePlayRevenueHookEntry.fixture(hookId: "play-hook-old", accountId: account.id, testReceived: true, lastTestAt: 42)
        old.categories = ["refund": false]
        store = InMemoryGooglePlayRevenueHookStore([old])
        alerts = MockAlertTokenRefresher()
        storage = MockPersistentStorable()
        try await storage.save(account, id: account.id)
    }

    private func makeService() -> GooglePlayRevenueAlertService {
        GooglePlayRevenueAlertService(relay: relay, pubSub: StubPubSubSessionFactory(client: client), store: store, alerts: alerts,
                                      keychain: MockKeyStorable(), storage: storage)
    }

    func testRebuildRegistersTheHookAgainAndMovesTheSubscription() async throws {
        await makeService().rebuildHooksAfterReRegistration()

        let request = try XCTUnwrap(relay.playHookRequests.first)
        XCTAssertEqual(request.accountId, account.id)
        XCTAssertEqual(request.apps.map(\.packageName), ["com.acme.trail"])
        XCTAssertEqual(request.categories, ["refund": false], "The account's categories go with it")
        XCTAssertEqual(client.calls, [.subscription, .deleteSubscription], "New subscription, then the old one goes; the topic stays")
        XCTAssertEqual(client.endpoints, [newURL])
        let entry = try XCTUnwrap(store.items.first)
        XCTAssertEqual(store.items.count, 1)
        XCTAssertEqual(entry.hookId, "f00dcafe-new")
        XCTAssertEqual(entry.subscriptionId, GooglePlayRevenueHookEntry.subscriptionId(hookId: "f00dcafe-new"))
        XCTAssertEqual(entry.enabledAt, Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertTrue(entry.testReceived, "Play Console still publishes to the same topic: setup stays done")
        XCTAssertEqual(entry.lastTestAt, 42)
        XCTAssertEqual(alerts.refreshCalls, 1)
    }

    func testRebuildKeepsTheRowWhenTheSubscriptionFails() async throws {
        client.errors[.subscription] = .permissionDenied(projectId: "acme-play")
        let old = store.items

        await makeService().rebuildHooksAfterReRegistration()

        XCTAssertEqual(store.items, old)
        XCTAssertEqual(relay.deletedRevenueHookIds, ["f00dcafe-new"], "No orphan relay hook")
        XCTAssertFalse(client.calls.contains(.deleteSubscription), "The old subscription stays")
    }

    func testReRegistrationNotificationRebuildsTheHooks() async throws {
        let service = makeService()
        let center = NotificationCenter()
        service.startObservingRelayReRegistration(center: center)

        center.post(name: .pushRelayDeviceReRegistered, object: nil)

        for _ in 0..<200 where store.items.first?.hookId != "f00dcafe-new" {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertEqual(store.items.first?.hookId, "f00dcafe-new")
    }
}
