import XCTest
@testable import StackConnect

/// Settings › Push (`PushSettingsHubViewModel`): one row per code host, the
/// GitHub row's summary (repositories on, no account) read from the device
/// only.
@MainActor
final class PushSettingsHubViewModelTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var service: MockCIPushSubscriptionService!
    private var appStorePush: MockAppStorePushService!
    private var relay: MockPushRelayClient!
    private let github = CodeHostFixtures.account(.github, id: "gh.1")

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        service = MockCIPushSubscriptionService()
        appStorePush = MockAppStorePushService()
        relay = MockPushRelayClient()
    }

    override func tearDown() async throws {
        storage = nil
        service = nil
        try await super.tearDown()
    }

    private func makeViewModel() -> PushSettingsHubViewModel {
        PushSettingsHubViewModel(storage: storage, service: service, appStorePush: appStorePush,
                                 revenueHooks: InMemoryAppStoreRevenueHookStore(), relay: relay)
    }

    func testStartsLoadingWithNoHostComingSoon() {
        let sut = makeViewModel()

        XCTAssertEqual(sut.uiState.gitHub, .loading)
        XCTAssertEqual(sut.uiState.gitLab, .loading)
        XCTAssertEqual(sut.uiState.azureDevOps, .loading)
        XCTAssertEqual(sut.uiState.hostRows, [.github, .gitlab, .azureDevOps], "Every code host row, from the start")
        XCTAssertEqual(sut.uiState.comingSoonHosts, [], "GitHub, GitLab and Azure DevOps are supported")
    }

    // MARK: - Azure DevOps row

    /// No Azure DevOps account: the row still shows ("Not connected"); its
    /// screen offers to connect one.
    func testAzureDevOpsRowShowsWithoutAnAzureDevOpsAccount() async throws {
        try await storage.save(github, id: github.id)
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.azureDevOps, .noAccount)
        XCTAssertTrue(sut.uiState.hostRows.contains(.azureDevOps))
    }

    func testAzureDevOpsRowShowsOnceAnAccountExistsAndCountsItsRepositories() async throws {
        let azure = CodeHostFixtures.account(.azureDevOps, id: "az.1")
        try await storage.save(azure, id: azure.id)
        service.items = [
            CIPushSubscription(accountId: azure.id, host: .azureDevOps, repositoryId: "azureDevOps:org/Project/app",
                               repositoryName: "org/Project/app", scope: .mine, hookId: "h3", hookURL: "https://relay.test/ci/azure/h3",
                               enabledAt: Date(timeIntervalSince1970: 1_800_000_000), externalId: "repo-guid", externalProjectId: "project-guid"),
            .fixture(accountId: "gone", path: "octo/orphan", hookId: "h4")
        ]
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.azureDevOps, .repositoriesOn(1))
        XCTAssertTrue(sut.uiState.hostRows.contains(.azureDevOps))
        XCTAssertEqual(sut.uiState.summary(of: .azureDevOps), .repositoriesOn(1))
        XCTAssertEqual(sut.uiState.gitHub, .noAccount)
    }

    func testAzureDevOpsAccountWithNothingOnStillShowsTheRow() async throws {
        try await storage.save(CodeHostFixtures.account(.azureDevOps, id: "az.1"), id: "az.1")
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.azureDevOps, .repositoriesOn(0))
        XCTAssertTrue(sut.uiState.hostRows.contains(.azureDevOps))
    }

    func testAzureDevOpsRowAnalyticsAreStable() {
        XCTAssertEqual(CodeHostKind.azureDevOps.pushSettingsButton, .pushSettingsAzureDevOps)
        XCTAssertEqual(CodeHostKind.azureDevOps.pushSettingsScreen, .pushSettingsAzureDevOps)
        XCTAssertEqual(CodeHostKind.gitlab.pushSettingsScreen, .pushSettingsGitLab)
        XCTAssertEqual(CodeHostKind.github.pushSettingsButton, .pushSettingsGitHub)
    }

    func testCountsTheRepositoriesOnOfTheConnectedGitLabAccounts() async throws {
        let gitlab = CodeHostFixtures.account(.gitlab, id: "gl.1")
        try await storage.save(github, id: github.id)
        try await storage.save(gitlab, id: gitlab.id)
        var onGitLab = CIPushSubscription.fixture(accountId: gitlab.id, path: "group/app", hookId: "h2")
        onGitLab = CIPushSubscription(accountId: onGitLab.accountId, host: .gitlab, repositoryId: "gitlab:group/app",
                                      repositoryName: "group/app", scope: .mine, hookId: "h2", hookURL: "https://relay.test/ci/gitlab/h2",
                                      enabledAt: onGitLab.enabledAt, externalId: "15")
        service.items = [.fixture(accountId: github.id, path: "octo/one", hookId: "h1"), onGitLab]
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.gitHub, .repositoriesOn(1))
        XCTAssertEqual(sut.uiState.gitLab, .repositoriesOn(1))
    }

    func testNoGitHubAccount() async throws {
        try await storage.save(CodeHostFixtures.account(.gitlab, id: "gl.1"), id: "gl.1")
        service.items = [.fixture(accountId: "gone", path: "octo/orphan")]
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.gitHub, .noAccount)
        XCTAssertEqual(sut.uiState.gitLab, .repositoriesOn(0), "A GitLab account with nothing on")
        XCTAssertEqual(sut.uiState.comingSoonHosts, [], "Nothing is coming soon anymore")
    }

    func testGitHubAccountWithNothingOnIsOff() async throws {
        try await storage.save(github, id: github.id)
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.gitHub, .repositoriesOn(0))
    }

    func testCountsTheRepositoriesOnOfTheConnectedGitHubAccounts() async throws {
        let other = CodeHostFixtures.account(.github, id: "gh.2")
        try await storage.save(github, id: github.id)
        try await storage.save(other, id: other.id)
        service.items = [
            .fixture(accountId: github.id, path: "octo/one", hookId: "h1"),
            .fixture(accountId: github.id, path: "octo/two", scope: .all, hookId: "h2"),
            .fixture(accountId: other.id, path: "acme/three", hookId: "h3"),
            .fixture(accountId: "deleted", path: "octo/gone", hookId: "h4")
        ]
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.gitHub, .repositoriesOn(3), "A deleted account's repository doesn't count")
    }

    func testLoadingAgainFollowsTheChanges() async throws {
        try await storage.save(github, id: github.id)
        let sut = makeViewModel()
        await sut.load()
        XCTAssertEqual(sut.uiState.gitHub, .repositoriesOn(0))

        service.items = [.fixture(accountId: github.id, path: "octo/one")]
        await sut.load()

        XCTAssertEqual(sut.uiState.gitHub, .repositoriesOn(1))
    }

    func testUnreadableAccountsShowNoAccount() async {
        await storage.failFetchAll(AccountModel.self)
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.gitHub, .noAccount)
    }
}

