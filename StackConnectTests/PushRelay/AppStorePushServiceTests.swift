import XCTest
@testable import StackConnect

/// `AppStorePushService`: the App Group directory and token forwarding
/// follow every change; the event types follow the categories; D9 and D12
/// in the sync.
@MainActor
final class AppStorePushServiceTests: XCTestCase {

    private var relay: MockPushRelayClient!
    private var manager: InMemoryAppStoreWebhookManager!
    private var store: InMemoryAppStoreHookStore!
    private var observer: MockTokenObserver!
    private var alerts: MockAlertTokenRefresher!
    private var storage: MockPersistentStorable!
    private var preferences: InMemoryPushAlertPreferencesStore!
    private let account = AccountModel(name: "Team", providerType: .apple)
    private var now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() async throws {
        try await super.setUp()
        relay = MockPushRelayClient(identity: .fixture)
        manager = InMemoryAppStoreWebhookManager(now: { [unowned self] in self.now })
        store = InMemoryAppStoreHookStore()
        observer = MockTokenObserver()
        alerts = MockAlertTokenRefresher()
        storage = MockPersistentStorable()
        preferences = InMemoryPushAlertPreferencesStore()
        try await storage.save(account, id: account.id)
    }

    private func makeService() -> AppStorePushService {
        let registrar = AppStoreWebhookRegistrar(relay: relay, managers: StubAppStoreWebhookManagerFactory(manager: manager),
                                                 keychain: MockKeyStorable(), now: { [unowned self] in self.now })
        return AppStorePushService(registrar: registrar, store: store, observer: observer, alerts: alerts,
                                   storage: storage, preferences: preferences, now: { [unowned self] in self.now })
    }

    private func app(_ id: String = "app-1") -> AppModel {
        AppModel.ascFixture(id: id, accountId: account.id)
    }

    // MARK: - Enable / disable

    func testEnableStoresTheEntryAndStartsTheForwarding() async throws {
        let entry = try await makeService().enable(app: app(), account: account)

        XCTAssertEqual(store.items, [entry])
        XCTAssertEqual(observer.refreshCalls, 1)
        XCTAssertEqual(alerts.refreshCalls, 1)
        XCTAssertEqual(entry.eventTypes, AppStoreWebhookEvents.all, "Nothing stored: every category on")
    }

    func testEnableUsesTheStoredCategories() async throws {
        preferences.stored = .all(false)

        let entry = try await makeService().enable(app: app(), account: account)

        XCTAssertEqual(entry.eventTypes, AppStoreWebhookEvents.base)
    }

