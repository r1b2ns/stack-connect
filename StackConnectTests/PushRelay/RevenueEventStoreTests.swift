import XCTest
@testable import StackConnect

/// `RevenueEventStore` (shared with the Notification Service Extension): the
/// revenue alerts this device received, in one small App Group file.
final class RevenueEventStoreTests: XCTestCase {

    private var folder: URL!
    private var store: RevenueEventStore!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("RevenueEventStoreTests-\(UUID().uuidString)")
        store = RevenueEventStore(fileURL: folder.appendingPathComponent(RevenueEventStore.fileName))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func event(_ id: String, provider: RevenueEventProvider = .appStore, accountId: String = "acc-1",
                       appId: String = "app-1", kind: RevenueEventKind = .newSubscription,
                       minutesAgo: Double = 0) -> RevenueEvent {
        RevenueEvent(id: id, provider: provider, accountId: accountId, appId: appId, kind: kind, productId: "pro.monthly",
                     price: 9990, currency: "USD", storefront: "USA", transactionId: "t-\(id)", isSandbox: false,
                     date: now.addingTimeInterval(-minutesAgo * 60))
    }

    // MARK: - Append

    func testAppendsAndReadsBackNewestFirst() throws {
        XCTAssertTrue(try store.append(event("a", minutesAgo: 10), now: now))
        XCTAssertTrue(try store.append(event("b", minutesAgo: 5), now: now))

        XCTAssertEqual(store.allEvents().map(\.id), ["b", "a"])
        XCTAssertEqual(store.allEvents().first, event("b", minutesAgo: 5))
    }

    func testAnIdAlreadyStoredIsSkipped() throws {
        XCTAssertTrue(try store.append(event("a"), now: now))
        XCTAssertFalse(try store.append(event("a", minutesAgo: 3), now: now))

        XCTAssertEqual(try store.append([event("a"), event("b"), event("b")], now: now), 1)
        XCTAssertEqual(store.allEvents().map(\.id).sorted(), ["a", "b"])
    }

    func testAppendingNothingWritesNothing() throws {
        XCTAssertEqual(try store.append([], now: now), 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(RevenueEventStore.fileName).path))
    }

    // MARK: - Prune and cap

    func testEventsOlderThanAMonthArePruned() throws {
        let old = event("old", minutesAgo: 31 * 24 * 60)
        let recent = event("recent", minutesAgo: 29 * 24 * 60)

        try store.append([old, recent], now: now)

        XCTAssertEqual(store.allEvents().map(\.id), ["recent"])
    }

    func testTheFileKeepsTheNewestEventsUpToTheCap() {
        let events = (0..<(RevenueEventStore.maxCount + 5)).map { event("e\($0)", minutesAgo: Double($0)) }

        let pruned = RevenueEventStore.pruned(events, now: now)

        XCTAssertEqual(pruned.count, RevenueEventStore.maxCount)
        XCTAssertEqual(pruned.first?.id, "e0")
        XCTAssertEqual(pruned.last?.id, "e\(RevenueEventStore.maxCount - 1)")
    }

    func testAppendingPastTheCapDropsTheOldest() throws {
        let events = (0..<RevenueEventStore.maxCount).map { event("e\($0)", minutesAgo: Double($0 + 1)) }
        try store.append(events, now: now)

        try store.append(event("newest"), now: now)

        let stored = store.allEvents()
        XCTAssertEqual(stored.count, RevenueEventStore.maxCount)
        XCTAssertEqual(stored.first?.id, "newest")
        XCTAssertFalse(stored.contains { $0.id == "e\(RevenueEventStore.maxCount - 1)" })
    }

    // MARK: - Read

    func testReadsTheEventsOfOneAppOfOneStore() throws {
        try store.append([
            event("mine"),
            event("other-app", appId: "app-2"),
            event("other-account", accountId: "acc-2"),
            event("play", provider: .googlePlay)
        ], now: now)

        XCTAssertEqual(store.events(provider: .appStore, accountId: "acc-1", appId: "app-1").map(\.id), ["mine"])
        XCTAssertEqual(store.events(provider: .googlePlay, accountId: "acc-1", appId: "app-1").map(\.id), ["play"])
    }

    func testAMissingOrCorruptFileIsNoEvent() throws {
        XCTAssertTrue(store.allEvents().isEmpty)

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: folder.appendingPathComponent(RevenueEventStore.fileName))

        XCTAssertTrue(store.allEvents().isEmpty)
        XCTAssertTrue(try store.append(event("a"), now: now), "A corrupt file is replaced on the next write")
        XCTAssertEqual(store.allEvents().map(\.id), ["a"])
    }

    func testWithoutAContainerNothingIsReadNorWritten() throws {
        let none = RevenueEventStore(fileURL: nil)

        XCTAssertEqual(try none.append([event("a")], now: now), 0)
        XCTAssertTrue(none.allEvents().isEmpty)
    }

    func testRemovesTheEventsOfAnAccount() throws {
        try store.append([event("a"), event("b", accountId: "acc-2")], now: now)

        try store.removeEvents(accountId: "acc-1")

        XCTAssertEqual(store.allEvents().map(\.id), ["b"])
    }

    func testTheFileLivesNextToTheHookDirectories() {
        XCTAssertEqual(RevenueEventStore.defaultFileURL?.deletingLastPathComponent(),
                       AppStoreRevenueHookDirectory.defaultFileURL?.deletingLastPathComponent())
    }

    // MARK: - Kinds

    func testTestAndUnknownAlertsAreNeverStoredKinds() {
        XCTAssertNil(RevenueEventKind(.test))
        XCTAssertNil(RevenueEventKind(.unknown))
        XCTAssertEqual(RevenueEventKind(.newSubscription), .newSubscription)
        XCTAssertEqual(RevenueEventKind(.renewal), .renewal)
        XCTAssertEqual(RevenueEventKind(.purchase), .purchase)
        XCTAssertEqual(RevenueEventKind(.refund), .refund)
        XCTAssertEqual(RevenueEventKind(.cancellation), .cancellation)
        XCTAssertEqual(RevenueEventKind(.billingProblem), .billingProblem)
    }

    func testOnlySalesBringMoneyIn() {
        XCTAssertEqual(RevenueEventKind.allCases.filter(\.isSale), [.newSubscription, .renewal, .purchase])
        XCTAssertEqual(RevenueEventKind.refund.sign, -1)
        XCTAssertEqual(RevenueEventKind.cancellation.sign, 0)
        XCTAssertEqual(RevenueEventKind.billingProblem.sign, 0)
    }
}
