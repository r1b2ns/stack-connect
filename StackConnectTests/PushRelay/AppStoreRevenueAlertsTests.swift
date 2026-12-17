import XCTest
@testable import StackConnect

// MARK: - Doubles

@MainActor
final class InMemoryAppStoreRevenueHookStore: AppStoreRevenueHookStoring {
    var items: [AppStoreRevenueHookEntry]

    init(_ items: [AppStoreRevenueHookEntry] = []) {
        self.items = items
    }

    func entries() async -> [AppStoreRevenueHookEntry] { items }

    func save(_ entry: AppStoreRevenueHookEntry) async {
        items.removeAll { $0.hookId == entry.hookId || $0.appKey == entry.appKey }
        items.append(entry)
    }

    func remove(hookId: String) async {
        items.removeAll { $0.hookId == hookId }
    }
}

extension AppStoreRevenueHookEntry {
    static func fixture(hookId: String = "rev-9", accountId: String, appId: String = "app-1",
                        url: String = "https://relay.test/revenue/rev-9") -> AppStoreRevenueHookEntry {
        AppStoreRevenueHookEntry(hookId: hookId, accountId: accountId, appId: appId, appName: "Trailhead", url: url,
                                 enabledAt: Date(timeIntervalSince1970: 1_800_000_000))
    }
}

// MARK: - View model

