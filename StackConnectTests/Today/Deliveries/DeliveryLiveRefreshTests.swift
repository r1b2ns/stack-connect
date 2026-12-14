import XCTest
@testable import StackConnect

/// Today's live refresh of TestFlight builds still processing (plan
/// `today.md` §6.4: every 2 minutes while Today shows them).
@MainActor
final class DeliveryLiveRefreshTests: XCTestCase {

    private var world: DeliveryWorld!
    private var builds: SpyDeliveryBuilds!
    private var clock: Date!

    override func setUp() async throws {
        world = DeliveryWorld()
        try await world.seed()
        builds = SpyDeliveryBuilds()
        clock = world.now
    }

    private func makeSUT(recorder: (any DeliveryRecording)? = nil,
                         sleep: @escaping @Sendable (Duration) async throws -> Void = { _ in await Task.yield() }) -> TodayLiveRefresher {
        TodayLiveRefresher(storage: world.storage, keychain: MockKeyStorable(),
                           providers: MockCodeHostProviderFactory(provider: MockCodeHostProvider(host: .azureDevOps)),
                           featureFlags: world.flags, builds: builds, recorder: recorder, now: { [unowned self] in self.clock }, sleep: sleep)
    }

    private func stored() async throws -> DeliveryTestFlightBuilds? {
        try await world.storage.fetch(DeliveryTestFlightBuilds.self,
                                      id: DeliveryTestFlightBuilds.storageId(accountId: "asc", appId: world.amperiaQA.id))
    }

    func testOnlyProcessingBuildsArePolled() async throws {
        try await world.storeBuilds([world.build("b2", number: "2042", state: "PROCESSING", uploadedMinutesAgo: 5),
                                     world.build("b1", number: "2041", state: "VALID", uploadedMinutesAgo: 90)])
        try await world.storeBuilds([world.build("x1", state: "VALID", uploadedMinutesAgo: 30)], app: world.amperia)

        let processing = await makeSUT().processingBuilds()

        XCTAssertEqual(processing, [TodayLiveRefresher.ProcessingBuild(accountId: "asc", appId: "a2", buildId: "b2")])
    }

    /// The Running Pipelines widget runs the refresher with Today OFF: it
    /// polls CI runs only, never the deliveries' builds.
    func testNoBuildIsPolledWithTodayOff() async throws {
        try await world.storeBuilds([world.build("b2", number: "2042", state: "PROCESSING", uploadedMinutesAgo: 5)])
        builds.answers["a2"] = [world.build("b2", number: "2042", state: "VALID", uploadedMinutesAgo: 5)]
        let sut = TodayLiveRefresher(storage: world.storage, keychain: MockKeyStorable(),
                                     providers: MockCodeHostProviderFactory(provider: MockCodeHostProvider(host: .azureDevOps)),
                                     featureFlags: .testing([.today: false, .azureDevOpsAccounts: true]), builds: builds,
                                     now: { [unowned self] in self.clock }, sleep: { _ in await Task.yield() })

        let processing = await sut.processingBuilds()
        let changed = await sut.pollBuilds()

        XCTAssertTrue(processing.isEmpty)
        XCTAssertFalse(changed)
        XCTAssertTrue(builds.calls.isEmpty)
    }

    func testAStuckBuildIsNotPolled() async throws {
        try await world.storeBuilds([world.build("b2", state: "PROCESSING", uploadedMinutesAgo: 60 * 7)])

        let processing = await makeSUT().processingBuilds()

        XCTAssertTrue(processing.isEmpty)
    }

    func testPollingStoresTheProcessedBuildWithItsTime() async throws {
        try await world.storeBuilds([world.build("b2", number: "2042", state: "PROCESSING", uploadedMinutesAgo: 5)])
        clock = world.minutes(2)
        builds.answers["a2"] = [world.build("b2", number: "2042", state: "VALID", uploadedMinutesAgo: 5)]

        let changed = await makeSUT().pollBuilds()

        XCTAssertTrue(changed)
        XCTAssertEqual(builds.calls, ["a2"])
        let history = try await stored()
        XCTAssertEqual(history?.builds.first?.processingState, "VALID")
        XCTAssertEqual(history?.builds.first?.processedAt, world.minutes(2))
    }

    func testAnUnchangedBuildChangesNothing() async throws {
        try await world.storeBuilds([world.build("b2", state: "PROCESSING", uploadedMinutesAgo: 5)])
        builds.answers["a2"] = [world.build("b2", state: "PROCESSING", uploadedMinutesAgo: 5)]

        let changed = await makeSUT().pollBuilds()

        XCTAssertFalse(changed)
    }

    func testTheTestFlightCardFollowsThePolledBuild() async throws {
        try await world.storeBuilds([world.build("b2", state: "PROCESSING", uploadedMinutesAgo: 5)])
        let cache = ServiceSnapshotCache<TestFlightSummary>(storage: world.storage)
        await cache.save(TestFlightSummary(latestBuild: world.build("b2", state: "PROCESSING", uploadedMinutesAgo: 5), groupCount: 1,
                                           externalGroupCount: 0, testerCount: 3), key: "testflight.asc.a2", accountId: "asc")
        builds.answers["a2"] = [world.build("b2", state: "VALID", uploadedMinutesAgo: 5)]

        _ = await makeSUT().pollBuilds()

        let summary = await cache.load(key: "testflight.asc.a2")?.value
        XCTAssertEqual(summary?.latestBuild?.processingState, "VALID")
    }

    func testTheLoopPollsAProcessingBuildEveryTwoMinutesUntilProcessed() async throws {
        try await world.storeBuilds([world.build("b2", state: "PROCESSING", uploadedMinutesAgo: 5)])
        builds.answers["a2"] = [world.build("b2", state: "VALID", uploadedMinutesAgo: 5)]
        let slept = SleepLog()
        let recorder = SpyDeliveryRecorder()
        let sut = makeSUT(recorder: recorder, sleep: { duration in
            slept.append(duration)
            await Task.yield()
        })
        let changed = expectation(description: "onChange")

        sut.start { changed.fulfill() }
        await fulfillment(of: [changed], timeout: 5)
        await sut.waitUntilEnded()

        XCTAssertFalse(sut.isRunning, "nothing processing any more")
        XCTAssertEqual(builds.calls, ["a2"])
        XCTAssertEqual(slept.durations, [Duration.seconds(120)], "no running pipeline: the build interval")
        XCTAssertEqual(recorder.calls, [false], "recorded after the change, never notified (Today is on screen)")
    }
}

/// The durations the refresher slept, written from its loop.
private final class SleepLog: @unchecked Sendable {
    private let lock = NSLock()
    private var _durations: [Duration] = []

    var durations: [Duration] { lock.withLock { _durations } }

    func append(_ duration: Duration) {
        lock.withLock { _durations.append(duration) }
    }
}
