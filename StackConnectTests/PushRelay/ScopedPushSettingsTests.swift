import XCTest
@testable import StackConnect

// MARK: - Scope

/// `PushSettingsItemScope`, `ScopedPushSettingsDestination` and
/// `ProjectPushSettingsScope`: what Edit Project, Repository Settings and an
/// app detail's "Push" open.
final class PushSettingsItemScopeTests: XCTestCase {

    func testAProjectWithMixedItemsListsOneRowPerProviderInSettingsOrder() {
        let items: [StackProjectItem] = [
            .repository(accountId: "gh", host: .github, path: "octo/backend"),
            .firebaseProject(accountId: "fb", projectId: "contoso-prod"),
            .googlePlayApp(accountId: "play", packageName: "com.contoso.android"),
            .appStoreApp(accountId: "asc", appId: "1001"),
            .repository(accountId: "az", host: .azureDevOps, path: "contoso/Mobile/contoso-ios"),
            .appStoreApp(accountId: "asc2", appId: "2002")
        ]

        let scope = ProjectPushSettingsScope(projectName: "Contoso", items: items)

        XCTAssertEqual(scope.destinations.map(\.provider), [.appStoreConnect, .googlePlay, .codeHost(.github), .codeHost(.azureDevOps)])
        XCTAssertEqual(scope.unavailableItemCount, 1, "The Firebase project is counted, never listed")
        XCTAssertTrue(scope.hasPushItems)
        let appStore = scope.destinations[0].scope
        XCTAssertEqual(appStore.accountIds, ["asc", "asc2"])
        XCTAssertTrue(appStore.contains(accountId: "asc", key: "1001"))
        XCTAssertTrue(appStore.contains(accountId: "asc2", key: "2002"))
        XCTAssertFalse(appStore.contains(accountId: "asc", key: "2002"), "An item belongs to its own account only")
        XCTAssertEqual(appStore.itemCount, 2)
        XCTAssertTrue(scope.destinations[2].scope.contains(accountId: "gh", key: "Octo/Backend"), "Repository paths ignore case")
        XCTAssertFalse(scope.destinations[2].scope.contains(accountId: "gh", key: "octo/other"))
    }

    func testAProjectWithOnlyFirebaseHasNothingToTurnOn() {
        let scope = ProjectPushSettingsScope(projectName: "Analytics", items: [.firebaseProject(accountId: "fb", projectId: "p")])

        XCTAssertTrue(scope.destinations.isEmpty)
        XCTAssertFalse(scope.hasPushItems)
        XCTAssertEqual(scope.unavailableItemCount, 1)
    }

    func testARepositoryScopesToThatRepositoryOnly() {
        let destination = ScopedPushSettingsDestination.repository(StackProjectFixtures.githubRepository, accountId: "gh")

        XCTAssertEqual(destination.provider, .codeHost(.github))
        XCTAssertEqual(destination.scope.itemsByAccount, ["gh": ["octo/backend"]])
        XCTAssertEqual(destination.scope.title, "backend")
    }

    func testAnAppScopesToThatAppOnly() {
        let appStore = ScopedPushSettingsDestination.appStoreApp(id: "1001", name: "Contoso", accountId: "asc")
        let play = ScopedPushSettingsDestination.googlePlayApp(packageName: "com.contoso.android", name: "Contoso Android", accountId: "play")

        XCTAssertEqual(appStore.provider, .appStoreConnect)
        XCTAssertEqual(appStore.scope.itemsByAccount, ["asc": ["1001"]])
        XCTAssertEqual(play.provider, .googlePlay)
        XCTAssertEqual(play.scope.itemsByAccount, ["play": ["com.contoso.android"]])
        XCTAssertEqual(play.scope.title, "Contoso Android")
    }

    func testAStoreAppMapsToItsStoreAndFirebaseHasNone() {
        let ios = StoreApp(id: "asc.1001", origin: RecordOrigin(accountId: "asc", provider: .apple, externalId: "1001"),
                           name: "Contoso", identifier: "com.contoso.app", platforms: [], details: nil)
        let android = StoreApp(id: "play.com.contoso.android",
                               origin: RecordOrigin(accountId: "play", provider: .googlePlay, externalId: "com.contoso.android"),
                               name: "Contoso Android", identifier: "com.contoso.android", platforms: [.android], details: nil)

        XCTAssertEqual(ScopedPushSettingsDestination.storeApp(ios),
                       .appStoreApp(id: "1001", name: "Contoso", accountId: "asc"))
        XCTAssertEqual(ScopedPushSettingsDestination.storeApp(android),
                       .googlePlayApp(packageName: "com.contoso.android", name: "Contoso Android", accountId: "play"))
    }

