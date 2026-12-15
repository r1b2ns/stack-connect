import XCTest
import StackProtocols
@testable import StackConnect

/// "Choose what sends alerts": the profile's defaults (NotificationsByProfile),
/// the tasks and the summary (prototype `tasks()` / `summary()`), and the
/// live setup over the push services.
@MainActor
final class PushOnboardingSetupTests: XCTestCase {

    private let both = FakePushAlertsSetup.catalog(connected: .both)

    // MARK: Defaults per profile

    func testEachProfileStartsWithItsAlertsOn() {
        let firstRepo = both.repositories[0].id
        let firstApp = both.apps[0].id

        let developer = PushSetupSelection.defaults(for: .developer, items: both)
        XCTAssertEqual(developer.repositoryIds, [firstRepo], "Only the first repository: the prototype's r1")
        XCTAssertEqual(developer.appIds, [firstApp])
        XCTAssertTrue(developer.revenueKinds.isEmpty)
        XCTAssertEqual(developer.runsScope, .mine)

        let support = PushSetupSelection.defaults(for: .support, items: both)
        XCTAssertTrue(support.repositoryIds.isEmpty)
        XCTAssertTrue(support.appIds.isEmpty, "Suggested (○), not on")
        XCTAssertTrue(support.revenueKinds.isEmpty)

        let marketing = PushSetupSelection.defaults(for: .marketing, items: both)
        XCTAssertTrue(marketing.repositoryIds.isEmpty)
        XCTAssertEqual(marketing.appIds, [firstApp], "Its revenue alerts need the app on")
        XCTAssertEqual(marketing.revenueKinds, [.newSubscriptions, .refunds, .cancellations])

        let manager = PushSetupSelection.defaults(for: .manager, items: both)
        XCTAssertTrue(manager.repositoryIds.isEmpty)
        XCTAssertEqual(manager.appIds, [firstApp])
        XCTAssertTrue(manager.revenueKinds.isEmpty)

        let admin = PushSetupSelection.defaults(for: .admin, items: both)
        XCTAssertTrue(admin.repositoryIds.isEmpty)
        XCTAssertEqual(admin.appIds, [firstApp])
        XCTAssertEqual(admin.revenueKinds, [.newSubscriptions, .refunds, .billingProblems])
    }

    func testOtherFollowsWhatItConnected() {
        let code = PushSetupSelection.defaults(for: .other, items: FakePushAlertsSetup.catalog(connected: .code))
        XCTAssertEqual(code.repositoryIds.count, 1)
        XCTAssertTrue(code.appIds.isEmpty)

        let stores = PushSetupSelection.defaults(for: .other, items: FakePushAlertsSetup.catalog(connected: .stores))
        XCTAssertTrue(stores.repositoryIds.isEmpty)
        XCTAssertEqual(stores.appIds.count, 1)

        let all = PushSetupSelection.defaults(for: .other, items: both)
        XCTAssertEqual(all.repositoryIds.count, 1)
        XCTAssertEqual(all.appIds.count, 1)
        XCTAssertTrue(all.revenueKinds.isEmpty)
    }

    func testNoRevenueKindsWithoutAnAppThatCanHaveThem() {
        var items = both
        items.apps = items.apps.map { PushSetupApp(id: $0.id, accountId: $0.accountId, accountName: $0.accountName, name: $0.name, supportsRevenue: false) }
        XCTAssertNil(items.revenueApp)
        XCTAssertTrue(PushSetupSelection.defaults(for: .marketing, items: items).revenueKinds.isEmpty)
    }

    // MARK: Tasks and summary

    func testTasksFollowTheSelection() {
        var selection = PushSetupSelection.defaults(for: .developer, items: both)
        selection.runsScope = .all
        selection.revenueKinds = [.refunds]

        let tasks = PushSetupPlan.tasks(items: both, selection: selection)

        XCTAssertEqual(tasks, [
            .registerDevice,
            .repository(both.repositories[0], scope: .all),
            .appStoreAlerts(both.apps[0]),
            .revenueAlerts(both.apps[0], kinds: [.refunds])
        ])
        XCTAssertEqual(tasks.map(\.kind), ["device", "repo", "app", "revenue"])
    }

