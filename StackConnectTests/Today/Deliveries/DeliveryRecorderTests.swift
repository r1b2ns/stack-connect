import XCTest
@testable import StackConnect

/// `DeliveryRecorder`: the delivery memory and the "fake push" sent once
/// when a delivery ends (plan `today.md` §7).
@MainActor
final class DeliveryRecorderTests: XCTestCase {

    private var world: DeliveryWorld!
    private var notifier: SpyDeliveryNotifier!

    override func setUp() async throws {
        world = DeliveryWorld()
        try await world.seed()
        notifier = SpyDeliveryNotifier()
    }

    private func makeSUT(flags: FeatureFlags? = nil) -> DeliveryRecorder {
        DeliveryRecorder(storage: world.storage, featureFlags: flags ?? world.flags, notifier: notifier,
                         now: { [unowned self] in self.world.now })
    }

    private func memory() async throws -> DeliveryMemory? {
        try await world.storage.fetch(DeliveryMemory.self, id: DeliveryMemory.storageId)
    }

    /// `Delivery.id` of run r1.
    private var deliveryId: String { Delivery.id(accountId: world.azure.id, repositoryId: world.repository.id, runId: "r1") }

    /// Runs the first record (nothing stored yet) so later ends are news.
    private func initialized() async -> DeliveryRecorder {
        let sut = makeSUT()
        await sut.record(notifies: false)
        return sut
    }

    func testTheFirstRecordNeverNotifiesDeliveriesThatAlreadyEnded() async throws {
        try await world.storeRuns([world.run("r1", startedMinutesAgo: 20, durationMinutes: 6, conclusion: .failed)])

        let notified = await makeSUT().record(notifies: true)

        XCTAssertTrue(notified.isEmpty)
        XCTAssertTrue(notifier.notified.isEmpty)
        let stored = try await memory()
        XCTAssertEqual(stored?.initializedAt, world.now)
        XCTAssertNotNil(stored?.endedDeliveries[deliveryId], "remembered: never notified later")
    }

    func testAReadyDeliveryIsNotifiedOnce() async throws {
        let sut = await initialized()
        try await world.storeRuns([world.run("r1", startedMinutesAgo: 60, durationMinutes: 20)])
        try await world.storeBuilds([world.build("b2041", state: "VALID", uploadedMinutesAgo: 45)], processedAt: world.minutes(-30))

        let first = await sut.record(notifies: true)
        let second = await sut.record(notifies: true)

        XCTAssertEqual(first.map(\.state), [.ready])
        XCTAssertTrue(second.isEmpty, "never twice")
        XCTAssertEqual(notifier.notified.count, 1)
        XCTAssertEqual(notifier.notified.first?.first?.targets.first?.build.buildNumber, "2041")
    }

    func testAFailedDeliveryIsNotified() async throws {
        let sut = await initialized()
        try await world.storeRuns([world.run("r1", startedMinutesAgo: 20, durationMinutes: 6, conclusion: .failed)])

        let notified = await sut.record(notifies: true)

        XCTAssertEqual(notified.map(\.state), [.failed])
    }

    func testAnEndSeenInTheForegroundIsNeverNotifiedLater() async throws {
        let sut = await initialized()
        try await world.storeRuns([world.run("r1", startedMinutesAgo: 20, durationMinutes: 6, conclusion: .failed)])

        await sut.record(notifies: false)
        let later = await sut.record(notifies: true)

        XCTAssertTrue(later.isEmpty)
        XCTAssertTrue(notifier.notified.isEmpty)
    }

    func testADeliveryInProgressIsNotNotified() async throws {
        let sut = await initialized()
        try await world.storeRuns([world.run("r1", startedMinutesAgo: 4)])

        let notified = await sut.record(notifies: true)

        XCTAssertTrue(notified.isEmpty)
        let stored = try await memory()
        XCTAssertNil(stored?.endedDeliveries[deliveryId])
    }

    func testAnOldEndIsNotNews() async throws {
        let sut = await initialized()
        try await world.storeRuns([world.run("r1", startedMinutesAgo: 8 * 60, durationMinutes: 6, conclusion: .failed)])

        let notified = await sut.record(notifies: true)

        XCTAssertTrue(notified.isEmpty)
    }

    func testMatchesAreRemembered() async throws {
        let sut = await initialized()
        let run = world.run("r1", startedMinutesAgo: 30, durationMinutes: 10)
        try await world.storeRuns([run])
        try await world.storeBuilds([world.build("b2041", state: "PROCESSING", uploadedMinutesAgo: 18)])

        await sut.record(notifies: false)

        let memoryValue = try await memory()
        let stored = try XCTUnwrap(memoryValue)
        XCTAssertEqual(stored.matchedRuns[DeliveryMemory.runKey(repositoryId: world.repository.id, runId: "r1")], world.now)
        XCTAssertEqual(stored.matchedWorkflowBranches[DeliveryMemory.workflowBranchKey(repositoryId: world.repository.id, run: run)], world.now)
        XCTAssertEqual(stored.matchedRepositories[world.repository.id], world.now)
        XCTAssertEqual(stored.matchedApps["asc.asc.a2"], world.now)
    }

    func testNothingWithTodayOff() async throws {
        try await world.storeRuns([world.run("r1", startedMinutesAgo: 20, durationMinutes: 6, conclusion: .failed)])

        await makeSUT(flags: .testing([.today: false, .azureDevOpsAccounts: true])).record(notifies: true)

        let stored = try await memory()
        XCTAssertNil(stored)
    }
}

@MainActor
final class SpyDeliveryNotifier: DeliveryNotifying {
    private(set) var notified: [[Delivery]] = []

    func notifyEnded(_ deliveries: [Delivery]) async {
        notified.append(deliveries)
    }
}

@MainActor
final class SpyDeliveryRecorder: DeliveryRecording {
    /// `notifies` of each call.
    private(set) var calls: [Bool] = []

    @discardableResult
    func record(notifies: Bool) async -> [Delivery] {
        calls.append(notifies)
        return []
    }
}
