import XCTest
@testable import StackConnect

/// The delivery tracker (plan `today.md` §7, prototype board 9): the
/// delivery read again from stored data, the CI stage's current job, the
/// store links, and `delivery_opened` tracked once.
@MainActor
final class DeliveryTrackerViewModelTests: XCTestCase {

    private var world: DeliveryWorld!
    private var provider: MockCodeHostProvider!
    private var analytics: MockAnalyticsTracker!
    private var keychain: MockKeyStorable!

    override func setUp() async throws {
        world = DeliveryWorld()
        try await world.seed()
        provider = MockCodeHostProvider(host: .azureDevOps)
        analytics = MockAnalyticsTracker()
        keychain = MockKeyStorable()
        CodeHostCredentials(host: .azureDevOps, token: "pat", organization: "northwind").save(accountId: world.azure.id, keychain: keychain)
    }

    private func makeSUT(_ delivery: Delivery) -> DeliveryTrackerViewModel {
        DeliveryTrackerViewModel(delivery: delivery, account: world.azure, storage: world.storage, keychain: keychain,
                                 analytics: analytics, providers: MockCodeHostProviderFactory(provider: provider),
                                 featureFlags: world.flags, now: { [unowned self] in self.world.now })
    }

    private func job(_ id: String, _ state: CodePipelineState, _ conclusion: CodePipelineConclusion? = nil) -> CodePipelineJob {
        CodePipelineJob(id: id, runId: "r1", name: "Job \(id)", state: state, conclusion: conclusion, rawStatus: state.rawValue)
    }

    func testLoadReadsTheDeliveryAgainAndItsCurrentJob() async throws {
        try await world.storeRuns([world.run("r1", startedMinutesAgo: 4)])
        let openedAll = await world.deliveries()
        let opened = try XCTUnwrap(openedAll.first)
        try await world.storeRuns([world.run("r1", startedMinutesAgo: 30, durationMinutes: 15)])
        try await world.storeBuilds([world.build("b2041", state: "PROCESSING", uploadedMinutesAgo: 18)])
        provider.jobsByRun["r1"] = .success([job("build", .completed, .succeeded), job("upload", .running)])
        let sut = makeSUT(opened)

        await sut.load()

        XCTAssertEqual(sut.uiState.delivery.state, .processing, "moved on since the card was opened")
        XCTAssertEqual(sut.uiState.currentJob?.id, "upload")
        XCTAssertEqual(sut.uiState.delivery.stage(.processing)?.status, .current)
        XCTAssertEqual(sut.uiState.delivery.link, .project(name: "EV White Label"))
    }

    func testAFailedRunShowsItsFailingJobAndLaterStagesNotStarted() async throws {
        try await world.storeRuns([world.run("r1", startedMinutesAgo: 20, durationMinutes: 6, conclusion: .failed)])
        let deliveryAll = await world.deliveries()
        let delivery = try XCTUnwrap(deliveryAll.first)
        provider.jobsByRun["r1"] = .success([job("build", .completed, .succeeded), job("sign", .completed, .failed),
                                             job("upload", .completed, .skipped)])
        let sut = makeSUT(delivery)

        await sut.load()

        XCTAssertEqual(sut.uiState.currentJob?.id, "sign")
        XCTAssertEqual(sut.uiState.delivery.stages.map(\.status), [.done, .failed, .notStarted, .notStarted, .notStarted])
        XCTAssertNil(sut.uiState.testFlightBuild, "nothing to open in TestFlight")
        XCTAssertEqual(sut.uiState.hostURL?.host, "dev.azure.com")
    }