    func testAccountsAreLimitedToTheScopesAccounts() {
        let accounts = [StackProjectFixtures.appStore, StackProjectFixtures.github, StackProjectFixtures.azure]
        let scope = PushSettingsItemScope(itemsByAccount: ["gh": ["octo/backend"]])

        XCTAssertEqual(accounts.scoped(toItems: scope).map(\.id), ["gh"])
        XCTAssertEqual(accounts.scoped(toItems: nil).map(\.id), ["asc", "gh", "az"], "No scope: every account")
    }
}

// MARK: - Provider screens

/// The provider screens opened with an item scope list only those items.
@MainActor
final class ScopedPushSettingsViewModelTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var relay: MockPushRelayClient!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        relay = MockPushRelayClient()
    }

    override func tearDown() async throws {
        storage = nil
        relay = nil
        try await super.tearDown()
    }

    // MARK: Code host

    private func saveRepositories(_ account: AccountModel, paths: [String]) async throws {
        try await storage.save(account, id: account.id)
        let repositories = paths.enumerated().map { CodeHostFixtures.repository(.github, path: $1, id: "\(account.id).\($0)") }
        try await storage.save(CodeRepositoryListCache(accountId: account.id, repositories: repositories, fetchedAt: Date()),
                               id: CodeRepositoryListCache.storageId(accountId: account.id))
    }

    private func makeCodeHostViewModel(itemScope: PushSettingsItemScope?) -> PushSettingsViewModel {
        let service = MockCIPushSubscriptionService()
        service.relay = relay
        return PushSettingsViewModel(storage: storage, keychain: MockKeyStorable(), service: service, relay: relay,
                                     providers: MockCodeHostProviderFactory(provider: MockCodeHostProvider(host: .github)),
                                     analytics: MockAnalyticsTracker(), areActivitiesEnabled: { true },
                                     notificationAuthorization: StubNotificationAuthorizationCenter(status: .authorized),
                                     showsOwnerId: false, itemScope: itemScope)
    }

    func testARepositoryScopeListsThatRepositoryAlone() async throws {
        let octo = AccountModel(id: "gh.1", name: "Octo", providerType: .github, authMethod: .accessToken)
        let acme = AccountModel(id: "gh.2", name: "Acme", providerType: .github, authMethod: .accessToken)
        try await saveRepositories(octo, paths: ["octo/app", "octo/web"])
        try await saveRepositories(acme, paths: ["acme/api"])
        let repository = CodeHostFixtures.repository(.github, path: "octo/web", id: "x")
        let sut = makeCodeHostViewModel(itemScope: ScopedPushSettingsDestination.repository(repository, accountId: octo.id).scope)

        await sut.load()

        XCTAssertEqual(sut.uiState.accounts.map(\.id), [octo.id], "No other account")
        XCTAssertEqual(sut.uiState.accounts.first?.repositories.map(\.repository.fullPath), ["octo/web"])
        XCTAssertEqual(sut.uiState.title, repository.name)
        XCTAssertTrue(sut.uiState.isScoped)
        XCTAssertFalse(sut.uiState.showsEmptyState)
        XCTAssertFalse(sut.uiState.showsSearch, "An item's screen has no search")
    }

    func testAProjectScopeListsItsRepositoriesAcrossAccounts() async throws {
        let octo = AccountModel(id: "gh.1", name: "Octo", providerType: .github, authMethod: .accessToken)
        let acme = AccountModel(id: "gh.2", name: "Acme", providerType: .github, authMethod: .accessToken)
        try await saveRepositories(octo, paths: ["octo/app", "octo/web"])
        try await saveRepositories(acme, paths: ["acme/api", "acme/site"])
        let scope = PushSettingsItemScope(itemsByAccount: [octo.id: ["octo/app"], acme.id: ["ACME/site"]])
        let sut = makeCodeHostViewModel(itemScope: scope)

        await sut.load()

        XCTAssertEqual(sut.uiState.accounts.map(\.id), [acme.id, octo.id], "By name")
        XCTAssertEqual(sut.uiState.accounts.flatMap { $0.repositories.map(\.repository.fullPath) }, ["acme/site", "octo/app"])
    }

    func testWithoutAScopeEveryRepositoryShows() async throws {
        let octo = AccountModel(id: "gh.1", name: "Octo", providerType: .github, authMethod: .accessToken)
        try await saveRepositories(octo, paths: ["octo/app", "octo/web"])
        let sut = makeCodeHostViewModel(itemScope: nil)

        await sut.load()

        XCTAssertEqual(sut.uiState.accounts.first?.repositories.count, 2)
        XCTAssertFalse(sut.uiState.isScoped)
        XCTAssertEqual(sut.uiState.title, CodeHostKind.github.displayName)
    }

    // MARK: App Store Connect

    func testAnAppScopeListsThatAppAloneEvenWhenHidden() async throws {
        let northwind = AccountModel(name: "Northwind", providerType: .apple)
        let zephyr = AccountModel(name: "Zephyr", providerType: .apple)
        for account in [northwind, zephyr] {
            try await storage.save(account, id: account.id)
        }
        let hidden = AppModel(id: "beta", name: "Beta", bundleId: "com.beta", accountId: northwind.id, isArchived: true)
        for app in [AppModel.ascFixture(id: "alpha", name: "Alpha", accountId: northwind.id), hidden,
                    AppModel.ascFixture(id: "gamma", name: "Gamma", accountId: zephyr.id)] {
            try await storage.save(app, id: "\(app.accountId).\(app.id)")
        }
        let service = MockAppStorePushService()
        service.relay = relay
        service.items = [.fixture(hookId: "h-a", accountId: northwind.id, appId: "alpha")]
        let sut = AppStorePushSettingsViewModel(storage: storage, service: service, relay: relay, analytics: MockAnalyticsTracker(),
                                                areActivitiesEnabled: { true },
                                                notificationAuthorization: StubNotificationAuthorizationCenter(status: .authorized),
                                                showsOwnerId: false,
                                                itemScope: ScopedPushSettingsDestination.appStoreApp(id: "beta", name: "Beta",
                                                                                                     accountId: northwind.id).scope)

        await sut.load()

        XCTAssertEqual(sut.uiState.accounts.map(\.id), [northwind.id])
        XCTAssertEqual(sut.uiState.accounts.first?.apps.map(\.id), ["beta"],
                       "Only the app: not another app turned on, not another account, hidden or not")
        XCTAssertEqual(sut.uiState.title, "Beta")
        XCTAssertFalse(sut.uiState.showsSearch)
    }

    // MARK: Google Play

    func testAGooglePlayAppScopeShowsItsAccountAlone() async throws {
        let acme = AccountModel(name: "Acme Play", providerType: .googlePlay)
        let beacon = AccountModel(name: "Beacon Play", providerType: .googlePlay)
        for account in [acme, beacon] {
            try await storage.save(account, id: account.id)
        }
        try await storage.save([GooglePlayAppItem(id: "1", packageName: "com.acme.trail", title: "Trailhead", isManuallyAdded: false),
                                GooglePlayAppItem(id: "2", packageName: "com.acme.map", title: "Map", isManuallyAdded: false)],
                               id: GooglePlayAppItem.cacheKey(accountId: acme.id))
        let keychain = MockKeyStorable()
        let service = GooglePlayRevenueAlertService(relay: relay, pubSub: StubPubSubSessionFactory(client: MockPubSubClient()),
                                                    store: InMemoryGooglePlayRevenueHookStore(), alerts: MockAlertTokenRefresher(),
                                                    keychain: keychain, sleep: { _ in }, pollInterval: .seconds(3), pollTimeout: .seconds(6))
        let sut = GooglePlayPushSettingsViewModel(storage: storage, service: service, relay: relay, keychain: keychain,
                                                  analytics: MockAnalyticsTracker(),
                                                  notificationAuthorization: StubNotificationAuthorizationCenter(status: .authorized),
                                                  showsOwnerId: false,
                                                  itemScope: ScopedPushSettingsDestination.googlePlayApp(packageName: "com.acme.trail",
                                                                                                         name: "Trailhead",
                                                                                                         accountId: acme.id).scope)

        await sut.load()

        XCTAssertEqual(sut.uiState.accounts.map(\.id), [acme.id], "Google Play alerts are per account: the app's account only")
        XCTAssertEqual(sut.uiState.accounts.first?.apps.map(\.packageName), ["com.acme.map", "com.acme.trail"],
                       "The account's topic still covers every app (the Play Console step needs them all)")
        XCTAssertEqual(sut.uiState.title, "Trailhead")
        XCTAssertFalse(sut.uiState.showsEmptyState)
    }
}

