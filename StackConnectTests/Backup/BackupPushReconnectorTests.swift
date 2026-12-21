import Combine
import XCTest
@testable import StackConnect

/// `BackupPushReconnector` (plan `full-backup.md` §5.1): the restored push
/// settings wait for this device's relay identity, then go through the
/// existing push services.
@MainActor
final class BackupPushReconnectorTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var identity: InMemoryPushRelayIdentityStore!
    private var relay: MockPushRelayClient!
    private var subscriptions: MockCIPushSubscriptionService!
    private var appStore: MockAppStorePushService!
    private var revenue: RecordingAppStoreRevenueService!
    private var playRevenue: RecordingPlayRevenueService!
    private var entitlement: MockPushEntitlementSync!
    private var sut: BackupPushReconnector!

    private let github = AccountModel(id: "acc-gh", name: "Northwind GH", providerType: .github, authMethod: .accessToken)
    private let northwind = AccountModel(id: "acc-nw", name: "Northwind", providerType: .apple, origin: .created)
    private let shared = AccountModel(id: "acc-shared", name: "Shared", providerType: .apple, origin: .imported)
    private let contosoPlay = AccountModel(id: "acc-play", name: "Contoso Play", providerType: .googlePlay, origin: .created)

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        identity = InMemoryPushRelayIdentityStore()
        relay = MockPushRelayClient()
        subscriptions = MockCIPushSubscriptionService()
        appStore = MockAppStorePushService()
        revenue = RecordingAppStoreRevenueService()
        playRevenue = RecordingPlayRevenueService()
        entitlement = MockPushEntitlementSync()
        entitlement.outcome = .reported(PushRelayEntitlementReport(ownerId: "owner-1", canPush: true))
        sut = makeSUT()
    }

    private func makeSUT() -> BackupPushReconnector {
        BackupPushReconnector(storage: storage, identity: identity, relay: relay, subscriptions: subscriptions,
                              appStore: appStore, appStoreRevenue: revenue, googlePlayRevenue: playRevenue, entitlement: entitlement)
    }

    override func tearDown() async throws {
        sut = nil
        entitlement = nil
        playRevenue = nil
        revenue = nil
        appStore = nil
        subscriptions = nil
        relay = nil
        identity = nil
        storage = nil
        try await super.tearDown()
    }

    private func watched(_ accountId: String) -> BackupWatchedRepositoryDTO {
        BackupWatchedRepositoryDTO(CIPushSubscription(
            accountId: accountId, host: .github, repositoryId: "github:northwind/app", repositoryName: "northwind/app",
            scope: .mine, hookId: "", hookURL: "", enabledAt: Date(timeIntervalSince1970: 1_797_000_000)
        ))
    }

    private func pending() async throws -> BackupPendingPush? {
        try await storage.fetch(BackupPendingPush.self, id: BackupPendingPush.storageId)
    }

    func testNothingPending() async {
        let outcome = await sut.reconnect()
        XCTAssertEqual(outcome, .nothingPending)
    }

    func testEverythingWaitsWithoutARelayIdentity() async throws {
        try await storage.save(github, id: github.id)
        await sut.save(BackupPendingPush(alertCategories: ["star": false], watchedRepositories: [watched(github.id)]))

        let outcome = await sut.reconnect()

        XCTAssertEqual(outcome, .waitingForIdentity)
        XCTAssertTrue(relay.preferenceChanges.isEmpty)
        XCTAssertTrue(subscriptions.enableCalls.isEmpty)
        let stored = try await pending()
        XCTAssertEqual(stored?.watchedRepositories.count, 1)
    }

    func testSendsTheCategoriesAndFollowsTheRepositories() async throws {
        identity.identity = .fixture
        try await storage.save(github, id: github.id)
        await sut.save(BackupPendingPush(alertCategories: ["star": false], watchedRepositories: [watched(github.id)]))

        let outcome = await sut.reconnect()

        XCTAssertEqual(outcome, .reconnected(remaining: 0))
        XCTAssertEqual(relay.preferenceChanges.last?[.star], false)
        XCTAssertEqual(subscriptions.appliedPreferences.count, 1)
        XCTAssertEqual(subscriptions.enableCalls.map(\.scope), [.mine])
        let stored = try await pending()
        XCTAssertNil(stored, "nothing left waiting")
    }

    func testAFailingRepositoryKeepsWaiting() async throws {
        identity.identity = .fixture
        try await storage.save(github, id: github.id)
        subscriptions.enableError = .missingCredentials
        await sut.save(BackupPendingPush(alertCategories: nil, watchedRepositories: [watched(github.id)]))

        let outcome = await sut.reconnect()

        XCTAssertEqual(outcome, .reconnected(remaining: 1))
        let stored = try await pending()
        XCTAssertEqual(stored?.watchedRepositories.map(\.accountId), [github.id])
    }

    func testARepositoryOfAGoneAccountIsDropped() async throws {
        identity.identity = .fixture
        await sut.save(BackupPendingPush(alertCategories: nil, watchedRepositories: [watched("acc-gone")]))

        let outcome = await sut.reconnect()

        XCTAssertEqual(outcome, .reconnected(remaining: 0))
        XCTAssertTrue(subscriptions.enableCalls.isEmpty)
    }

    func testSavesMergeWithWhatWaits() async throws {
        await sut.save(BackupPendingPush(alertCategories: ["star": true], watchedRepositories: [watched(github.id)]))
        await sut.save(BackupPendingPush(alertCategories: nil, watchedRepositories: [watched(github.id), watched("acc-other")]))

        let stored = try await pending()
        XCTAssertEqual(stored?.alertCategories, ["star": true])
        XCTAssertEqual(stored?.watchedRepositories.map(\.accountId), [github.id, "acc-other"])
    }

    // MARK: - Subscription gate

    private func storeHooksPending() -> BackupPendingPush {
        BackupPendingPush(
            alertCategories: ["star": true],
            watchedRepositories: [watched(github.id)],
            appStoreApps: [BackupPushAppDTO(accountId: northwind.id, appId: "100")],
            appStoreRevenueApps: [BackupPushAppDTO(accountId: northwind.id, appId: "100")],
            googlePlayRevenue: [BackupGooglePlayRevenueDTO(accountId: contosoPlay.id, apps: [.init(packageName: "com.contoso.app", name: "Contoso")],
                                                           categories: ["refund": false, "unknown": true])]
        )
    }

    private func seedAccountsAndApps() async throws {
        for account in [github, northwind, contosoPlay] { try await storage.save(account, id: account.id) }
        let app = AppModel.ascFixture(id: "100", accountId: northwind.id)
        try await storage.save(app, id: "app-100")
    }

    func testWithoutASubscriptionNothingIsCreatedAndEverythingWaits() async throws {
        identity.identity = .fixture
        try await seedAccountsAndApps()
        entitlement.outcome = .reported(PushRelayEntitlementReport(ownerId: "owner-1", canPush: false))
        await sut.save(storeHooksPending())

        let outcome = await sut.reconnect()

        XCTAssertEqual(outcome, .waitingForSubscription)
        XCTAssertEqual(entitlement.triggers, [.registration], "the registration's report, shared")
        XCTAssertTrue(relay.preferenceChanges.isEmpty)
        XCTAssertTrue(subscriptions.enableCalls.isEmpty)
        XCTAssertTrue(appStore.enabledAppIds.isEmpty)
        XCTAssertTrue(revenue.enabledAppIds.isEmpty)
        XCTAssertTrue(playRevenue.enabledAccounts.isEmpty)
        let stored = try await pending()
        XCTAssertEqual(stored, storeHooksPending())
    }

    func testTheSubscriptionArrivingLaterSendsEverythingOnce() async throws {
        identity.identity = .fixture
        try await seedAccountsAndApps()
        entitlement.outcome = .reported(PushRelayEntitlementReport(ownerId: "owner-1", canPush: false))
        await sut.save(storeHooksPending())
        _ = await sut.reconnect()

        entitlement.outcome = .reported(PushRelayEntitlementReport(ownerId: "owner-1", canPush: true))
        let outcome = await sut.reconnect()
        let again = await sut.reconnect()

        XCTAssertEqual(outcome, .reconnected(remaining: 0))
        XCTAssertEqual(again, .nothingPending, "no duplicates")
        XCTAssertEqual(subscriptions.enableCalls.count, 1)
        XCTAssertEqual(appStore.enabledAppIds, ["100"])
        XCTAssertEqual(revenue.enabledAppIds, ["100"])
        XCTAssertEqual(playRevenue.enabledAccounts, [contosoPlay.id])
        XCTAssertEqual(playRevenue.lastCategories, [.refund: false], "unknown categories are ignored")
        XCTAssertEqual(playRevenue.lastApps.map(\.packageName), ["com.contoso.app"])
    }

    func testTheDeviceStatusDecidesWhenTheReportIsNotAvailable() async throws {
        identity.identity = .fixture
        try await seedAccountsAndApps()
        entitlement.outcome = .skipped
        relay.identity = .fixture
        relay.status = PushRelayDeviceStatus(ownerId: "owner-1", deviceId: "device-1", environment: .sandbox,
                                             canPush: false, hasPushToStartToken: false)
        await sut.save(storeHooksPending())

        let outcome1 = await sut.reconnect()
        XCTAssertEqual(outcome1, .waitingForSubscription)

        relay.statusError = .offline
        let outcome2 = await sut.reconnect()
        XCTAssertEqual(outcome2, .waitingForService)
        XCTAssertTrue(appStore.enabledAppIds.isEmpty)
    }

    func testAnAppNotStoredYetWaitsForTheFirstSync() async throws {
        identity.identity = .fixture
        try await storage.save(northwind, id: northwind.id)
        await sut.save(BackupPendingPush(alertCategories: nil, watchedRepositories: [],
                                         appStoreApps: [BackupPushAppDTO(accountId: northwind.id, appId: "100")],
                                         appStoreRevenueApps: [BackupPushAppDTO(accountId: northwind.id, appId: "100")]))

        let outcome3 = await sut.reconnect()
        XCTAssertEqual(outcome3, .reconnected(remaining: 2))
        XCTAssertTrue(appStore.enabledAppIds.isEmpty)

        // The account's first sync stored the app.
        try await storage.save(AppModel.ascFixture(id: "100", accountId: northwind.id), id: "app-100")
        let outcome4 = await sut.reconnect()
        XCTAssertEqual(outcome4, .reconnected(remaining: 0))
        XCTAssertEqual(appStore.enabledAppIds, ["100"])
        XCTAssertEqual(revenue.enabledAppIds, ["100"])
    }

    func testAFailingStoreHookKeepsWaitingTheOthersGo() async throws {
        identity.identity = .fixture
        try await seedAccountsAndApps()
        appStore.enableError = .missingCredentials
        await sut.save(storeHooksPending())

        let outcome = await sut.reconnect()

        XCTAssertEqual(outcome, .reconnected(remaining: 1))
        let stored = try await pending()
        XCTAssertEqual(stored?.appStoreApps, [BackupPushAppDTO(accountId: northwind.id, appId: "100")])
        XCTAssertTrue(stored?.appStoreRevenueApps.isEmpty ?? false)
        XCTAssertTrue(stored?.googlePlayRevenue.isEmpty ?? false)
    }

    func testAccountsNotCreatedWithTheirOwnKeyAreSkippedAndDropped() async throws {
        identity.identity = .fixture
        try await storage.save(shared, id: shared.id)
        try await storage.save(AppModel.ascFixture(id: "100", accountId: shared.id), id: "app-100")
        await sut.save(BackupPendingPush(alertCategories: nil, watchedRepositories: [],
                                         appStoreApps: [BackupPushAppDTO(accountId: shared.id, appId: "100")],
                                         appStoreRevenueApps: [BackupPushAppDTO(accountId: shared.id, appId: "100")]))

        let outcome = await sut.reconnect()

        XCTAssertEqual(outcome, .reconnected(remaining: 0))
        XCTAssertTrue(appStore.enabledAppIds.isEmpty)
        XCTAssertTrue(revenue.enabledAppIds.isEmpty)
        let stored = try await pending()
        XCTAssertNil(stored)
    }

    func testAnAppAlreadyOnIsNotCreatedAgain() async throws {
        identity.identity = .fixture
        try await seedAccountsAndApps()
        appStore.items = [AppStoreHookEntry.fixture(accountId: northwind.id, appId: "100")]
        await sut.save(BackupPendingPush(alertCategories: nil, watchedRepositories: [],
                                         appStoreApps: [BackupPushAppDTO(accountId: northwind.id, appId: "100")]))

        let outcome5 = await sut.reconnect()
        XCTAssertEqual(outcome5, .reconnected(remaining: 0))
        XCTAssertTrue(appStore.enabledAppIds.isEmpty)
    }

    func testConcurrentRunsShareOneRun() async throws {
        identity.identity = .fixture
        try await seedAccountsAndApps()
        await sut.save(storeHooksPending())

        async let first = sut.reconnect()
        async let second = sut.reconnect()
        let outcomes = await [first, second]

        XCTAssertEqual(outcomes, [.reconnected(remaining: 0), .reconnected(remaining: 0)])
        XCTAssertEqual(appStore.enabledAppIds, ["100"], "created once")
    }

    func testACallDuringARunRunsAgainForWhatCameMeanwhile() async throws {
        identity.identity = .fixture
        try await seedAccountsAndApps()
        try await storage.save(AppModel.ascFixture(id: "200", accountId: northwind.id), id: "app-200")
        await sut.save(BackupPendingPush(alertCategories: nil, watchedRepositories: [],
                                         appStoreApps: [BackupPushAppDTO(accountId: northwind.id, appId: "100")]))

        async let first = sut.reconnect()
        // Queued while the first run is on.
        await sut.save(BackupPendingPush(alertCategories: nil, watchedRepositories: [],
                                         appStoreApps: [BackupPushAppDTO(accountId: northwind.id, appId: "200")]))
        async let second = sut.reconnect()
        _ = await [first, second]

        XCTAssertEqual(Set(appStore.enabledAppIds), ["100", "200"])
        let stored = try await pending()
        XCTAssertNil(stored)
    }

    func testSavesMergeStoreHooksWithoutDuplicates() async throws {
        await sut.save(storeHooksPending())
        await sut.save(storeHooksPending())
        let stored = try await pending()
        XCTAssertEqual(stored, storeHooksPending())
    }

    // MARK: - Triggers

    func testTriggersRunAReconnect() async throws {
        identity.identity = .fixture
        try await seedAccountsAndApps()
        let center = NotificationCenter()
        let syncing = PassthroughSubject<Bool, Never>()
        sut.startObservingTriggers(center: center, syncing: syncing.eraseToAnyPublisher())

        for name in [Notification.Name.notificationPermissionGranted, .pushRelayDeviceRegistered, .pushRelayDeviceReRegistered,
                     .pushEntitlementActivated] {
            await sut.save(BackupPendingPush(alertCategories: nil, watchedRepositories: [],
                                             appStoreApps: [BackupPushAppDTO(accountId: northwind.id, appId: name.rawValue)]))
            try await storage.save(AppModel.ascFixture(id: name.rawValue, accountId: northwind.id), id: "app-\(name.rawValue)")
            center.post(name: name, object: nil)
            try await waitUntil { !self.appStore.enabledAppIds.contains(name.rawValue) }
        }

        await sut.save(BackupPendingPush(alertCategories: nil, watchedRepositories: [],
                                         appStoreApps: [BackupPushAppDTO(accountId: northwind.id, appId: "after-sync")]))
        try await storage.save(AppModel.ascFixture(id: "after-sync", accountId: northwind.id), id: "app-after-sync")
        syncing.send(false)
        syncing.send(true)
        syncing.send(false)
        try await waitUntil { !self.appStore.enabledAppIds.contains("after-sync") }
    }

    private func waitUntil(_ condition: @escaping () -> Bool) async throws {
        for _ in 0..<100 where condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(condition(), "timed out")
    }
}