    func testAReadyTestFlightDeliveryOpensItsBuildWithTheAppStoreAccount() async throws {
        try await world.storeRuns([world.run("r1", startedMinutesAgo: 60, durationMinutes: 20)])
        try await world.storeBuilds([world.build("b2041", state: "VALID", uploadedMinutesAgo: 45)], processedAt: world.minutes(-30))
        await ProjectWidgetCache<TestFlightSummary>(storage: world.storage).save(
            TestFlightSummary(latestBuild: nil, groupCount: 2, externalGroupCount: 1, testerCount: 24), key: "testflight.asc.a2", accountId: "asc"
        )
        let deliveryAll = await world.deliveries()
        let delivery = try XCTUnwrap(deliveryAll.first)
        let sut = makeSUT(delivery)

        await sut.load()

        XCTAssertEqual(sut.uiState.testFlightBuild?.target.build.id, "b2041")
        XCTAssertEqual(sut.uiState.testFlightBuild?.account.id, "asc")
        XCTAssertEqual(sut.uiState.testers?.testerCount, 24)
        XCTAssertNil(sut.uiState.playConsoleURL)
        XCTAssertNil(sut.uiState.firebaseURL)
    }

    func testOpeningIsTrackedOnceWithTheStoreAndState() async throws {
        try await world.storeRuns([world.run("r1", startedMinutesAgo: 4)])
        let deliveryAll = await world.deliveries()
        let delivery = try XCTUnwrap(deliveryAll.first)
        let sut = makeSUT(delivery)

        await sut.load()
        await sut.refresh()

        let opened = analytics.actions(of: .deliveryOpened)
        XCTAssertEqual(opened.count, 1)
        XCTAssertEqual(opened.first?.parameters["screen_name"], .string("delivery_tracker"))
        XCTAssertEqual(opened.first?.parameters["kind"], .string("testflight"))
        XCTAssertEqual(opened.first?.parameters["state"], .string("running"))
        XCTAssertEqual(analytics.actions(of: .refresh).first?.parameters["screen_name"], .string("delivery_tracker"))
    }

    func testJobsFailureIsShownAndTheDeliveryStays() async throws {
        try await world.storeRuns([world.run("r1", startedMinutesAgo: 4)])
        let deliveryAll = await world.deliveries()
        let delivery = try XCTUnwrap(deliveryAll.first)
        provider.jobsByRun["r1"] = .failure(.missingScope)
        let sut = makeSUT(delivery)

        await sut.load()

        if case .failed = sut.uiState.jobs {} else { XCTFail("jobs failed") }
        XCTAssertNil(sut.uiState.currentJob)
        XCTAssertEqual(sut.uiState.delivery.state, .running)
    }

    func testStoreLinks() {
        let play = DeliveryApp(store: .googlePlay, accountId: "play", appId: "com.northwind.amperia", name: "Amperia")
        let firebase = DeliveryApp(store: .appDistribution, accountId: "fb", appId: "1:1:android:x", name: "Amperia", firebaseProjectId: "amperia-prod")
        let build = DeliveryStoreBuild(id: "internal.2041", appKey: play.key, buildNumber: "2041", earliest: world.now, latest: world.now,
                                       state: .ready, track: "internal")
        let release = DeliveryStoreBuild(id: "r1", appKey: firebase.key, earliest: world.now, latest: world.now, state: .ready)
        let delivery = Delivery(id: "d", accountId: "az", repository: world.repository, run: world.run("r1", startedMinutesAgo: 30, durationMinutes: 10),
                                apps: [play, firebase], link: .strongMatch,
                                targets: [DeliveryTarget(app: play, build: build), DeliveryTarget(app: firebase, build: release)],
                                state: .ready, stages: [], endedAt: world.now)
        var state = DeliveryTrackerUiState(delivery: delivery, account: world.azure)

        XCTAssertEqual(state.playConsoleURL?.absoluteString, "https://play.google.com/console")
        XCTAssertEqual(state.firebaseURL?.absoluteString, "https://console.firebase.google.com/project/amperia-prod/appdistribution")
        state.targetAccounts["play"] = AccountModel(id: "play", name: "Play", providerType: .googlePlay, googlePlayDeveloperId: "4829103756618820931")
        XCTAssertEqual(state.playConsoleURL?.absoluteString, "https://play.google.com/console/u/0/developers/4829103756618820931/app-list")
    }
}