    /// Regression: revenue alerts used to run with their app turned off.
    func testRevenueAlertsNeedTheirAppOn() throws {
        let revenueApp = try XCTUnwrap(both.revenueApp)
        var selection = PushSetupSelection(revenueKinds: [.newSubscriptions, .refunds])

        XCTAssertEqual(PushSetupPlan.tasks(items: both, selection: selection), [.registerDevice],
                       "Revenue kinds on but the app off: nothing to turn on")

        selection.appIds = [revenueApp.id]
        XCTAssertEqual(PushSetupPlan.tasks(items: both, selection: selection), [
            .registerDevice,
            .appStoreAlerts(revenueApp),
            .revenueAlerts(revenueApp, kinds: [.newSubscriptions, .refunds])
        ])
        XCTAssertEqual(PushSetupPlan.itemCount(items: both, selection: selection), 1)

        selection.revenueKinds = []
        XCTAssertEqual(PushSetupPlan.tasks(items: both, selection: selection).map(\.kind), ["device", "app"],
                       "The app on without revenue kinds: no revenue task")
    }

    func testRevenueBelongsToTheAppInItsHeaderNotToAnotherApp() throws {
        let revenueApp = try XCTUnwrap(both.revenueApp)
        let otherApps = both.apps.filter { $0.id != revenueApp.id }
        XCTAssertFalse(otherApps.isEmpty)
        let selection = PushSetupSelection(appIds: Set(otherApps.map(\.id)), revenueKinds: [.refunds])

        XCTAssertFalse(PushSetupPlan.tasks(items: both, selection: selection).contains { $0.kind == "revenue" })
    }

    func testNothingSelectedStillRegistersTheIPhone() {
        XCTAssertEqual(PushSetupPlan.tasks(items: both, selection: PushSetupSelection()), [.registerDevice])
        XCTAssertEqual(PushSetupPlan.itemCount(items: both, selection: PushSetupSelection()), 0)
    }

    func testItemsCountRepositoriesAndAppsOnce() {
        var selection = PushSetupSelection(repositoryIds: Set(both.repositories.map(\.id)), appIds: [both.apps[0].id])
        XCTAssertEqual(PushSetupPlan.itemCount(items: both, selection: selection), 4)

        selection.revenueKinds = [.newSubscriptions]
        XCTAssertEqual(PushSetupPlan.appCount(items: both, selection: selection), 1, "The revenue app is already on")

        selection.appIds = []
        XCTAssertEqual(PushSetupPlan.appCount(items: both, selection: selection), 0, "Revenue alerts never add an item")
        XCTAssertEqual(PushSetupPlan.repositoryCount(items: both, selection: selection), 3)
    }

    func testTheSummaryNamesWhatSendsAlerts() {
        XCTAssertFalse(PushSetupPlan.summary(repositories: 0, apps: 0).isEmpty)
        XCTAssertNotEqual(PushSetupPlan.summary(repositories: 0, apps: 0), PushSetupPlan.summary(repositories: 1, apps: 0))
        XCTAssertNotEqual(PushSetupPlan.summary(repositories: 1, apps: 0), PushSetupPlan.summary(repositories: 0, apps: 1))
        XCTAssertNotEqual(PushSetupPlan.summary(repositories: 1, apps: 0), PushSetupPlan.summary(repositories: 2, apps: 0))
        XCTAssertNotEqual(PushSetupPlan.summary(repositories: 1, apps: 1), PushSetupPlan.summary(repositories: 1, apps: 0))
        XCTAssertTrue(PushSetupPlan.summary(repositories: 1, apps: 1).contains("1"))
    }

    func testRevenueKindsMapToThePushServicesTwoCategories() {
        XCTAssertEqual(PushRevenueAlertKind.categories(for: []), [.revenue: false, .revenueRenewals: false])
        XCTAssertEqual(PushRevenueAlertKind.categories(for: [.renewals]), [.revenue: false, .revenueRenewals: true])
        XCTAssertEqual(PushRevenueAlertKind.categories(for: [.refunds, .billingProblems]), [.revenue: true, .revenueRenewals: false])
        XCTAssertEqual(PushRevenueAlertKind.categories(for: Set(PushRevenueAlertKind.allCases)), [.revenue: true, .revenueRenewals: true])
    }

    // MARK: Live: items

    private let asc = AccountModel(id: "asc", name: "iCPlay", providerType: .apple)
    private let appleId = AccountModel(id: "appleid", name: "Personal", providerType: .apple, authMethod: .appleIdSignIn)
    private let github = AccountModel(id: "gh", name: "acme-mobile", providerType: .github)
    private let play = AccountModel(id: "play", name: "Play", providerType: .googlePlay)