/// Settings › Push: the App Store Connect row's summary and the build
/// without a relay (Phase 4).
@MainActor
final class PushSettingsHubAppStoreTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var appStorePush: MockAppStorePushService!
    private var revenueHooks: InMemoryAppStoreRevenueHookStore!
    private var relay: MockPushRelayClient!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        appStorePush = MockAppStorePushService()
        revenueHooks = InMemoryAppStoreRevenueHookStore()
        relay = MockPushRelayClient()
    }

    private func makeViewModel() -> PushSettingsHubViewModel {
        PushSettingsHubViewModel(storage: storage, service: MockCIPushSubscriptionService(), appStorePush: appStorePush,
                                 revenueHooks: revenueHooks, relay: relay)
    }

    /// Regression: an app with only "Revenue alerts" on was counted as off.
    func testAnAppWithOnlyRevenueAlertsOnCounts() async throws {
        let account = AccountModel(name: "Team", providerType: .apple)
        try await storage.save(account, id: account.id)
        revenueHooks.items = [.fixture(hookId: "r1", accountId: account.id, appId: "1")]
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.appStoreConnect, .appsOn(1))
    }

    func testAnAppWithWebhookAndRevenueAlertsOnCountsOnce() async throws {
        let account = AccountModel(name: "Team", providerType: .apple)
        try await storage.save(account, id: account.id)
        appStorePush.items = [
            .fixture(hookId: "a", accountId: account.id, appId: "1"),
            .fixture(hookId: "b", accountId: account.id, appId: "2")
        ]
        revenueHooks.items = [
            .fixture(hookId: "r1", accountId: account.id, appId: "1"),
            .fixture(hookId: "r3", accountId: account.id, appId: "3"),
            .fixture(hookId: "r4", accountId: "deleted", appId: "4")
        ]
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.appStoreConnect, .appsOn(3), "1 (both), 2 (webhook), 3 (revenue); a deleted account's app doesn't count")
    }

    func testNoAppStoreConnectAccount() async {
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.appStoreConnect, .noAccount)
    }

    func testCountsTheAppsOnOfTheConnectedAccounts() async throws {
        let account = AccountModel(name: "Team", providerType: .apple)
        try await storage.save(account, id: account.id)
        appStorePush.items = [
            .fixture(hookId: "a", accountId: account.id, appId: "1"),
            .fixture(hookId: "b", accountId: account.id, appId: "2"),
            .fixture(hookId: "c", accountId: "deleted", appId: "3")
        ]
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.appStoreConnect, .appsOn(2), "A deleted account's app doesn't count")
    }

    func testAnAccountWithNothingOnIsOff() async throws {
        let account = AccountModel(name: "Team", providerType: .apple)
        try await storage.save(account, id: account.id)
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.appStoreConnect, .appsOn(0))
    }

    func testABuildWithoutARelaySaysSo() async {
        relay.isConfigured = false
        let sut = makeViewModel()

        await sut.load()

        XCTAssertFalse(sut.uiState.isRelayConfigured)
    }

    func testAppStoreConnectRowPushesItsScreen() async {
        let sut = HomeCoordinator(pushGate: StubPushFeatureGate(isSubscribed: true))
        var routes: [HomeRoute] = []
        sut.routeHandler = { routes.append($0) }

        await sut.navigateToPushSettingsAppStoreConnect().value

        XCTAssertEqual(routes, [.pushSettingsAppStoreConnect])
    }
}