/// Settings › Push › App Store Connect › "Revenue alerts"
/// (`AppStorePushSettingsViewModel` over the real
/// `AppStoreRevenueAlertService`): the app's App Store Server Notifications
/// URLs set to a relay revenue hook only when both are empty, never the
/// developer's own URL replaced or cleared, no orphan hook, and the state
/// read back on load.
@MainActor
final class AppStorePushSettingsRevenueTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var service: MockAppStorePushService!
    private var relay: MockPushRelayClient!
    private var analytics: MockAnalyticsTracker!
    private var manager: InMemoryAppStoreWebhookManager!
    private var store: InMemoryAppStoreRevenueHookStore!
    private var alerts: MockAlertTokenRefresher!
    private var revenue: AppStoreRevenueAlertService!
    private let account = AccountModel(name: "Northwind", providerType: .apple)
    private let ownServer = "https://payments.example.com/asn"

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        service = MockAppStorePushService()
        relay = MockPushRelayClient()
        service.relay = relay
        analytics = MockAnalyticsTracker()
        manager = InMemoryAppStoreWebhookManager()
        store = InMemoryAppStoreRevenueHookStore()
        alerts = MockAlertTokenRefresher()
        revenue = AppStoreRevenueAlertService(relay: relay, managers: StubAppStoreWebhookManagerFactory(manager: manager), store: store,
                                              alerts: alerts, keychain: MockKeyStorable(),
                                              now: { Date(timeIntervalSince1970: 1_800_000_000) })
        try await storage.save(account, id: account.id)
        let app = AppModel.ascFixture(id: "app-1", accountId: account.id)
        try await storage.save(app, id: "\(app.accountId).\(app.id)")
    }

    private func makeViewModel() -> AppStorePushSettingsViewModel {
        AppStorePushSettingsViewModel(storage: storage, service: service, relay: relay, analytics: analytics,
                                      areActivitiesEnabled: { true },
                                      notificationAuthorization: StubNotificationAuthorizationCenter(status: .authorized),
                                      revenue: revenue, showsOwnerId: false)
    }

    private func appRow(_ sut: AppStorePushSettingsViewModel) throws -> AppStorePushAppRow {
        try XCTUnwrap(sut.uiState.accounts.first?.apps.first { $0.id == "app-1" })
    }

    private var updates: [AppStoreServerNotificationURLChanges] {
        manager.calls.compactMap {
            if case .updateServerNotificationURLs(_, let changes) = $0 { return changes }
            return nil
        }
    }

    // MARK: - On

    func testOnWithEmptyURLsCreatesAHookAndSetsBothURLsToV2() async throws {
        let sut = makeViewModel()
        await sut.load()

        await sut.setRevenueAlerts(true, appId: "app-1", accountId: account.id)

        XCTAssertEqual(relay.createdRevenueHookIds, ["rev-1"])
        let hookURL = "https://relay.test/revenue/rev-1"
        XCTAssertEqual(updates, [AppStoreServerNotificationURLChanges(productionUrl: .set(hookURL), productionVersion: .set("V2"),
                                                                      sandboxUrl: .set(hookURL), sandboxVersion: .set("V2"))])
        XCTAssertEqual(manager.serverNotificationURLsByApp["app-1"],
                       AppStoreServerNotificationURLs(productionUrl: hookURL, productionVersion: "V2", sandboxUrl: hookURL, sandboxVersion: "V2"))
        XCTAssertEqual(store.items, [AppStoreRevenueHookEntry(hookId: "rev-1", accountId: account.id, appId: "app-1", appName: "Trailhead",
                                                              url: hookURL, enabledAt: Date(timeIntervalSince1970: 1_800_000_000))])
        let row = try appRow(sut)
        XCTAssertTrue(row.isRevenueOn)
        XCTAssertFalse(row.isRevenueBusy)
        XCTAssertNil(row.revenueNotice)
        XCTAssertNil(row.revenueErrorMessage)
        XCTAssertFalse(row.isOn, "The webhook toggle is separate")
        XCTAssertEqual(relay.registerCalls, 1, "The device registered first")
        XCTAssertEqual(alerts.refreshCalls, 1, "The alert token follows")
        XCTAssertEqual(sut.uiState.status, .ready)
        let event = try XCTUnwrap(analytics.actions(of: .enableRevenueAlerts).first)
        XCTAssertEqual(event.parameters["result"], .string("success"))
    }

    func testOnWithAnExistingURLChangesNothingAndExplains() async throws {
        manager.serverNotificationURLsByApp["app-1"] = AppStoreServerNotificationURLs(productionUrl: ownServer, productionVersion: "V2")
        let sut = makeViewModel()
        await sut.load()

        await sut.setRevenueAlerts(true, appId: "app-1", accountId: account.id)

        XCTAssertTrue(relay.createdRevenueHookIds.isEmpty, "No hook")
        XCTAssertTrue(updates.isEmpty, "The developer's URL is never replaced")
        XCTAssertEqual(manager.serverNotificationURLsByApp["app-1"]?.productionUrl, ownServer)
        XCTAssertTrue(store.items.isEmpty)
        let row = try appRow(sut)
        XCTAssertFalse(row.isRevenueOn)
        XCTAssertEqual(row.revenueNotice, .urlInUse)
        XCTAssertFalse(AppStoreRevenueNotice.urlInUse.message.contains(ownServer), "No URL is shown")
        XCTAssertNil(row.revenueErrorMessage)
        let event = try XCTUnwrap(analytics.actions(of: .enableRevenueAlerts).first)
        XCTAssertEqual(event.parameters["result"], .string("failure"))
        XCTAssertEqual(event.parameters["error_category"], .string("duplicate"))
    }

    func testOnWithOnlyTheSandboxURLSetChangesNothing() async throws {
        manager.serverNotificationURLsByApp["app-1"] = AppStoreServerNotificationURLs(sandboxUrl: ownServer, sandboxVersion: "V1")
        let sut = makeViewModel()
        await sut.load()

        await sut.setRevenueAlerts(true, appId: "app-1", accountId: account.id)

        XCTAssertTrue(relay.createdRevenueHookIds.isEmpty)
        XCTAssertTrue(updates.isEmpty)
        XCTAssertEqual(try appRow(sut).revenueNotice, .urlInUse)
    }

    func testAPatchFailureDeletesTheHook() async throws {
        manager.updateServerNotificationURLsError = .invalidAttribute(nil)
        let sut = makeViewModel()
        await sut.load()

        await sut.setRevenueAlerts(true, appId: "app-1", accountId: account.id)

        XCTAssertEqual(relay.createdRevenueHookIds, ["rev-1"])
        XCTAssertEqual(relay.deletedRevenueHookIds, ["rev-1"], "No orphan hook on the relay")
        XCTAssertTrue(relay.revenueHookList.isEmpty)
        XCTAssertTrue(store.items.isEmpty)
        let row = try appRow(sut)
        XCTAssertFalse(row.isRevenueOn)
        XCTAssertEqual(row.revenueFailedAction, .enable)
        XCTAssertEqual(row.revenueErrorMessage, AppStorePushSettingsViewModel.revenueMessage(for: .rejected))
        XCTAssertFalse(row.revenueErrorMessage?.contains("relay.test") ?? true, "The hook URL is never shown")
        let event = try XCTUnwrap(analytics.actions(of: .enableRevenueAlerts).first)
        XCTAssertEqual(event.parameters["error_category"], .string("validation"))

        await sut.retryRevenueAlerts(appId: "app-1", accountId: account.id)

        XCTAssertTrue(try appRow(sut).isRevenueOn, "Retry goes through")
        XCTAssertEqual(relay.revenueHookList.map(\.hookId), ["rev-2"])
    }

    func testAForbiddenKeyIsWordedForTheURLs() async throws {
        manager.fetchServerNotificationURLsError = .forbidden
        let sut = makeViewModel()
        await sut.load()

        await sut.setRevenueAlerts(true, appId: "app-1", accountId: account.id)

        let row = try appRow(sut)
        XCTAssertEqual(row.revenueErrorMessage, AppStorePushSettingsViewModel.revenueMessage(for: .missingRole))
        XCTAssertNotEqual(row.revenueErrorMessage, AppStorePushError.missingRole.message)
        XCTAssertTrue(relay.createdRevenueHookIds.isEmpty)
    }

    func testAForbiddenKeyAsksForANewKeyForTheServerNotificationsURL() async throws {
        manager.fetchServerNotificationURLsError = .forbidden
        let sut = makeViewModel()
        await sut.load()

        await sut.setRevenueAlerts(true, appId: "app-1", accountId: account.id)

        XCTAssertEqual(try appRow(sut).revenuePermissionRequest, .appStoreConnectKey(.serverNotifications))
        XCTAssertNil(try appRow(sut).permissionRequest, "The webhook row is untouched")

        manager.fetchServerNotificationURLsError = nil
        manager.updateServerNotificationURLsError = .invalidAttribute(nil)
        await sut.retryRevenueAlerts(appId: "app-1", accountId: account.id)

        XCTAssertNotNil(try appRow(sut).revenueErrorMessage)
        XCTAssertNil(try appRow(sut).revenuePermissionRequest, "A refused URL is not a role problem")
    }

    func testTheTwentyFirstHookIsExplained() async throws {
        relay.createRevenueHookError = .rejected(statusCode: 409)
        let sut = makeViewModel()
        await sut.load()

        await sut.setRevenueAlerts(true, appId: "app-1", accountId: account.id)

        XCTAssertEqual(try appRow(sut).revenueErrorMessage,
                       AppStorePushSettingsViewModel.revenueMessage(for: .relay(.rejected(statusCode: 409))))
        XCTAssertTrue(updates.isEmpty)
    }

    func testAnImportedAccountCannotTurnItOn() async throws {
        let imported = AccountModel(name: "Shared", providerType: .apple, origin: .imported)
        try await storage.save(imported, id: imported.id)
        let app = AppModel.ascFixture(id: "app-2", accountId: imported.id)
        try await storage.save(app, id: "\(app.accountId).\(app.id)")
        let sut = makeViewModel()
        await sut.load()

        await sut.setRevenueAlerts(true, appId: "app-2", accountId: imported.id)

        XCTAssertTrue(manager.calls.isEmpty)
        XCTAssertTrue(relay.createdRevenueHookIds.isEmpty)
    }

    // MARK: - Off

    func testOffClearsOnlyOurURLAndDeletesTheHook() async throws {
        let entry = AppStoreRevenueHookEntry.fixture(accountId: account.id)
        store.items = [entry]
        relay.identity = .fixture
        relay.revenueHookList = [PushRelayRevenueHook(hookId: entry.hookId, url: entry.url)]
        // Sandbox is ours; production was set to the developer's server since.
        manager.serverNotificationURLsByApp["app-1"] = AppStoreServerNotificationURLs(productionUrl: ownServer, productionVersion: "V1",
                                                                                      sandboxUrl: entry.url, sandboxVersion: "V2")
        let sut = makeViewModel()
        await sut.load()
        XCTAssertTrue(try appRow(sut).isRevenueOn, "One URL is still ours")

        await sut.setRevenueAlerts(false, appId: "app-1", accountId: account.id)

        XCTAssertEqual(updates, [AppStoreServerNotificationURLChanges(sandboxUrl: .clear, sandboxVersion: .clear)])
        XCTAssertEqual(manager.serverNotificationURLsByApp["app-1"],
                       AppStoreServerNotificationURLs(productionUrl: ownServer, productionVersion: "V1"), "The developer's URL stays")
        XCTAssertEqual(relay.deletedRevenueHookIds, [entry.hookId])
        XCTAssertTrue(store.items.isEmpty)
        let row = try appRow(sut)
        XCTAssertFalse(row.isRevenueOn)
        XCTAssertNil(row.revenueErrorMessage)
        XCTAssertEqual(analytics.actions(of: .disableRevenueAlerts).first?.parameters["result"], .string("success"))
    }

    func testOffClearsBothURLsWhenBothAreOurs() async throws {
        let entry = AppStoreRevenueHookEntry.fixture(accountId: account.id)
        store.items = [entry]
        manager.serverNotificationURLsByApp["app-1"] = AppStoreServerNotificationURLs(productionUrl: entry.url, productionVersion: "V2",
                                                                                      sandboxUrl: entry.url, sandboxVersion: "V2")
        let sut = makeViewModel()
        await sut.load()

        await sut.setRevenueAlerts(false, appId: "app-1", accountId: account.id)

        XCTAssertEqual(updates, [AppStoreServerNotificationURLChanges(productionUrl: .clear, productionVersion: .clear,
                                                                      sandboxUrl: .clear, sandboxVersion: .clear)])
        XCTAssertEqual(manager.serverNotificationURLsByApp["app-1"], AppStoreServerNotificationURLs())
        XCTAssertEqual(relay.deletedRevenueHookIds, [entry.hookId])
    }

    func testOffKeepsEverythingWhenAppStoreConnectDidNotAnswer() async throws {
        let entry = AppStoreRevenueHookEntry.fixture(accountId: account.id)
        store.items = [entry]
        manager.serverNotificationURLsByApp["app-1"] = AppStoreServerNotificationURLs(productionUrl: entry.url, sandboxUrl: entry.url)
        let sut = makeViewModel()
        await sut.load()
        manager.fetchServerNotificationURLsError = .network

        await sut.setRevenueAlerts(false, appId: "app-1", accountId: account.id)

        XCTAssertTrue(relay.deletedRevenueHookIds.isEmpty, "The hook still receives the app's notifications")
        XCTAssertEqual(store.items, [entry])
        let row = try appRow(sut)
        XCTAssertTrue(row.isRevenueOn)
        XCTAssertEqual(row.revenueFailedAction, .disable)
    }

    // MARK: - Reconcile

    func testLoadKeepsAHookStillSet() async throws {
        let entry = AppStoreRevenueHookEntry.fixture(accountId: account.id)
        store.items = [entry]
        manager.serverNotificationURLsByApp["app-1"] = AppStoreServerNotificationURLs(productionUrl: entry.url, sandboxUrl: entry.url)
        let sut = makeViewModel()

        await sut.load()

        XCTAssertTrue(try appRow(sut).isRevenueOn)
        XCTAssertTrue(relay.deletedRevenueHookIds.isEmpty)
        XCTAssertEqual(store.items, [entry])
    }

    func testLoadTurnsOffAHookChangedInAppStoreConnect() async throws {
        let entry = AppStoreRevenueHookEntry.fixture(accountId: account.id)
        store.items = [entry]
        relay.identity = .fixture
        relay.revenueHookList = [PushRelayRevenueHook(hookId: entry.hookId, url: entry.url)]
        manager.serverNotificationURLsByApp["app-1"] = AppStoreServerNotificationURLs(productionUrl: ownServer, sandboxUrl: ownServer)
        let sut = makeViewModel()

        await sut.load()

        let row = try appRow(sut)
        XCTAssertFalse(row.isRevenueOn)
        XCTAssertEqual(row.revenueNotice, .changedInAppStoreConnect)
        XCTAssertTrue(store.items.isEmpty, "The mapping goes")
        XCTAssertEqual(relay.deletedRevenueHookIds, [entry.hookId], "The relay hook goes too")
        XCTAssertTrue(updates.isEmpty, "The developer's URLs are left alone")
    }

    func testLoadKeepsTheHookWhenTheURLsCannotBeRead() async throws {
        let entry = AppStoreRevenueHookEntry.fixture(accountId: account.id)
        store.items = [entry]
        manager.fetchServerNotificationURLsError = .network
        let sut = makeViewModel()

        await sut.load()

        XCTAssertTrue(try appRow(sut).isRevenueOn)
        XCTAssertEqual(store.items, [entry])
        XCTAssertTrue(relay.deletedRevenueHookIds.isEmpty)
    }

    func testLoadShowsAnArchivedAppStillOn() async throws {
        let entry = AppStoreRevenueHookEntry.fixture(accountId: account.id, appId: "gone-app")
        store.items = [entry]
        manager.serverNotificationURLsByApp["gone-app"] = AppStoreServerNotificationURLs(productionUrl: entry.url)
        let sut = makeViewModel()

        await sut.load()

        let row = try XCTUnwrap(sut.uiState.accounts.first?.apps.first { $0.id == "gone-app" })
        XCTAssertTrue(row.isRevenueOn)
    }
}