// MARK: - Doubles

@MainActor
final class RecordingAppStoreRevenueService: AppStoreRevenueAlertManaging {
    var items: [AppStoreRevenueHookEntry] = []
    var enableError: Error?
    private(set) var enabledAppIds: [String] = []

    func entries() async -> [AppStoreRevenueHookEntry] { items }
    func enable(app: AppModel, account: AccountModel) async throws -> AppStoreRevenueEnableOutcome {
        enabledAppIds.append(app.id)
        if let enableError { throw enableError }
        let entry = AppStoreRevenueHookEntry(hookId: "rev-\(app.id)", accountId: account.id, appId: app.id, appName: app.name,
                                             url: "https://hooks.relay.invalid/rev", enabledAt: Date(timeIntervalSince1970: 1_800_000_000))
        items.append(entry)
        return .enabled(entry)
    }
    func disable(_ entry: AppStoreRevenueHookEntry, account: AccountModel?) async throws {}
    func reconcile(_ entry: AppStoreRevenueHookEntry, account: AccountModel) async -> AppStoreRevenueReconcileOutcome { .unknown }
    func removeAll(of account: AccountModel) async {}
}

@MainActor
final class RecordingPlayRevenueService: GooglePlayRevenueAlertManaging {
    var items: [GooglePlayRevenueHookEntry] = []
    private(set) var enabledAccounts: [String] = []
    private(set) var lastApps: [GooglePlayRevenueHookApp] = []
    private(set) var lastCategories: [GooglePlayRevenueCategory: Bool] = [:]

