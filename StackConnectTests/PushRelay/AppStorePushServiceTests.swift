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

    private func makeService(registrar: AppStoreWebhookRegistering) -> AppStorePushService {
        AppStorePushService(registrar: registrar, store: store, observer: observer, alerts: alerts,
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

    // MARK: - Recreate (webhook deleted in App Store Connect)

    func testRecreateReplacesAWebhookDeletedInAppStoreConnect() async throws {
        let service = makeService()
        let old = try await service.enable(app: app(), account: account)
        manager.webhooksByApp["app-1"] = []

        let renewed = try await service.recreate(old, app: app(), account: account)

        XCTAssertEqual(store.items, [renewed], "The new entry replaces the old one")
        XCTAssertNotEqual(renewed.hookId, old.hookId)
        XCTAssertEqual(manager.webhooksByApp["app-1"]?.map(\.id), [renewed.webhookId])
        XCTAssertEqual(relay.deletedAppStoreHookIds, [old.hookId], "The old relay hook goes")
        let deliveries = try await service.lastDelivery(of: renewed, account: account)
        XCTAssertNil(deliveries, "The new webhook answers again")
    }

    func testAFailedRecreateKeepsTheOldEntryForARetry() async throws {
        let service = makeService()
        let old = try await service.enable(app: app(), account: account)
        manager.webhooksByApp["app-1"] = []
        manager.createError = .forbidden

        do {
            _ = try await service.recreate(old, app: app(), account: account)
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? AppStorePushError, .missingRole)
        }
        XCTAssertEqual(store.items, [old])

        let renewed = try await service.recreate(old, app: app(), account: account)

        XCTAssertEqual(store.items, [renewed])
    }

    func testLastDeliveryOfAWebhookDeletedInAppStoreConnectIsWebhookRemoved() async throws {
        let service = makeService()
        let entry = try await service.enable(app: app(), account: account)
        manager.webhooksByApp["app-1"] = []

        do {
            _ = try await service.lastDelivery(of: entry, account: account)
            XCTFail("Expected webhookRemoved")
        } catch {
            XCTAssertEqual(error as? AppStorePushError, .webhookRemoved)
        }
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

    // MARK: - D12: cancellation (a background run's deadline)

    /// Regression (device log): a silent push run's deadline cancelled the
    /// App Store push post-step. The pass stops reading further hooks, and
    /// only the hooks fully read get a new `lastCheckedAt`: the others keep
    /// theirs, so their missed deliveries are still resent next time.
    func testCancellationStopsBeforeTheNextHookAndKeepsOnlyTheReadHooksChecked() async throws {
        let earlier = now.addingTimeInterval(-2 * 24 * 3600)
        try await storage.save(AppStoreDeliveryRecoveryRecord(lastCheckedAt: ["h-a": earlier, "h-b": earlier]),
                               id: AppStorePushService.recoveryStorageId)
        store.items = [
            .fixture(hookId: "h-a", accountId: account.id, appId: "app-a", webhookId: "wh-a"),
            .fixture(hookId: "h-b", accountId: account.id, appId: "app-b", webhookId: "wh-b"),
            .fixture(hookId: "h-c", accountId: account.id, appId: "app-c", webhookId: "wh-c")
        ]
        let registrar = ScriptedWebhookRegistrar()
        registrar.deliveries = ["h-a": [AppStoreWebhookDelivery(id: "lost-a", state: .failed, createdDate: now)],
                                "h-b": [AppStoreWebhookDelivery(id: "lost-b", state: .failed, createdDate: now)],
                                "h-c": [AppStoreWebhookDelivery(id: "lost-c", state: .failed, createdDate: now)]]
        // The deadline hits once the first hook is done.
        registrar.cancelAfterResend = "lost-c"
        let service = makeService(registrar: registrar)

        await Task { await service.resendFailedDeliveries() }.value

        XCTAssertEqual(registrar.readHookIds, ["h-c"], "Never checked first; nothing read after the cancellation")
        XCTAssertEqual(registrar.resentIds, ["lost-c"])
        let record = try await storage.fetch(AppStoreDeliveryRecoveryRecord.self, id: AppStorePushService.recoveryStorageId)
        XCTAssertEqual(record?.lastCheckedAt["h-c"], now, "The hook read is checked")
        XCTAssertEqual(record?.lastCheckedAt["h-a"], earlier, "Unread hooks keep their last check")
        XCTAssertEqual(record?.lastCheckedAt["h-b"], earlier)
        XCTAssertEqual(record?.resent["h-c"], ["lost-c"])

        // The next pass reads the hooks it missed, and resends their deliveries.
        registrar.cancelAfterResend = nil
        now.addTimeInterval(1800)
        await service.resendFailedDeliveries()

        XCTAssertEqual(registrar.readHookIds, ["h-c", "h-a", "h-b", "h-c"], "Checked longest ago first")
        XCTAssertEqual(registrar.resentIds, ["lost-c", "lost-a", "lost-b"], "Nothing resent twice")
    }

    /// A hook whose resends were cut short keeps its last check: the
    /// delivery not resent yet is read again next time.
    func testAHookCancelledMidResendKeepsItsLastCheck() async throws {
        store.items = [.fixture(hookId: "h-a", accountId: account.id, appId: "app-a", webhookId: "wh-a")]
        let registrar = ScriptedWebhookRegistrar()
        registrar.deliveries = ["h-a": [AppStoreWebhookDelivery(id: "first", state: .failed, createdDate: now),
                                        AppStoreWebhookDelivery(id: "second", state: .failed, createdDate: now)]]
        registrar.cancelAfterResend = "first"
        let service = makeService(registrar: registrar)

        await Task { await service.resendFailedDeliveries() }.value

        XCTAssertEqual(registrar.resentIds, ["first"])
        let record = try await storage.fetch(AppStoreDeliveryRecoveryRecord.self, id: AppStorePushService.recoveryStorageId)
        XCTAssertNil(record?.lastCheckedAt["h-a"], "Not fully read: no new check")
        XCTAssertEqual(record?.resent["h-a"], ["first"], "What was resent is remembered")

        registrar.cancelAfterResend = nil
        await service.resendFailedDeliveries()

        XCTAssertEqual(registrar.resentIds, ["first", "second"])
    }

    func testSyncDidFinishStopsAtCancellation() async throws {
        store.items = [.fixture(hookId: "h-a", accountId: account.id, appId: "app-a", webhookId: "wh-a")]
        let registrar = ScriptedWebhookRegistrar()
        let service = makeService(registrar: registrar)

        await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            await service.syncDidFinish()
        }.value

        XCTAssertTrue(registrar.readHookIds.isEmpty, "A cancelled run reads no deliveries")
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

/// Deliveries per hook id, recorded reads and resends; cancels the calling
/// task right after resending `cancelAfterResend` (a deadline hitting then).
@MainActor
private final class ScriptedWebhookRegistrar: AppStoreWebhookRegistering {
    private struct Unsupported: Error {}

    var deliveries: [String: [AppStoreWebhookDelivery]] = [:]
    var cancelAfterResend: String?
    private(set) var readHookIds: [String] = []
    private(set) var resentIds: [String] = []

    func register(app: AppModel, account: AccountModel, eventTypes: [String]) async throws -> AppStoreHookEntry {
        throw Unsupported()
    }

    func unregister(_ entry: AppStoreHookEntry, account: AccountModel?) async throws {}

    func reRegister(_ entry: AppStoreHookEntry, account: AccountModel, eventTypes: [String]) async throws -> AppStoreHookEntry {
        throw Unsupported()
    }

    func updateEventTypes(of entry: AppStoreHookEntry, account: AccountModel, eventTypes: [String]) async throws -> AppStoreHookEntry? {
        nil
    }

    func ping(_ entry: AppStoreHookEntry, account: AccountModel) async throws {}

    func deliveries(of entry: AppStoreHookEntry, account: AccountModel, since: Date) async throws -> [AppStoreWebhookDelivery] {
        readHookIds.append(entry.hookId)
        return deliveries[entry.hookId] ?? []
    }

    func resend(deliveryId: String, account: AccountModel) async throws {
        resentIds.append(deliveryId)
        if deliveryId == cancelAfterResend {
            withUnsafeCurrentTask { $0?.cancel() }
        }
    }
}

// MARK: - Re-registration (relay forgot the device)

/// Regression: after the relay forgot the device and the client registered
/// it again, every app's webhook delivered to a dead relay hook. The rebuild
/// moves the existing webhook to a new relay hook instead of adding one.
extension AppStorePushServiceTests {

    private func webhook(_ id: String, name: String, url: String = "https://relay.test/asc/old",
                         isEnabled: Bool = true) -> AppStoreWebhook {
        AppStoreWebhook(id: id, name: name, url: url, isEnabled: isEnabled, eventTypes: AppStoreWebhookEvents.all)
    }

    private func storedEntry(webhookId: String) -> AppStoreHookEntry {
        .fixture(hookId: "asc-old", accountId: account.id, webhookId: webhookId)
    }

    func testRebuildMovesTheStoredWebhookToTheNewRelayHook() async throws {
        let other = webhook("wh-2", name: "StackConnect 99999999", url: "https://relay.test/asc/team")
        manager.webhooksByApp["app-1"] = [webhook("wh-1", name: "StackConnect oldowner"), other]
        let old = storedEntry(webhookId: "wh-1")
        store.items = [old]

        await makeService().rebuildHooksAfterReRegistration()

        let webhooks = try XCTUnwrap(manager.webhooksByApp["app-1"])
        XCTAssertEqual(webhooks.count, 2, "No second webhook")
        let moved = try XCTUnwrap(webhooks.first { $0.id == "wh-1" })
        XCTAssertEqual(moved.url, "https://relay.test/asc/asc-1")
        XCTAssertEqual(moved.name, AppStoreWebhookRegistrar.webhookName(ownerId: "owner-1"), "Renamed for the new owner")
        XCTAssertEqual(webhooks.first { $0.id == "wh-2" }, other, "Another device's webhook is left alone")
        let renewed = try XCTUnwrap(store.items.first)
        XCTAssertEqual(store.items.count, 1)
        XCTAssertEqual(renewed.hookId, "asc-1")
        XCTAssertEqual(renewed.webhookId, "wh-1")
        XCTAssertEqual(renewed.enabledAt, old.enabledAt)
        XCTAssertEqual(renewed.versions, old.versions)
        XCTAssertEqual(alerts.refreshCalls, 1)
    }

    func testRebuildFallsBackToAStackConnectWebhookByName() async throws {
        manager.webhooksByApp["app-1"] = [webhook("wh-other", name: "Another tool", url: "https://example.com/hook"),
                                          webhook("wh-7", name: "StackConnect oldowner")]
        store.items = [storedEntry(webhookId: "wh-gone")]

        await makeService().rebuildHooksAfterReRegistration()

        let webhooks = try XCTUnwrap(manager.webhooksByApp["app-1"])
        XCTAssertEqual(webhooks.count, 2, "No second webhook")
        XCTAssertEqual(webhooks.first { $0.id == "wh-7" }?.url, "https://relay.test/asc/asc-1")
        XCTAssertEqual(webhooks.first { $0.id == "wh-other" }?.url, "https://example.com/hook", "Other tools' webhooks are left alone")
        XCTAssertEqual(store.items.first?.webhookId, "wh-7")
        XCTAssertEqual(store.items.first?.hookId, "asc-1")
    }

    func testRebuildCreatesTheWebhookWhenNoneIsLeft() async throws {
        manager.webhooksByApp["app-1"] = [webhook("wh-other", name: "Another tool", url: "https://example.com/hook")]
        store.items = [storedEntry(webhookId: "wh-gone")]

        await makeService().rebuildHooksAfterReRegistration()

        let webhooks = try XCTUnwrap(manager.webhooksByApp["app-1"])
        XCTAssertEqual(webhooks.count, 2)
        let created = try XCTUnwrap(webhooks.first { $0.url == "https://relay.test/asc/asc-1" })
        XCTAssertTrue(created.isEnabled)
        XCTAssertEqual(store.items.first?.webhookId, created.id)
        XCTAssertEqual(store.items.first?.hookId, "asc-1")
    }

    func testRebuildKeepsTheRowWhenTheWebhookCannotBeMoved() async throws {
        manager.webhooksByApp["app-1"] = [webhook("wh-1", name: "StackConnect oldowner")]
        manager.updateError = .forbidden
        let old = storedEntry(webhookId: "wh-1")
        store.items = [old]

        await makeService().rebuildHooksAfterReRegistration()

        XCTAssertEqual(store.items, [old])
        XCTAssertEqual(relay.deletedAppStoreHookIds, ["asc-1"], "The new relay hook without a webhook goes")
        XCTAssertEqual(manager.webhooksByApp["app-1"]?.first?.url, "https://relay.test/asc/old")
    }

    func testReRegistrationNotificationRebuildsTheHooks() async throws {
        manager.webhooksByApp["app-1"] = [webhook("wh-1", name: "StackConnect oldowner")]
        store.items = [storedEntry(webhookId: "wh-1")]
        let service = makeService()
        let center = NotificationCenter()
        service.startObservingRelayReRegistration(center: center)

        center.post(name: .pushRelayDeviceReRegistered, object: nil)

        for _ in 0..<200 where store.items.first?.hookId != "asc-1" {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertEqual(store.items.first?.hookId, "asc-1")
    }
}