// MARK: - Service

/// `AppStoreRevenueAlertService` beyond what the screen covers.
@MainActor
final class AppStoreRevenueAlertServiceTests: XCTestCase {

    private var relay: MockPushRelayClient!
    private var manager: InMemoryAppStoreWebhookManager!
    private var store: InMemoryAppStoreRevenueHookStore!
    private var alerts: MockAlertTokenRefresher!
    private var sut: AppStoreRevenueAlertService!
    private let account = AccountModel(name: "Northwind", providerType: .apple)
    private let app = AppModel.ascFixture(id: "app-1", accountId: "acc")

    override func setUp() async throws {
        try await super.setUp()
        relay = MockPushRelayClient(identity: .fixture)
        manager = InMemoryAppStoreWebhookManager()
        store = InMemoryAppStoreRevenueHookStore()
        alerts = MockAlertTokenRefresher()
        sut = makeService(relayBaseURL: relayBaseURL)
    }

    private let relayBaseURL = URL(string: "https://relay.test")
    /// A URL of a hook the relay deleted (owner without a reachable device).
    private let deadHookURL = "https://relay.test/assn/old-3"

    private func makeService(relayBaseURL: URL?) -> AppStoreRevenueAlertService {
        AppStoreRevenueAlertService(relay: relay, managers: StubAppStoreWebhookManagerFactory(manager: manager), store: store,
                                    alerts: alerts, keychain: MockKeyStorable(), relayBaseURL: relayBaseURL)
    }