/// Settings › Push › GitHub is reached through `HomeCoordinator`
/// (`HomeRoute.pushSettingsGitHub`).
@MainActor
final class PushSettingsNavigationTests: XCTestCase {

    func testGitHubRowPushesTheGitHubScreen() async {
        let sut = HomeCoordinator(pushGate: StubPushFeatureGate(isSubscribed: true))

        await sut.navigateToPushSettings().value
        await sut.navigateToPushSettingsGitHub().value

        XCTAssertEqual(sut.path.count, 2)
    }

    func testGitHubScreenRouteGoesThroughTheRouteHandler() async {
        let sut = HomeCoordinator(pushGate: StubPushFeatureGate(isSubscribed: true))
        var routes: [HomeRoute] = []
        sut.routeHandler = { routes.append($0) }

        await sut.navigateToPushSettingsGitHub().value

        XCTAssertEqual(routes, [.pushSettingsGitHub])
        XCTAssertTrue(sut.path.isEmpty)
    }

    func testGitLabScreenRouteGoesThroughTheRouteHandler() async {
        let sut = HomeCoordinator(pushGate: StubPushFeatureGate(isSubscribed: true))
        var routes: [HomeRoute] = []
        sut.routeHandler = { routes.append($0) }

        await sut.navigateToPushSettingsGitLab().value

        XCTAssertEqual(routes, [.pushSettingsGitLab])
    }

    /// iPad: Settings › Push opens in the detail column, the GitHub screen
    /// is pushed on the detail column's own stack.
    func testSplitViewPushesTheGitHubScreenOnTheDetailStack() async {
        let sut = RootSplitCoordinator(analytics: MockAnalyticsTracker(), pushGate: StubPushFeatureGate(isSubscribed: true))
        sut.select(.settings, origin: .sidebar)
        await sut.contentCoordinator.navigateToPushSettings().value

        await sut.detailCoordinator.navigateToPushSettingsGitHub().value

        XCTAssertEqual(sut.detailRoute, .pushSettings)
        XCTAssertEqual(sut.detailCoordinator.path.count, 1)
    }
}