// MARK: - Project push settings

/// Edit Project › Push (`ProjectPushSettingsViewModel`): one row per
/// provider with how many of the project's items send alerts, the relay
/// and notification checks of Settings › Push.
@MainActor
final class ProjectPushSettingsViewModelTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var service: MockCIPushSubscriptionService!
    private var appStorePush: MockAppStorePushService!
    private var revenueHooks: InMemoryAppStoreRevenueHookStore!
    private var playHooks: InMemoryGooglePlayRevenueHookStore!
    private var relay: MockPushRelayClient!
    private var center: StubNotificationAuthorizationCenter!
    private var permission: ScopedSpyPushNotificationPermission!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        service = MockCIPushSubscriptionService()
        appStorePush = MockAppStorePushService()
        revenueHooks = InMemoryAppStoreRevenueHookStore()
        playHooks = InMemoryGooglePlayRevenueHookStore()
        relay = MockPushRelayClient()
        center = StubNotificationAuthorizationCenter(status: .authorized)
        permission = ScopedSpyPushNotificationPermission(center: center)
    }

    override func tearDown() async throws {
        storage = nil
        service = nil
        appStorePush = nil
        revenueHooks = nil
        playHooks = nil
        relay = nil
        center = nil
        permission = nil
        try await super.tearDown()
    }

    private func makeSUT(items: [StackProjectItem]) -> ProjectPushSettingsViewModel {
        ProjectPushSettingsViewModel(scope: ProjectPushSettingsScope(projectName: "Contoso", items: items),
                                     storage: storage, service: service, appStorePush: appStorePush, revenueHooks: revenueHooks,
                                     playRevenueHooks: playHooks, playReleaseAlerts: GooglePlayReleaseAlertsSettingsStore(storage: storage),
                                     relay: relay, analytics: MockAnalyticsTracker(), notificationAuthorization: center,
                                     permission: permission)
    }

    func testRowsCountOnlyTheProjectsItemsOn() async throws {
        let items: [StackProjectItem] = [
            .appStoreApp(accountId: "asc", appId: "1001"), .appStoreApp(accountId: "asc", appId: "1002"),
            .googlePlayApp(accountId: "play", packageName: "com.contoso.android"),
            .repository(accountId: "gh", host: .github, path: "octo/backend"),
            .firebaseProject(accountId: "fb", projectId: "contoso-prod")
        ]
        // 1001 webhook + revenue (counts once), an app outside the project.
        appStorePush.items = [.fixture(hookId: "h1", accountId: "asc", appId: "1001"), .fixture(hookId: "h2", accountId: "asc", appId: "9999")]
        revenueHooks.items = [.fixture(hookId: "r1", accountId: "asc", appId: "1001")]
        // Another repository of the account is on, not the project's.
        service.items = [.fixture(accountId: "gh", path: "octo/other")]
        try await GooglePlayReleaseAlertsSettingsStore(storage: storage).setOn(false, accountId: "play")
        let sut = makeSUT(items: items)

        await sut.load()

        XCTAssertEqual(sut.uiState.rows.map(\.destination.provider), [.appStoreConnect, .googlePlay, .codeHost(.github)])
        XCTAssertEqual(sut.uiState.rows.map(\.itemCount), [2, 1, 1])
        XCTAssertEqual(sut.uiState.rows.map(\.onCount), [1, 0, 0])
        XCTAssertEqual(sut.uiState.unavailableItemCount, 1)
        XCTAssertFalse(sut.uiState.isEmpty)
    }

    func testTurnedOnItemsAreCounted() async {
        service.items = [.fixture(accountId: "gh", path: "Octo/Backend")]
        let sut = makeSUT(items: [.repository(accountId: "gh", host: .github, path: "octo/backend"),
                                  .googlePlayApp(accountId: "play", packageName: "com.contoso.android")])

        await sut.load()

        XCTAssertEqual(sut.uiState.rows.map(\.onCount), [1, 1], "Release alerts are on by default for the Play account")
    }

    func testRelayNotConfiguredIsShown() async {
        relay.isConfigured = false
        let sut = makeSUT(items: [.appStoreApp(accountId: "asc", appId: "1001")])

        await sut.load()

        XCTAssertFalse(sut.uiState.isRelayConfigured)
    }

    func testOnlyFirebaseShowsTheEmptyState() async {
        let sut = makeSUT(items: [.firebaseProject(accountId: "fb", projectId: "p")])

        await sut.load()

        XCTAssertTrue(sut.uiState.isEmpty)
        XCTAssertEqual(sut.uiState.unavailableItemCount, 1)
    }

    func testNotificationsDeniedShowsTheNoticeAndNeverAsks() async {
        center.status = .denied
        let sut = makeSUT(items: [.appStoreApp(accountId: "asc", appId: "1001")])

        await sut.checkNotificationPermission()

        XCTAssertTrue(sut.uiState.areNotificationsDenied)
        XCTAssertEqual(permission.requestCount, 0)
    }

    func testNeverAnsweredAsksOnce() async {
        center.status = .notDetermined
        permission.grants = true
        let sut = makeSUT(items: [.appStoreApp(accountId: "asc", appId: "1001")])

        await sut.checkNotificationPermission()

        XCTAssertEqual(permission.requestCount, 1)
        XCTAssertFalse(sut.uiState.areNotificationsDenied)
    }
}