    func entries() async -> [GooglePlayRevenueHookEntry] { items }
    func enable(account: AccountModel, apps: [GooglePlayRevenueHookApp],
                categories: [GooglePlayRevenueCategory: Bool]) async throws -> GooglePlayRevenueHookEntry {
        enabledAccounts.append(account.id)
        lastApps = apps
        lastCategories = categories
        let entry = GooglePlayRevenueHookEntry(hookId: "play-\(account.id)", accountId: account.id, projectId: "p", subscriptionId: "s",
                                               apps: apps, categories: [:], enabledAt: Date(timeIntervalSince1970: 1_800_000_000),
                                               testReceived: false, lastTestAt: nil)
        items.append(entry)
        return entry
    }
    func disable(_ entry: GooglePlayRevenueHookEntry, account: AccountModel?) async throws {}
    func updateCategories(_ changes: [GooglePlayRevenueCategory: Bool],
                          of entry: GooglePlayRevenueHookEntry) async throws -> GooglePlayRevenueHookEntry { entry }
    func waitForTest(_ entry: GooglePlayRevenueHookEntry) async -> GooglePlayRevenueTestOutcome { .timedOut }
    func removeAll(of account: AccountModel) async -> PushHookRemovalReport { PushHookRemovalReport(total: 0) }
}