    // MARK: - A StackConnect URL whose hook is gone

    /// Regression: the relay deleted the hook, the app's URL still pointed
    /// at it, and revenue alerts could never be turned on again (`urlInUse`).
    func testADeadStackConnectURLIsReplacedByANewHook() async throws {
        manager.serverNotificationURLsByApp["app-1"] = AppStoreServerNotificationURLs(productionUrl: deadHookURL, productionVersion: "V2",
                                                                                      sandboxUrl: deadHookURL, sandboxVersion: "V2")

        let outcome = try await sut.enable(app: app, account: account)

        guard case .enabled(let entry) = outcome else { return XCTFail("Expected a new hook, got \(outcome)") }
        XCTAssertEqual(relay.createdRevenueHookIds, ["rev-1"])
        XCTAssertEqual(entry.hookId, "rev-1")
        XCTAssertEqual(manager.serverNotificationURLsByApp["app-1"]?.productionUrl, entry.url)
        XCTAssertEqual(manager.serverNotificationURLsByApp["app-1"]?.sandboxUrl, entry.url)
        XCTAssertEqual(store.items.map(\.hookId), ["rev-1"])
    }

    func testADeadStackConnectURLInOneFieldOnlyIsReplaced() async throws {
        manager.serverNotificationURLsByApp["app-1"] = AppStoreServerNotificationURLs(sandboxUrl: deadHookURL, sandboxVersion: "V2")

        let outcome = try await sut.enable(app: app, account: account)

        guard case .enabled = outcome else { return XCTFail("Expected a new hook, got \(outcome)") }
        XCTAssertEqual(relay.createdRevenueHookIds, ["rev-1"])
    }

