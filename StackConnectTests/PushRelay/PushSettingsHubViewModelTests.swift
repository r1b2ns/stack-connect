import XCTest
@testable import StackConnect

/// Settings › Push (`PushSettingsHubViewModel`): one row per code host, the
/// GitHub row's summary (repositories on, no account) read from the device
/// only.
@MainActor
final class PushSettingsHubViewModelTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var service: MockCIPushSubscriptionService!
    private let github = CodeHostFixtures.account(.github, id: "gh.1")

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        service = MockCIPushSubscriptionService()
    }

    override func tearDown() async throws {
        storage = nil
        service = nil
        try await super.tearDown()
    }

    private func makeViewModel() -> PushSettingsHubViewModel {
        PushSettingsHubViewModel(storage: storage, service: service)
    }

    func testStartsLoadingWithGitLabAndAzureComingSoon() {
        let sut = makeViewModel()

        XCTAssertEqual(sut.uiState.gitHub, .loading)
        XCTAssertEqual(sut.uiState.comingSoonHosts, [.gitlab, .azureDevOps], "GitHub is the only supported host")
    }

    func testNoGitHubAccount() async throws {
        try await storage.save(CodeHostFixtures.account(.gitlab, id: "gl.1"), id: "gl.1")
        service.items = [.fixture(accountId: "gone", path: "octo/orphan")]
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.gitHub, .noAccount)
        XCTAssertEqual(sut.uiState.comingSoonHosts, [.gitlab, .azureDevOps], "Shown with or without an account on them")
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

/// Settings › Push › GitHub is reached through `HomeCoordinator`
/// (`HomeRoute.pushSettingsGitHub`).
@MainActor
final class PushSettingsNavigationTests: XCTestCase {

    func testGitHubRowPushesTheGitHubScreen() {
        let sut = HomeCoordinator()

        sut.navigateToPushSettings()
        sut.navigateToPushSettingsGitHub()

        XCTAssertEqual(sut.path.count, 2)
    }

    func testGitHubScreenRouteGoesThroughTheRouteHandler() {
        let sut = HomeCoordinator()
        var routes: [HomeRoute] = []
        sut.routeHandler = { routes.append($0) }

        sut.navigateToPushSettingsGitHub()

        XCTAssertEqual(routes, [.pushSettingsGitHub])
        XCTAssertTrue(sut.path.isEmpty)
    }

    /// iPad: Settings › Push opens in the detail column, the GitHub screen
    /// is pushed on the detail column's own stack.
    func testSplitViewPushesTheGitHubScreenOnTheDetailStack() {
        let sut = RootSplitCoordinator(analytics: MockAnalyticsTracker())
        sut.select(.settings, origin: .sidebar)
        sut.contentCoordinator.navigateToPushSettings()

        sut.detailCoordinator.navigateToPushSettingsGitHub()

        XCTAssertEqual(sut.detailRoute, .pushSettings)
        XCTAssertEqual(sut.detailCoordinator.path.count, 1)
    }
}
