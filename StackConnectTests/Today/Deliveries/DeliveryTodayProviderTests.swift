import XCTest
@testable import StackConnect

/// `DeliveryTodayProvider` (plan `today.md` §7): the store part only (no
/// card while CI runs, before a build shows up, or when CI failed: the run's
/// own card says it), sections by state, ready moving from Live to
/// Activity, failed processing until seen, and the delivery card standing
/// in for the pipeline and TestFlight cards of the same run (never twice).
@MainActor
final class DeliveryTodayProviderTests: XCTestCase {

    private var world: DeliveryWorld!

    override func setUp() async throws {
        world = DeliveryWorld()
        try await world.seed()
    }

    private func cards(readState: TodayReadState = .empty, at now: Date? = nil) async -> [TodayCard] {
        let store = TodayReadStateStore(storage: world.storage)
        await store.save(readState)
        let provider = DeliveryTodayProvider(storage: world.storage, featureFlags: world.flags)
        let accounts = [world.asc.id: world.asc, world.azure.id: world.azure]
        return await provider.cards(context: TodayContext(now: now ?? world.now, accounts: accounts))
    }

    /// Delivery and code host cards through the feed builder.
    private func feed(at now: Date? = nil) async -> TodayFeed {
        let accounts = [world.asc.id: world.asc, world.azure.id: world.azure]
        let context = TodayContext(now: now ?? world.now, accounts: accounts)
        let providers: [any TodayCardProviding] = [
            CodeHostTodayProvider(storage: world.storage, featureFlags: world.flags),
            DeliveryTodayProvider(storage: world.storage, featureFlags: world.flags)
        ]
        let all = await TodayProviders.cards(from: providers, context: context)
        return TodayFeedBuilder.build(TodayFeedBuilder.Input(
            cards: all, readState: .empty, accounts: [TodayFixtures.readyAccount("az", provider: .azureDevOps)], now: now ?? world.now
        ))
    }

    // MARK: - Before the store: the run's own card

    func testCIRunningHasNoDeliveryCard() async throws {
        try await world.storeRuns([world.run("r1", startedMinutesAgo: 4)])

        let cards = await cards()

        XCTAssertTrue(cards.isEmpty, "the live run card says it")
    }

    func testCIRunningShowsTheLiveRunCardOnce() async throws {
        try await world.storeRuns([world.run("r1", startedMinutesAgo: 4)])

        let feed = await feed()

        XCTAssertEqual(feed.section(.live)?.cards.map(\.card.content.analyticsKind), ["pipeline_running"])
        XCTAssertEqual(feed.summary.liveCount, 1)
        if case .pipelineRun(let run, _, _)? = feed.section(.live)?.cards.first?.card.destination {
            XCTAssertEqual(run.id, "r1", "opens the run detail")
        } else {
            XCTFail("opens the run detail")
        }
    }

    func testWaitingForAStoreBuildIsTheFinishedRun() async throws {
        try await world.storeRuns([world.run("r1", startedMinutesAgo: 20, durationMinutes: 15)])
        let deliveries = await world.deliveries()
        XCTAssertEqual(deliveries.first?.state, .waitingForStore, "still in the grace window")

        let cards = await cards()
        let feed = await feed()

        XCTAssertTrue(cards.isEmpty, "no 'on its way to the stores' before a build shows up")
        XCTAssertNil(feed.section(.live))
        XCTAssertEqual(feed.section(.activity)?.cards.map(\.card.content.analyticsKind), ["pipeline_finished"])
    }

    func testCIFailedIsTheRunsFailedCard() async throws {
        try await world.storeRuns([world.run("r1", startedMinutesAgo: 20, durationMinutes: 6, conclusion: .failed)])

        let cards = await cards()
        let feed = await feed()

        XCTAssertTrue(cards.isEmpty, "no 'delivery failed' for a CI failure")
        XCTAssertEqual(feed.section(.attention)?.cards.map(\.card.content.analyticsKind), ["pipeline_failed"])
    }

    // MARK: - The store part

    func testProcessingIsLiveAndReplacesTheTestFlightCard() async throws {
        try await world.storeRuns([world.run("r1", startedMinutesAgo: 30, durationMinutes: 15)])
        try await world.storeBuilds([world.build("b2041", state: "PROCESSING", uploadedMinutesAgo: 18)])

        let cardAll = await cards()
        let card = try XCTUnwrap(cardAll.first)

        XCTAssertEqual(card.section, .live)
        XCTAssertEqual(card.content.analyticsKind, "delivery_processing")
        XCTAssertEqual(card.id, "today.delivery.az.\(world.repository.id).r1")
        XCTAssertTrue(card.supersedes.contains("testflight.a2.b2041"), "the TestFlight build card's key")
        if case .delivery(let delivery) = card.destination {
            XCTAssertEqual(delivery.run.id, "r1")
        } else {
            XCTFail("opens the tracker")
        }
    }