    func testAForeignURLIsStillInUse() async throws {
        manager.serverNotificationURLsByApp["app-1"] = AppStoreServerNotificationURLs(productionUrl: "https://payments.example.com/asn")

        let outcome = try await sut.enable(app: app, account: account)

        XCTAssertEqual(outcome, .urlInUse)
        XCTAssertTrue(relay.createdRevenueHookIds.isEmpty)
        XCTAssertEqual(manager.serverNotificationURLsByApp["app-1"]?.productionUrl, "https://payments.example.com/asn")
    }

    func testTheSamePathOnAnotherHostIsNotTakenOver() async throws {
        for foreign in ["https://evil.example/assn/old-3", "https://relay.test.evil.example/assn/old-3",
                        "http://relay.test/assn/old-3", "https://relay.test:8443/assn/old-3"] {
            manager.serverNotificationURLsByApp["app-1"] = AppStoreServerNotificationURLs(productionUrl: foreign)

            let outcome = try await sut.enable(app: app, account: account)

            XCTAssertEqual(outcome, .urlInUse, foreign)
        }
        XCTAssertTrue(relay.createdRevenueHookIds.isEmpty)
    }

    func testADeadURLNextToTheDevelopersOwnIsLeftAlone() async throws {
        manager.serverNotificationURLsByApp["app-1"] = AppStoreServerNotificationURLs(productionUrl: "https://payments.example.com/asn",
                                                                                      sandboxUrl: deadHookURL)

        let outcome = try await sut.enable(app: app, account: account)

        XCTAssertEqual(outcome, .urlInUse, "The developer's URL is never replaced")
        XCTAssertTrue(relay.createdRevenueHookIds.isEmpty)
    }