    private func repository(_ path: String, active: TimeInterval) -> CodeRepository {
        CodeRepository(host: .github, externalId: path, fullPath: path, name: String(path.split(separator: "/").last ?? ""),
                       defaultBranch: "main", webURL: nil, visibility: .private,
                       lastActivityAt: Date(timeIntervalSince1970: active), summary: nil)
    }

    private func inventory() -> StackProjectInventory {
        var inventory = StackProjectInventory()
        inventory.accounts = [asc, appleId, github, play]
        inventory.hasReadAccounts = true
        inventory.appStoreApps = [
            "asc": [AppModel(id: "1", name: "Checkout", bundleId: "c", accountId: "asc", lastModifiedDate: Date(timeIntervalSince1970: 100)),
                    AppModel(id: "2", name: "Loyalty", bundleId: "l", accountId: "asc", lastModifiedDate: Date(timeIntervalSince1970: 300)),
                    AppModel(id: "3", name: "Old", bundleId: "o", accountId: "asc", lastModifiedDate: Date(timeIntervalSince1970: 900), isArchived: true)],
            "appleid": [AppModel(id: "9", name: "Side", bundleId: "s", accountId: "appleid", lastModifiedDate: Date(timeIntervalSince1970: 200))]
        ]
        inventory.repositories = ["gh": [repository("acme/checkout-ios", active: 10), repository("acme/loyalty-android", active: 40),
                                         repository("acme/platform-api", active: 30), repository("acme/docs", active: 20)]]
        inventory.googlePlayApps = ["play": [GooglePlayAppItem(id: "p", packageName: "com.acme.checkout", title: "Checkout Android", isManuallyAdded: false)]]
        return inventory
    }

    func testTheProjectsItemsAreOfferedInItsOrder() {
        let project = PushOnboardingProject(name: "Checkout", items: [
            .appStoreApp(accountId: "asc", appId: "1"),
            .repository(accountId: "gh", host: .github, path: "ACME/Checkout-iOS"),
            .googlePlayApp(accountId: "play", packageName: "com.acme.checkout"),
            .firebaseProject(accountId: "fb", projectId: "x"),
            .appStoreApp(accountId: "appleid", appId: "9"),
            .repository(accountId: "gone", host: .github, path: "x/y")
        ])

        let result = LivePushAlertsSetup.items(from: inventory(), project: project)

        XCTAssertEqual(result.items.projectName, "Checkout")
        XCTAssertEqual(result.items.repositories.map(\.fullPath), ["acme/checkout-ios"], "Matched case-insensitively")
        XCTAssertEqual(result.items.apps.map(\.name), ["Checkout", "Side"])
        XCTAssertEqual(result.items.apps.map(\.supportsRevenue), [true, false], "An Apple ID account can't have revenue alerts")
        XCTAssertEqual(result.items.revenueApp?.name, "Checkout")
        XCTAssertEqual(result.items.googlePlayApps, ["Checkout Android"])
        XCTAssertEqual(result.repositories.count, 1)
        XCTAssertEqual(result.apps.count, 2)
    }

    func testWithoutAProjectTheMostRecentItemsAreOffered() {
        let result = LivePushAlertsSetup.items(from: inventory(), project: nil)

        XCTAssertNil(result.items.projectName)
        XCTAssertEqual(result.items.repositories.map(\.fullPath), ["acme/loyalty-android", "acme/platform-api", "acme/docs"])
        XCTAssertEqual(result.items.apps.map(\.name), ["Loyalty", "Side"], "Most recently changed, archived apps left out")
        XCTAssertEqual(result.items.googlePlayApps, ["Checkout Android"])
        XCTAssertEqual(result.items.repositories.first?.accountName, "acme-mobile")
    }

    // MARK: Live: tasks

    private func makeLive(relay: MockPushRelayClient = MockPushRelayClient(),
                          repositories: MockCIPushSubscriptionService = MockCIPushSubscriptionService(),
                          appStorePush: MockAppStorePushService = MockAppStorePushService(),
                          revenue: StubPushRevenueService = StubPushRevenueService()) async -> (LivePushAlertsSetup, PushSetupItems) {
        let project = PushOnboardingProject(name: "Checkout", items: [
            .repository(accountId: "gh", host: .github, path: "acme/checkout-ios"),
            .appStoreApp(accountId: "asc", appId: "1")
        ])
        let setup = LivePushAlertsSetup(storage: MockPersistentStorable(), inventoryLoader: StubStackProjectInventoryLoader(inventory()),
                                        relay: relay, repositories: repositories, appStorePush: appStorePush, revenue: revenue)
        let items = await setup.items(for: PushOnboardingContext(profile: .developer, connected: .both, project: project))
        return (setup, items)
    }