    func testAFailedEnableStoresNothing() async {
        manager.createError = .forbidden

        do {
            _ = try await makeService().enable(app: app(), account: account)
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? AppStorePushError, .missingRole)
        }
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertEqual(observer.refreshCalls, 0)
    }

    func testDisableRemovesTheEntry() async throws {
        let service = makeService()
        let entry = try await service.enable(app: app(), account: account)

        try await service.disable(entry, account: account)

        XCTAssertTrue(store.items.isEmpty)
        XCTAssertTrue(manager.webhooksByApp["app-1"]?.isEmpty ?? true)
        XCTAssertEqual(observer.refreshCalls, 2)
    }

    func testRemoveAllOfAnAccountIsBestEffort() async throws {
        let service = makeService()
        _ = try await service.enable(app: app("a"), account: account)
        _ = try await service.enable(app: app("b"), account: account)
        store.items.append(.fixture(hookId: "other", accountId: "other-account", appId: "c"))
        manager.deleteError = .server(statusCode: 500)

        await service.removeAll(of: account)

        XCTAssertEqual(store.items.map(\.hookId), ["other"], "Gone with the account even when App Store Connect failed")
    }

    // MARK: - Event types

    func testApplyingCategoriesPatchesEveryEnabledWebhook() async throws {
        let service = makeService()
        _ = try await service.enable(app: app(), account: account)

        await service.applyAlertPreferences(.all(false, except: [.buildProcessing: true]))

        let expected = ["APP_STORE_VERSION_APP_VERSION_STATE_UPDATED", "BUILD_UPLOAD_STATE_UPDATED"]
        XCTAssertEqual(store.items.first?.eventTypes, expected)
        XCTAssertEqual(manager.webhooksByApp["app-1"]?.first?.eventTypes, expected)
        XCTAssertEqual(preferences.stored, .all(false, except: [.buildProcessing: true]))
    }

    func testDisabledWebhooksAreNotPatched() async throws {
        store.items = [.fixture(accountId: account.id, isEnabled: false, eventTypes: AppStoreWebhookEvents.all)]

        await makeService().applyAlertPreferences(.all(false))

        XCTAssertTrue(manager.calls.isEmpty)
    }

    // MARK: - D9

    func testHookedAppKeysAreTheEnabledApps() async {
        store.items = [.fixture(hookId: "a", accountId: "acc", appId: "1"),
                       .fixture(hookId: "b", accountId: "acc", appId: "2", isEnabled: false)]

        let keys = await makeService().hookedAppKeys()

        XCTAssertEqual(keys, ["acc|1"])
    }

    func testStatusChangesOfHookedAppsAreNotNotified() {
        let changes = [
            SyncChange.StatusChange(accountId: "acc", appId: "1", appName: "Hooked", status: SyncChange.StatusLabel(appStore: .inReview)),
            SyncChange.StatusChange(accountId: "acc", appId: "2", appName: "Polled", status: SyncChange.StatusLabel(appStore: .inReview))
        ]

        let kept = AppStorePushSyncRules.statusChangesToNotify(changes, hookedAppKeys: ["acc|1"])

        XCTAssertEqual(kept.map(\.appId), ["2"])
        XCTAssertEqual(AppStorePushSyncRules.statusChangesToNotify(changes, hookedAppKeys: []).count, 2)
    }

    // MARK: - D12

    func testFailedDeliveriesAreResentOnce() async throws {
        let service = makeService()
        let entry = try await service.enable(app: app(), account: account)
        manager.deliveriesByWebhook[entry.webhookId] = [
            AppStoreWebhookDelivery(id: "ok", state: .succeeded, createdDate: now.addingTimeInterval(-3600)),
            AppStoreWebhookDelivery(id: "lost", state: .failed, createdDate: now.addingTimeInterval(-1800)),
            AppStoreWebhookDelivery(id: "resent-failed", state: .failed, createdDate: now.addingTimeInterval(-600), isRedelivery: true),
            AppStoreWebhookDelivery(id: "pending", state: .pending, createdDate: now.addingTimeInterval(-60))
        ]

        await service.resendFailedDeliveries()
        now.addTimeInterval(3600)
        await service.resendFailedDeliveries()

        let resends = manager.calls.filter { if case .resend = $0 { return true } else { return false } }
        XCTAssertEqual(resends, [.resend(id: "lost")], "Only the original failure, and only once")
        let record = try await storage.fetch(AppStoreDeliveryRecoveryRecord.self, id: AppStorePushService.recoveryStorageId)
        XCTAssertEqual(record?.resent[entry.hookId], ["lost"])
    }

    func testDeliveriesAreReadWithADayOfMarginAndAtMostAWeek() async throws {
        let service = makeService()
        let entry = try await service.enable(app: app(), account: account)
        manager.deliveriesByWebhook[entry.webhookId] = [
            AppStoreWebhookDelivery(id: "too-old", state: .failed, createdDate: now.addingTimeInterval(-8 * 24 * 3600)),
            AppStoreWebhookDelivery(id: "recent", state: .failed, createdDate: now.addingTimeInterval(-6 * 24 * 3600))
        ]

        await service.resendFailedDeliveries()

        let resends = manager.calls.filter { if case .resend = $0 { return true } else { return false } }
        XCTAssertEqual(resends, [.resend(id: "recent")])
    }

    func testDisabledHooksAreNotChecked() async {
        store.items = [.fixture(accountId: account.id, isEnabled: false)]

        await makeService().resendFailedDeliveries()

        XCTAssertTrue(manager.calls.isEmpty)
    }

    // MARK: - Directory refresh

    func testSyncRefreshesNamesAndVersionsFromTheStoredApps() async throws {
        store.items = [.fixture(accountId: account.id, appId: "app-1", appName: "Old name", versions: [:])]
        var renamed = AppModel.ascFixture(id: "app-1", name: "New name", accountId: account.id)
        renamed.awaitingVersions = [AppPlatformVersion(platform: "MAC_OS", versionString: "3.0", id: "ver-2")]
        try await storage.save(renamed, id: "\(account.id).app-1")

        await makeService().syncDidFinish()

        XCTAssertEqual(store.items.first?.appName, "New name")
        XCTAssertEqual(store.items.first?.versions, ["ver-1": "2.4.0", "ver-2": "3.0"])
    }

    // MARK: - Last delivery

    func testLastDeliveryIsTheMostRecent() async throws {
        let service = makeService()
        let entry = try await service.enable(app: app(), account: account)
        manager.deliveriesByWebhook[entry.webhookId] = [
            AppStoreWebhookDelivery(id: "older", state: .failed, createdDate: now.addingTimeInterval(-7200)),
            AppStoreWebhookDelivery(id: "newer", state: .succeeded, createdDate: now.addingTimeInterval(-60))
        ]

        let last = try await service.lastDelivery(of: entry, account: account)

        XCTAssertEqual(last?.id, "newer")
    }
}