    func testOtherRelayPathsAreNotTakenOver() async throws {
        for other in ["https://relay.test/ci/github/h1", "https://relay.test/assn/", "https://relay.test/assn/a/b",
                      "https://relay.test/assn/old-3?x=1"] {
            manager.serverNotificationURLsByApp["app-1"] = AppStoreServerNotificationURLs(productionUrl: other)

            let outcome = try await sut.enable(app: app, account: account)

            XCTAssertEqual(outcome, .urlInUse, other)
        }
    }

    func testWithoutARelayBaseURLADeadURLIsInUseAsBefore() async throws {
        let service = makeService(relayBaseURL: nil)
        manager.serverNotificationURLsByApp["app-1"] = AppStoreServerNotificationURLs(productionUrl: deadHookURL, sandboxUrl: deadHookURL)

        let outcome = try await service.enable(app: app, account: account)

        XCTAssertEqual(outcome, .urlInUse)
        XCTAssertTrue(relay.createdRevenueHookIds.isEmpty)
    }

    func testACurrentOwnHookOnTheRelayHostIsStillAdopted() async throws {
        relay.revenueHookList = [PushRelayRevenueHook(hookId: "rev-7", url: "https://relay.test/assn/rev-7")]
        manager.serverNotificationURLsByApp["app-1"] = AppStoreServerNotificationURLs(productionUrl: "https://relay.test/assn/rev-7",
                                                                                      sandboxUrl: "https://relay.test/assn/rev-7")

        let outcome = try await sut.enable(app: app, account: account)

        guard case .enabled(let entry) = outcome else { return XCTFail("Expected the hook back, got \(outcome)") }
        XCTAssertEqual(entry.hookId, "rev-7")
        XCTAssertTrue(relay.createdRevenueHookIds.isEmpty, "Adopted, not replaced")
        XCTAssertTrue(updates.isEmpty, "The URLs stay")
    }