    func testABuildShowingUpWhileCIStillRunsTakesOverTheLiveRunCard() async throws {
        try await world.storeRuns([world.run("r1", startedMinutesAgo: 20)])
        try await world.storeBuilds([world.build("b2041", state: "PROCESSING", uploadedMinutesAgo: 2)])

        let feed = await feed()

        XCTAssertEqual(feed.section(.live)?.cards.map(\.card.content.analyticsKind), ["delivery_processing"],
                       "the delivery stands in for the live run card: the run shows once")
        XCTAssertEqual(feed.summary.liveCount, 1)
    }

    func testReadyIsLiveForAnHourThenActivity() async throws {
        try await world.storeRuns([world.run("r1", startedMinutesAgo: 60, durationMinutes: 20)])
        try await world.storeBuilds([world.build("b2041", state: "VALID", uploadedMinutesAgo: 45)], processedAt: world.minutes(-30))

        let fresh = await cards()
        XCTAssertEqual(fresh.map(\.section), [.live])
        XCTAssertEqual(fresh.first?.content.analyticsKind, "delivery_ready")

        let later = await cards(at: world.minutes(40))
        XCTAssertEqual(later.map(\.section), [.activity], "ready 70 minutes ago")

        let gone = await cards(at: world.minutes(60 * 25))
        XCTAssertTrue(gone.isEmpty, "a day later it leaves Today")
    }

    func testReadyReplacesTheFinishedRunsCard() async throws {
        try await world.storeRuns([world.run("r1", startedMinutesAgo: 60, durationMinutes: 20)])
        try await world.storeBuilds([world.build("b2041", state: "VALID", uploadedMinutesAgo: 45)], processedAt: world.minutes(-30))

        let feed = await feed()

        XCTAssertEqual(feed.section(.live)?.cards.map(\.card.content.analyticsKind), ["delivery_ready"])
        XCTAssertNil(feed.section(.activity), "the run's finished card is replaced")
    }

    func testFailedProcessingNeedsAttentionUntilSeen() async throws {
        try await world.storeRuns([world.run("r1", startedMinutesAgo: 40, durationMinutes: 15)])
        try await world.storeBuilds([world.build("b2041", state: "FAILED", uploadedMinutesAgo: 20)])

        let unseenAll = await cards()
        let unseen = try XCTUnwrap(unseenAll.first)
        XCTAssertEqual(unseen.section, .attention)
        XCTAssertEqual(unseen.content.analyticsKind, "delivery_failed")

        var read = TodayReadState.empty
        read.markSeen(unseen.id)
        let seen = await cards(readState: read)
        XCTAssertEqual(seen.map(\.section), [.activity])
    }

    func testTheFailedStateGetsItsOwnCardIdSoOpeningTheProcessingCardDoesNotHideIt() async throws {
        try await world.storeRuns([world.run("r1", startedMinutesAgo: 40, durationMinutes: 15)])
        try await world.storeBuilds([world.build("b2041", state: "PROCESSING", uploadedMinutesAgo: 20)])
        let processingAll = await cards()
        let processing = try XCTUnwrap(processingAll.first)
        var read = TodayReadState.empty
        read.markSeen(processing.id)

        try await world.storeBuilds([world.build("b2041", state: "FAILED", uploadedMinutesAgo: 20)])
        let failed = await cards(readState: read)

        XCTAssertEqual(failed.map(\.section), [.attention])
    }

    func testTheDeliveryCardReplacesThePipelineCardOfItsRunOnly() async throws {
        let delivered = world.run("r1", startedMinutesAgo: 40, durationMinutes: 15)
        let other = world.run("r0", branch: "feature/maps", startedMinutesAgo: 120, durationMinutes: 10, conclusion: .failed)
        try await world.storeRuns([delivered, other])
        try await world.storeBuilds([world.build("b2041", state: "FAILED", uploadedMinutesAgo: 20)])

        let feed = await feed()

        let attention = try XCTUnwrap(feed.section(.attention))
        XCTAssertEqual(attention.cards.map(\.card.content.analyticsKind).sorted(), ["delivery_failed", "pipeline_failed"],
                       "the delivery stands in for its run's card; the other run keeps its own")
        let pipeline = attention.cards.first { $0.card.content.analyticsKind == "pipeline_failed" }
        if case .pipelineRun(let item)? = pipeline?.card.content {
            XCTAssertEqual(item.run.id, "r0")
        }
        XCTAssertNil(feed.section(.activity), "r1's finished card is replaced")
    }