// MARK: - Entries and the subscription gate

/// Every entry (Edit Project, Repository Settings, an app detail) opens its
/// scoped push settings only with an active subscription; without one, the
/// subscription flow, and the screen only once subscribed.
@MainActor
final class ScopedPushSettingsGateTests: XCTestCase {

    private let repository = ScopedPushSettingsDestination.repository(StackProjectFixtures.githubRepository, accountId: "gh")
    private let app = ScopedPushSettingsDestination.appStoreApp(id: "1001", name: "Contoso", accountId: "asc")

    private func makeHome(subscribed: Bool) -> (HomeCoordinator, ScopedRouteRecorder) {
        let sut = HomeCoordinator(pushGate: StubPushFeatureGate(isSubscribed: subscribed))
        let recorder = ScopedRouteRecorder()
        sut.routeHandler = { recorder.routes.append($0) }
        return (sut, recorder)
    }

    // MARK: Home stack (Repository Settings, app detail)

    func testSubscribedRepositoryAndAppEntriesOpenTheirScopedScreen() async {
        let (sut, recorder) = makeHome(subscribed: true)

        await sut.navigateToScopedPushSettings(repository).value
        await sut.navigateToScopedPushSettings(app).value

        XCTAssertEqual(recorder.routes, [.scopedPushSettings(repository), .scopedPushSettings(app)])
        XCTAssertNil(sut.pushSubscriptionFlow)
    }