    private var updates: [AppStoreServerNotificationURLChanges] {
        manager.calls.compactMap {
            if case .updateServerNotificationURLs(_, let changes) = $0 { return changes }
            return nil
        }
    }

    func testThisOwnersHookAlreadySetIsTakenBack() async throws {
        relay.revenueHookList = [PushRelayRevenueHook(hookId: "rev-7", url: "https://relay.test/revenue/rev-7")]
        manager.serverNotificationURLsByApp["app-1"] = AppStoreServerNotificationURLs(productionUrl: "https://relay.test/revenue/rev-7",
                                                                                      sandboxUrl: "https://relay.test/revenue/rev-7")

        let outcome = try await sut.enable(app: app, account: account)

        guard case .enabled(let entry) = outcome else { return XCTFail("Expected the hook back, got \(outcome)") }
        XCTAssertEqual(entry.hookId, "rev-7")
        XCTAssertEqual(store.items.map(\.hookId), ["rev-7"])
        XCTAssertTrue(relay.createdRevenueHookIds.isEmpty)
    }

    func testA5xxThatWasAppliedCountsAsSet() async throws {
        let patching = FailingAfterApplyManager()
        let service = AppStoreRevenueAlertService(relay: relay, managers: StubAnyManagerFactory(manager: patching), store: store,
                                                  alerts: alerts, keychain: MockKeyStorable())

        let outcome = try await service.enable(app: app, account: account)

        guard case .enabled = outcome else { return XCTFail("Expected on, got \(outcome)") }
        XCTAssertTrue(relay.deletedRevenueHookIds.isEmpty, "The change went through: the hook stays")
    }

    func testAnAccountWithoutAManagerNeedsAnAPIKey() async {
        let service = AppStoreRevenueAlertService(relay: relay, managers: StubAppStoreWebhookManagerFactory(manager: nil), store: store,
                                                  alerts: alerts, keychain: MockKeyStorable())
        do {
            _ = try await service.enable(app: app, account: account)
            XCTFail("Expected missing credentials")
        } catch {
            XCTAssertEqual(error as? AppStorePushError, .missingCredentials)
        }
    }

    func testDisableWithoutTheAccountStillDeletesTheHook() async throws {
        let entry = AppStoreRevenueHookEntry.fixture(accountId: account.id)
        store.items = [entry]

        try await sut.disable(entry, account: nil)

        XCTAssertEqual(relay.deletedRevenueHookIds, [entry.hookId])
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertTrue(manager.calls.isEmpty)
    }

    func testDisableOfAHookTheRelayForgotStillSucceeds() async throws {
        let entry = AppStoreRevenueHookEntry.fixture(accountId: account.id)
        store.items = [entry]
        relay.deleteRevenueHookError = .notFound

        try await sut.disable(entry, account: account)

        XCTAssertTrue(store.items.isEmpty)
    }