    func testASeenFailedDeliveryDoesNotBringBackThePipelineCard() async throws {
        let delivered = world.run("r1", startedMinutesAgo: 40, durationMinutes: 15)
        try await world.storeRuns([delivered])
        try await world.storeBuilds([world.build("b2041", state: "FAILED", uploadedMinutesAgo: 20)])
        let cardAll = await cards()
        let card = try XCTUnwrap(cardAll.first)
        var read = TodayReadState.empty
        read.markSeen(card.id)
        let pipeline = CodeHostTodayProvider.runCards(snapshot: CodeHostRepositorySnapshot(
            accountId: "az", repository: world.repository, runs: [delivered], pullRequests: [], tags: [], tagsFirstSeenAt: [:],
            fetchedAt: world.now), now: world.now)
        let seenAll = await cards(readState: read)
        let seen = try XCTUnwrap(seenAll.first)

        let feed = TodayFeedBuilder.build(TodayFixtures.input(pipeline + [seen]))

        XCTAssertNil(feed.section(.attention))
        XCTAssertEqual(feed.section(.activity)?.cards.map(\.card.content.analyticsKind), ["delivery_failed"],
                       "the finished pipeline card is replaced, whatever its section")
    }

    func testOnlyTheStorePartHasACard() {
        let run = world.run("r1", startedMinutesAgo: 4)
        func delivery(_ state: DeliveryState, run: CodePipelineRun) -> Delivery {
            Delivery(id: "d", accountId: "az", repository: world.repository, run: run, apps: [], link: .strongMatch, targets: [],
                     state: state, stages: [], endedAt: nil)
        }
        let failedRun = world.run("r1", startedMinutesAgo: 20, durationMinutes: 6, conclusion: .failed)
        let passedRun = world.run("r1", startedMinutesAgo: 20, durationMinutes: 6)

        XCTAssertFalse(DeliveryTodayProvider.hasCard(delivery(.running, run: run)))
        XCTAssertFalse(DeliveryTodayProvider.hasCard(delivery(.waitingForStore, run: passedRun)))
        XCTAssertFalse(DeliveryTodayProvider.hasCard(delivery(.failed, run: failedRun)))
        XCTAssertTrue(DeliveryTodayProvider.hasCard(delivery(.failed, run: passedRun)), "store processing failed")
        XCTAssertTrue(DeliveryTodayProvider.hasCard(delivery(.processing, run: passedRun)))
        XCTAssertTrue(DeliveryTodayProvider.hasCard(delivery(.ready, run: passedRun)))
    }

    func testFlagOffNoCards() async throws {
        try await world.storeRuns([world.run("r1", startedMinutesAgo: 30, durationMinutes: 15)])
        try await world.storeBuilds([world.build("b2041", state: "PROCESSING", uploadedMinutesAgo: 18)])
        let provider = DeliveryTodayProvider(storage: world.storage, featureFlags: .testing([.today: false, .azureDevOpsAccounts: true]))

        let cards = await provider.cards(context: TodayContext(now: world.now, accounts: [world.azure.id: world.azure]))

        XCTAssertTrue(cards.isEmpty)
    }

    func testTodayPollsWhileADeliveryIsInProgress() {
        let delivery = Delivery(id: "d", accountId: "az", repository: world.repository, run: world.run("r1", startedMinutesAgo: 4),
                                apps: [], link: .strongMatch, targets: [], state: .processing, stages: [], endedAt: nil)
        let card = TodayCard(id: "c", section: .live, priority: 1, date: world.now, source: TodaySource(provider: .azureDevOps, accountId: "az"),
                             dedupeKey: nil, content: .delivery(delivery), destination: .delivery(delivery))
        XCTAssertTrue(TodayViewModel.isLive(card))

        var ready = delivery
        ready.state = .ready
        let readyCard = TodayCard(id: "c", section: .live, priority: 1, date: world.now, source: card.source, dedupeKey: nil,
                                  content: .delivery(ready), destination: .delivery(ready))
        XCTAssertFalse(TodayViewModel.isLive(readyCard))
    }
}
