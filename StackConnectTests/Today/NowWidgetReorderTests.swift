import StackProtocols
import XCTest
@testable import StackConnect

/// Drag to reorder and VoiceOver Move up / Move down (plan `now-tab.md` §4,
/// task C2): the order changes, is saved, and `now_widget_moved` carries the
/// indexes.
@MainActor
final class NowWidgetReorderTests: XCTestCase {

    private typealias F = TodayFixtures

    private var storage: MockPersistentStorable!
    private var analytics: MockAnalyticsTracker!

    override func setUp() async throws {
        storage = MockPersistentStorable()
        analytics = MockAnalyticsTracker()
        try await storage.save(F.account(), id: "acc")
    }

    private func loadedSUT() async -> TodayViewModel {
        let provider = StubTodayProvider()
        provider.cards = TodaySection.allCases.map { F.card("\($0)", section: $0) }
        let sut = TodayViewModel(storage: storage, providers: [provider], sync: MockTodaySync(),
                                 connectivity: MockConnectivityProviding(online: true), analytics: analytics,
                                 now: { F.now }, syncChangeDebounce: .milliseconds(1))
        await sut.appeared()
        return sut
    }

    private func id(_ kind: NowWidgetKind, in sut: TodayViewModel) throws -> UUID {
        try XCTUnwrap(sut.uiState.layout.widgets.first { $0.kind == kind }?.id)
    }

    private func waitForStoredKinds(_ kinds: [NowWidgetKind], file: StaticString = #filePath, line: UInt = #line) async {
        var stored: [NowWidgetKind]?
        for _ in 0..<100 {
            stored = try? await storage.fetch(NowWidgetLayout.self, id: NowWidgetLayoutStore.storageId)?.kinds
            if stored == kinds { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Stored layout is \(String(describing: stored)), expected \(kinds)", file: file, line: line)
    }

    private func lastMove() throws -> [String: AnalyticsValue] {
        try XCTUnwrap(analytics.actions(of: .nowWidgetMoved).last).parameters
    }

    // Default: [live, attention, numbers, activity, reviews]

    func testDraggingDownTakesTheTargetsPlaceSavesAndTracks() async throws {
        let sut = await loadedSUT()
        sut.enterEditMode()

        XCTAssertTrue(sut.moveWidget(id: try id(.live, in: sut), onto: try id(.activity, in: sut)))

        XCTAssertEqual(sut.uiState.layout.kinds, [.attention, .numbers, .activity, .live, .reviews])
        XCTAssertEqual(sut.uiState.widgets.map(\.kind), [.attention, .numbers, .activity, .live, .reviews], "Now follows")
        await waitForStoredKinds([.attention, .numbers, .activity, .live, .reviews])
        let parameters = try lastMove()
        XCTAssertEqual(parameters["kind"], .string("live"))
        XCTAssertEqual(parameters["from_index"], .int(0))
        XCTAssertEqual(parameters["to_index"], .int(3))
        XCTAssertEqual(parameters["screen_name"], .string("today"))
    }

    func testDraggingUpTakesTheTargetsPlace() async throws {
        let sut = await loadedSUT()

        XCTAssertTrue(sut.moveWidget(id: try id(.reviews, in: sut), onto: try id(.attention, in: sut)))

        XCTAssertEqual(sut.uiState.layout.kinds, [.live, .reviews, .attention, .numbers, .activity])
        await waitForStoredKinds([.live, .reviews, .attention, .numbers, .activity])
        let parameters = try lastMove()
        XCTAssertEqual(parameters["kind"], .string("reviews"))
        XCTAssertEqual(parameters["from_index"], .int(4))
        XCTAssertEqual(parameters["to_index"], .int(1))
    }

    func testADropOnItselfOrAnUnknownWidgetChangesNothing() async throws {
        let sut = await loadedSUT()
        let live = try id(.live, in: sut)

        XCTAssertFalse(sut.moveWidget(id: live, onto: live))
        XCTAssertFalse(sut.moveWidget(id: UUID(), onto: live))
        XCTAssertFalse(sut.moveWidget(id: live, onto: UUID()))

        XCTAssertEqual(sut.uiState.layout.kinds, NowWidgetLayout.defaultKinds)
        XCTAssertTrue(analytics.actions(of: .nowWidgetMoved).isEmpty)
    }

    func testVoiceOverMovesOnePlaceAndStopsAtTheEnds() async throws {
        let sut = await loadedSUT()

        XCTAssertTrue(sut.moveWidget(id: try id(.numbers, in: sut), by: -1))
        XCTAssertEqual(sut.uiState.layout.kinds, [.live, .numbers, .attention, .activity, .reviews])
        XCTAssertEqual(try lastMove()["from_index"], .int(2))
        XCTAssertEqual(try lastMove()["to_index"], .int(1))

        XCTAssertTrue(sut.moveWidget(id: try id(.numbers, in: sut), by: 1))
        XCTAssertEqual(sut.uiState.layout.kinds, NowWidgetLayout.defaultKinds)

        XCTAssertFalse(sut.moveWidget(id: try id(.live, in: sut), by: -1), "Already first")
        XCTAssertFalse(sut.moveWidget(id: try id(.reviews, in: sut), by: 1), "Already last")
        XCTAssertEqual(analytics.actions(of: .nowWidgetMoved).count, 2)
        await waitForStoredKinds(NowWidgetLayout.defaultKinds)
    }

    func testMovesCountAsEditModeChanges() async throws {
        let sut = await loadedSUT()
        sut.enterEditMode()

        sut.moveWidget(id: try id(.reviews, in: sut), onto: try id(.live, in: sut))
        sut.moveWidget(id: try id(.live, in: sut), by: 1)
        sut.exitEditMode()

        XCTAssertEqual(analytics.actions(of: .nowEditModeExited).first?.parameters["changes"], .int(2))
    }
}