    func testRemoveAllOfAnAccount() async {
        let mine = AppStoreRevenueHookEntry.fixture(hookId: "rev-1", accountId: account.id, appId: "app-1", url: "https://relay.test/revenue/rev-1")
        let other = AppStoreRevenueHookEntry.fixture(hookId: "rev-2", accountId: "other", appId: "app-2", url: "https://relay.test/revenue/rev-2")
        store.items = [mine, other]
        manager.serverNotificationURLsByApp["app-1"] = AppStoreServerNotificationURLs(productionUrl: mine.url, sandboxUrl: mine.url)

        await sut.removeAll(of: account)

        XCTAssertEqual(store.items, [other])
        XCTAssertEqual(relay.deletedRevenueHookIds, ["rev-1"])
        XCTAssertEqual(manager.serverNotificationURLsByApp["app-1"], AppStoreServerNotificationURLs())
    }

    func testPushServiceRemovesTheRevenueAlertsOfADeletedAccount() async {
        let revenue = RecordingRevenueService()
        let push = AppStorePushService(registrar: nil, store: InMemoryAppStoreHookStore(), observer: MockTokenObserver(),
                                       alerts: alerts, storage: MockPersistentStorable(), preferences: InMemoryPushAlertPreferencesStore(),
                                       revenue: revenue)

        await push.removeAll(of: account)

        XCTAssertEqual(revenue.removedAccounts, [account.id])
    }
}

// MARK: - Service doubles

/// Answers the PATCH with a 5xx after applying it (D13).
@MainActor
private final class FailingAfterApplyManager: AppStoreWebhookManaging {
    private var urls = AppStoreServerNotificationURLs()

    func webhooks(appId: String) async throws -> [AppStoreWebhook] { [] }
    func createWebhook(appId: String, draft: AppStoreWebhookDraft) async throws -> AppStoreWebhook { throw AppStoreWebhookError.network }
    func updateWebhook(id: String, changes: AppStoreWebhookChanges) async throws -> AppStoreWebhook { throw AppStoreWebhookError.network }
    func deleteWebhook(id: String) async throws {}
    func ping(webhookId: String) async throws {}
    func deliveries(webhookId: String, since: Date) async throws -> [AppStoreWebhookDelivery] { [] }
    func resendDelivery(id: String) async throws {}
    func serverNotificationURLs(appId: String) async throws -> AppStoreServerNotificationURLs { urls }

    func updateServerNotificationURLs(appId: String, changes: AppStoreServerNotificationURLChanges) async throws -> AppStoreServerNotificationURLs {
        if case .set(let url) = changes.productionUrl { urls.productionUrl = url }
        if case .set(let url) = changes.sandboxUrl { urls.sandboxUrl = url }
        throw AppStoreWebhookError.server(statusCode: 500)
    }
}

@MainActor
private final class StubAnyManagerFactory: AppStoreWebhookManagerMaking {
    let manager: any AppStoreWebhookManaging
    init(manager: any AppStoreWebhookManaging) { self.manager = manager }
    func makeManager(for account: AccountModel, keychain: KeyStorable) -> (any AppStoreWebhookManaging)? { manager }
}

@MainActor
private final class RecordingRevenueService: AppStoreRevenueAlertManaging {
    private(set) var removedAccounts: [String] = []
    func entries() async -> [AppStoreRevenueHookEntry] { [] }
    func enable(app: AppModel, account: AccountModel) async throws -> AppStoreRevenueEnableOutcome { .urlInUse }
    func disable(_ entry: AppStoreRevenueHookEntry, account: AccountModel?) async throws {}
    func reconcile(_ entry: AppStoreRevenueHookEntry, account: AccountModel) async -> AppStoreRevenueReconcileOutcome { .unknown }
    func removeAll(of account: AccountModel) async { removedAccounts.append(account.id) }
}