    func testTheLiveSetupUsesThePushServices() async throws {
        let relay = MockPushRelayClient()
        let repositories = MockCIPushSubscriptionService()
        let appStorePush = MockAppStorePushService()
        let revenue = StubPushRevenueService()
        let (setup, items) = await makeLive(relay: relay, repositories: repositories, appStorePush: appStorePush, revenue: revenue)

        try await setup.perform(.registerDevice)
        try await setup.perform(.repository(items.repositories[0], scope: .all))
        try await setup.perform(.appStoreAlerts(items.apps[0]))
        try await setup.perform(.revenueAlerts(items.apps[0], kinds: [.newSubscriptions, .renewals]))

        XCTAssertEqual(relay.registerCalls, 1)
        XCTAssertEqual(repositories.enableCalls.map(\.repositoryId), ["github:acme/checkout-ios"])
        XCTAssertEqual(repositories.enableCalls.map(\.scope), [.all])
        XCTAssertEqual(appStorePush.enabledAppIds, ["1"])
        XCTAssertEqual(revenue.enabledAppIds, ["1"])
        XCTAssertEqual(relay.preferenceChanges, [[.revenue: true, .revenueRenewals: true]])
        XCTAssertEqual(appStorePush.appliedPreferences.count, 1, "The saved categories are stored and applied")
    }

    func testLiveFailuresCarryTheServicesMessages() async {
        let appStorePush = MockAppStorePushService()
        appStorePush.enableError = .apiKeyRequired
        let revenue = StubPushRevenueService()
        revenue.outcome = .urlInUse
        let relay = MockPushRelayClient()
        relay.registerError = .offline
        let (setup, items) = await makeLive(relay: relay, appStorePush: appStorePush, revenue: revenue)

        await assertFailure(PushSetupFailure(message: AppStorePushError.apiKeyRequired.message)) {
            try await setup.perform(.appStoreAlerts(items.apps[0]))
        }
        await assertFailure(PushSetupFailure(message: PushOnboardingCopy.revenueURLInUse)) {
            try await setup.perform(.revenueAlerts(items.apps[0], kinds: [.refunds]))
        }
        XCTAssertTrue(relay.preferenceChanges.isEmpty, "Categories untouched when nothing was turned on")
        await assertFailure(.generic) { try await setup.perform(.registerDevice) }
    }

    func testAnItemTheSetupNeverReadFailsGenerically() async {
        let (setup, _) = await makeLive()
        let stranger = PushSetupApp(id: "x|y", accountId: "x", accountName: "X", name: "Y", supportsRevenue: true)
        await assertFailure(.generic) { try await setup.perform(.appStoreAlerts(stranger)) }
    }

    private func assertFailure(_ expected: PushSetupFailure, file: StaticString = #filePath, line: UInt = #line,
                               _ body: () async throws -> Void) async {
        do {
            try await body()
            XCTFail("Expected a failure", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? PushSetupFailure, expected, file: file, line: line)
        }
    }
}

/// Revenue alerts turned on, or the app's URL already in use.
@MainActor
final class StubPushRevenueService: AppStoreRevenueAlertManaging {
    var outcome: AppStoreRevenueEnableOutcome?
    private(set) var enabledAppIds: [String] = []

    func entries() async -> [AppStoreRevenueHookEntry] { [] }
    func enable(app: AppModel, account: AccountModel) async throws -> AppStoreRevenueEnableOutcome {
        enabledAppIds.append(app.id)
        return outcome ?? .enabled(AppStoreRevenueHookEntry.fixture(accountId: account.id, appId: app.id))
    }
    func disable(_ entry: AppStoreRevenueHookEntry, account: AccountModel?) async throws {}
    func reconcile(_ entry: AppStoreRevenueHookEntry, account: AccountModel) async -> AppStoreRevenueReconcileOutcome { .unknown }
    func removeAll(of account: AccountModel) async {}
}