    func testNotSubscribedShowsTheSubscriptionFlowAndNoToggles() async {
        let (sut, recorder) = makeHome(subscribed: false)

        await sut.navigateToScopedPushSettings(repository).value

        XCTAssertTrue(recorder.routes.isEmpty, "No push screen (no toggle) before subscribing")
        XCTAssertNotNil(sut.pushSubscriptionFlow, "The same subscription flow as Settings › Push")
        XCTAssertEqual(sut.pendingPushDestination, .scopedPushSettings(repository))
    }

    func testSubscribingThenOpensTheScopedScreenAndDecliningOpensNothing() async {
        let (subscribing, opened) = makeHome(subscribed: false)
        await subscribing.navigateToScopedPushSettings(app).value
        subscribing.pushSubscriptionFlowDidFinish(.subscribed)
        XCTAssertEqual(opened.routes, [.scopedPushSettings(app)])

        let (declining, nothing) = makeHome(subscribed: false)
        await declining.navigateToScopedPushSettings(app).value
        declining.pushSubscriptionFlowDidFinish(.declined)
        XCTAssertTrue(nothing.routes.isEmpty)
    }

    func testAProjectRowOnTheHomeStackGoesThroughTheGate() async {
        let (sut, recorder) = makeHome(subscribed: false)

        await sut.openScopedPushSettings(app)?.value

        XCTAssertTrue(recorder.routes.isEmpty)
        XCTAssertNotNil(sut.pushSubscriptionFlow)
    }

    // MARK: Edit Project (the sheet's own stack)

    private let projectScope = ProjectPushSettingsScope(projectName: "Contoso", items: [StackProjectFixtures.iosItem,
                                                                                       StackProjectFixtures.githubItem])

    func testEditProjectPushOpensTheProjectScreenWhenSubscribed() async {
        let sut = StackProjectEditorCoordinator(pushGate: PushDestinationGate(gate: StubPushFeatureGate(isSubscribed: true)))

        await sut.showPushSettings(projectScope).value

        XCTAssertEqual(sut.path.count, 1)
        XCTAssertNil(sut.pushGate.flow)
    }

