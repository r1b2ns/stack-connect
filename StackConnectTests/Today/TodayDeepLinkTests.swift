import XCTest
@testable import StackConnect

/// Records what a Today deep link asked the root on screen to do.
@MainActor
private final class TodayRecordingNavigator: HomeRootNavigating {
    enum Call: Equatable {
        case home, allReviews, networkAudit, route(HomeRoute), account(String), project(UUID), projects
    }

    private(set) var calls: [Call] = []

    func showHome() { calls.append(.home) }
    func showAllReviews() { calls.append(.allReviews) }
    func showNetworkAudit() { calls.append(.networkAudit) }
    func show(_ route: HomeRoute) { calls.append(.route(route)) }
    func showAccount(_ account: AccountModel, section: RootAccountSection, routes: [HomeRoute]) { calls.append(.account(account.id)) }
    func showProject(id: UUID) { calls.append(.project(id)) }
    func showProjects() { calls.append(.projects) }
}

/// Today's deep links (plan `today.md` phase 6): `today`, a delivery's
/// tracker (the delivery notification) and a CI run's detail, with the flag
/// OFF and with what they name no longer stored.
@MainActor
final class TodayDeepLinkTests: XCTestCase {

    private var world: DeliveryWorld!
    private var navigator: TodayRecordingNavigator!

    override func setUp() async throws {
        world = DeliveryWorld()
        try await world.seed()
        navigator = TodayRecordingNavigator()
    }

    private func handler(flags: FeatureFlags? = nil) -> HomeDeepLinkHandler {
        HomeDeepLinkHandler(navigator: navigator, storage: world.storage, featureFlags: flags ?? world.flags, now: { [world] in world!.now })
    }

    private func deliveryLink(runId: String = "r1") -> DeepLink {
        .delivery(accountId: world.azure.id, repositoryId: world.repository.id, runId: runId)
    }

    // MARK: Parsing

    func testTodayLinksRoundTripThroughTheirURLs() {
        let links: [DeepLink] = [
            .today,
            .delivery(accountId: "az-1", repositoryId: "repo/with slash", runId: "8123"),
            .pipelineRun(accountId: "gh", repositoryId: "42", runId: "9001")
        ]
        for link in links {
            XCTAssertEqual(DeepLink(url: link.url), link, "\(link.url)")
        }
        XCTAssertEqual(DeepLink.today.url.absoluteString, "stackconnect://today")
        XCTAssertEqual(DeepLink.delivery(accountId: "az", repositoryId: "wl", runId: "r1").url.absoluteString, "stackconnect://delivery/az/wl/r1")
        XCTAssertEqual(DeepLink.pipelineRun(accountId: "az", repositoryId: "wl", runId: "r1").url.absoluteString, "stackconnect://run/az/wl/r1")
        XCTAssertNil(DeepLink(url: URL(string: "stackconnect://delivery/az/wl")!), "A delivery link names its run")
        XCTAssertNil(DeepLink(url: URL(string: "stackconnect://run/az")!))
    }

    func testOpeningsFromTodayLinksAreTrackedByKind() {
        XCTAssertEqual(AnalyticsDeepLinkDestination(url: DeepLink.today.url), .today)
        XCTAssertEqual(AnalyticsDeepLinkDestination(url: deliveryLink().url), .delivery)
        XCTAssertEqual(AnalyticsDeepLinkDestination(url: DeepLink.pipelineRun(accountId: "a", repositoryId: "b", runId: "c").url), .pipelineRun)
        XCTAssertEqual(AnalyticsDeepLinkDestination.pipelineRun.rawValue, "pipeline_run")
    }

    // MARK: Handling

    func testTodayOpensTheRootWhateverTheFlag() {
        handler().handle(DeepLink.today.url)
        handler(flags: FeatureFlags.testing([.today: false])).handle(DeepLink.today.url)

        XCTAssertEqual(navigator.calls, [.home, .home], "Today is the root with the flag ON, the Home is the root with it OFF")
    }

    func testADeliveryLinkOpensItsTrackerOverToday() async throws {
        try await world.storeRuns([world.run("r1", startedMinutesAgo: 30, durationMinutes: 15)])
        try await world.storeBuilds([world.build("b2041", state: "VALID", uploadedMinutesAgo: 18)])
        let built = await world.deliveries()
        let expected = try XCTUnwrap(built.first)
        XCTAssertEqual(expected.state, .ready)

        await handler().openToday(deliveryLink())

        XCTAssertEqual(navigator.calls, [.route(.deliveryTracker(delivery: expected, account: world.azure))])
    }

    func testADeliveryNoLongerBuiltOpensItsRunWhenItIsStillStored() async throws {
        let older = world.run("r0", startedMinutesAgo: 60 * 30, durationMinutes: 10)
        try await world.storeRuns([older])

        await handler().openToday(deliveryLink(runId: "r0"))

        XCTAssertEqual(navigator.calls, [.route(.pipelineRunDetail(run: older, repository: world.repository, account: world.azure))])
    }

    func testADeliveryOrRunNoLongerStoredOpensToday() async throws {
        try await world.storeRuns([])

        await handler().openToday(deliveryLink(runId: "gone"))
        await handler().openToday(.pipelineRun(accountId: world.azure.id, repositoryId: world.repository.id, runId: "gone"))
        await handler().openToday(.delivery(accountId: "deleted-account", repositoryId: world.repository.id, runId: "r1"))

        XCTAssertEqual(navigator.calls, [.home, .home, .home])
    }

    func testARunLinkOpensItsDetail() async throws {
        let run = world.run("r1", startedMinutesAgo: 4)
        try await world.storeRuns([run])

        await handler().openToday(.pipelineRun(accountId: world.azure.id, repositoryId: world.repository.id, runId: "r1"))

        XCTAssertEqual(navigator.calls, [.route(.pipelineRunDetail(run: run, repository: world.repository, account: world.azure))])
    }

    func testDeliveryAndRunLinksOpenTheHomeWithTheFlagOff() {
        let off = handler(flags: FeatureFlags.testing([.today: false, .azureDevOpsAccounts: true]))

        off.handle(deliveryLink().url)
        off.handle(DeepLink.pipelineRun(accountId: world.azure.id, repositoryId: world.repository.id, runId: "r1").url)

        XCTAssertEqual(navigator.calls, [.home, .home])
    }

    // MARK: Notification

    func testTheDeliveryNotificationOpensTheTracker() async throws {
        try await world.storeRuns([world.run("r1", startedMinutesAgo: 30, durationMinutes: 15)])
        let built = await world.deliveries()
        let delivery = try XCTUnwrap(built.first)

        XCTAssertEqual(LocalNotificationService.deepLink(for: delivery), deliveryLink())
    }
}