    func testEditProjectPushWithoutASubscriptionShowsTheFlowOverTheSheet() async {
        let sut = StackProjectEditorCoordinator(pushGate: PushDestinationGate(gate: StubPushFeatureGate(isSubscribed: false)))

        await sut.showPushSettings(projectScope).value

        XCTAssertEqual(sut.path.count, 0, "No push screen before subscribing")
        XCTAssertEqual(sut.pushGate.flow?.context.origin, .pushSettings)
        XCTAssertEqual(sut.pushGate.flow?.startStep, .first)

        sut.pushGate.flowDidFinish(.subscribed)

        XCTAssertEqual(sut.path.count, 1, "Subscribed: the project's push settings open")
        XCTAssertNil(sut.pushGate.flow)
    }

    func testEditProjectPushDeclinedOpensNothing() async {
        let sut = StackProjectEditorCoordinator(pushGate: PushDestinationGate(gate: StubPushFeatureGate(isSubscribed: false)))

        await sut.showPushSettings(projectScope).value
        sut.pushGate.flowDidFinish(.skipped)

        XCTAssertEqual(sut.path.count, 0)
        XCTAssertNil(sut.pushGate.flow)
    }

    func testAProjectRowInsideTheSheetPushesTheScopedScreen() {
        let sut = StackProjectEditorCoordinator(pushGate: PushDestinationGate(gate: StubPushFeatureGate(isSubscribed: true)))

        XCTAssertNil(sut.openScopedPushSettings(projectScope.destinations[0]), "Past the gate already")
        XCTAssertEqual(sut.path.count, 1)
    }

    func testBeforeIOS172TheGateLetsTheScreenOpen() async {
        let sut = StackProjectEditorCoordinator(pushGate: PushDestinationGate(gate: StubPushFeatureGate(isSubscribed: false, isGated: false)))

        await sut.showPushSettings(projectScope).value

        XCTAssertEqual(sut.path.count, 1)
    }
}

// MARK: - Editor

/// Edit Project's "Push" row: shown while editing, scoped to the draft's
/// linked items.
@MainActor
final class StackProjectEditorPushTests: XCTestCase {

    func testEditShowsPushScopedToTheLinkedItemsAndCreateDoesNot() async throws {
        let storage = MockPersistentStorable()
        let store = StackProjectStore(storage: storage, notificationCenter: NotificationCenter())
        let project = try await store.create(name: "Contoso", items: [StackProjectFixtures.iosItem, StackProjectFixtures.githubItem,
                                                                     StackProjectFixtures.firebaseItem])
        let edit = StackProjectEditorViewModel(mode: .edit(project), store: store, storage: storage,
                                               inventory: StubStackProjectInventoryLoader(),
                                               firebaseLoader: StubStackProjectFirebaseLoader(), analytics: MockAnalyticsTracker())
        await edit.load()

        XCTAssertTrue(edit.uiState.showsPush)
        let scope = edit.uiState.pushScope
        XCTAssertEqual(scope.projectName, "Contoso")
        XCTAssertEqual(scope.destinations.map(\.provider), [.appStoreConnect, .codeHost(.github)])
        XCTAssertEqual(scope.unavailableItemCount, 1)

        edit.remove(StackProjectFixtures.githubItem)
        XCTAssertEqual(edit.uiState.pushScope.destinations.map(\.provider), [.appStoreConnect], "The draft's items, unlinks included")

        let create = StackProjectEditorViewModel(mode: .create, store: store, storage: storage,
                                                 inventory: StubStackProjectInventoryLoader(),
                                                 firebaseLoader: StubStackProjectFirebaseLoader(), analytics: MockAnalyticsTracker())
        XCTAssertFalse(create.uiState.showsPush)
    }
}

private final class ScopedRouteRecorder {
    var routes: [HomeRoute] = []
}

/// The notification prompt: records each ask, answers with `grants`.
private final class ScopedSpyPushNotificationPermission: PushNotificationPermissionRequesting {
    private let center: StubNotificationAuthorizationCenter
    var grants = true
    private(set) var requestCount = 0

    init(center: StubNotificationAuthorizationCenter) {
        self.center = center
    }

    func requestAuthorization() async -> Bool {
        requestCount += 1
        center.status = grants ? .authorized : .denied
        return grants
    }

    func authorizationStatus() async -> PushNotificationAuthorization {
        PushNotificationAuthorization(await center.authorizationStatus())
    }
}
