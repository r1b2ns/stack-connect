import UniformTypeIdentifiers
import XCTest
@testable import StackConnect

/// Code review fixes, group 2: a cancelled swipe no longer blocks taps,
/// edit mode is reachable without a long press (VoiceOver, the gallery),
/// nothing reacts to taps in edit mode, and a dragged widget carries a
/// private type.
@MainActor
final class NowGestureAndEditAccessTests: XCTestCase {

    private typealias F = TodayFixtures

    // MARK: Swipe gate

    private final class Clock {
        var now = F.now
    }

    func testACancelledSwipeFreesTapsOnceSettled() {
        let clock = Clock()
        let gate = NowSwipeTapGate(now: { clock.now })
        XCTAssertTrue(gate.dragChanged(CGSize(width: -40, height: 2)))
        XCTAssertFalse(gate.allowsTap, "Dragging")

        // The system cancelled the drag: `onEnded` never runs.
        XCTAssertTrue(gate.dragInterrupted())
        XCTAssertFalse(gate.isDragging)
        XCTAssertNil(gate.isHorizontal)
        clock.now = clock.now.addingTimeInterval(NowSwipeTapGate.settleInterval + 0.01)

        XCTAssertTrue(gate.allowsTap, "Taps work again after a cancelled drag")
    }

    func testAnInterruptionWithoutADragChangesNothing() {
        let gate = NowSwipeTapGate(now: { F.now })

        XCTAssertFalse(gate.dragInterrupted())
        XCTAssertTrue(gate.allowsTap)
    }

    func testAVerticalDragDoesNotSwipeAndEndsClean() {
        let gate = NowSwipeTapGate(now: { F.now })

        XCTAssertFalse(gate.dragChanged(CGSize(width: 3, height: 60)))
        XCTAssertFalse(gate.dragEnded(), "Not a swipe")
        XCTAssertNil(gate.isHorizontal)
        XCTAssertTrue(gate.allowsTap)
    }

    func testAnEndedSwipeHoldsTapsOnlyForTheSettleInterval() {
        let clock = Clock()
        let gate = NowSwipeTapGate(now: { clock.now })
        _ = gate.dragChanged(CGSize(width: -40, height: 0))

        XCTAssertTrue(gate.dragEnded())
        XCTAssertFalse(gate.allowsTap)
        clock.now = clock.now.addingTimeInterval(NowSwipeTapGate.settleInterval + 0.01)
        XCTAssertTrue(gate.allowsTap)
    }

    func testResetClearsADragUnderWay() {
        let gate = NowSwipeTapGate(now: { F.now })
        _ = gate.dragChanged(CGSize(width: -40, height: 0))

        gate.reset()

        XCTAssertFalse(gate.isDragging)
        XCTAssertFalse(gate.isOpen)
    }

    // MARK: Edit mode access

    private func loadedSUT(sync: MockTodaySync = MockTodaySync(), analytics: MockAnalyticsTracker) async throws -> TodayViewModel {
        let storage = MockPersistentStorable()
        try await storage.save(F.account(), id: "acc")
        let provider = StubTodayProvider()
        provider.cards = [F.card("l0", section: .live)]
        let sut = TodayViewModel(storage: storage, providers: [provider], sync: sync,
                                 connectivity: MockConnectivityProviding(online: true), analytics: analytics,
                                 widgetDataReader: StubNowWidgetDataReader(), now: { F.now }, syncChangeDebounce: .milliseconds(1))
        await sut.appeared()
        return sut
    }

    func testVoiceOverAndTheGalleryEnterEditModeWithTheirSource() async throws {
        let analytics = MockAnalyticsTracker()
        let sut = try await loadedSUT(analytics: analytics)

        sut.enterEditMode(source: .voiceOver)
        XCTAssertTrue(sut.uiState.isEditing)
        sut.exitEditMode()
        sut.enterEditMode(source: .gallery)

        let sources = analytics.actions(of: .nowEditModeEntered).map { $0.parameters["source"] }
        XCTAssertEqual(sources, [.string("voiceover"), .string("gallery")])
    }

    func testRetryDoesNothingInEditMode() async throws {
        let sync = MockTodaySync()
        let sut = try await loadedSUT(sync: sync, analytics: MockAnalyticsTracker())
        let before = sync.triggers.count

        sut.enterEditMode()
        sut.retry()
        XCTAssertEqual(sync.triggers.count, before, "Nothing reacts to taps in edit mode")

        sut.exitEditMode()
        sut.retry()
        XCTAssertEqual(sync.triggers.count, before + 1)
    }

    func testTheVoiceOverHintNamesTheActionsNotDragging() {
        XCTAssertEqual(NowEditCopy.widgetHint(voiceOver: false), NowEditCopy.hint)
        XCTAssertEqual(NowEditCopy.widgetHint(voiceOver: true), NowEditCopy.voiceOverHint)
        XCTAssertNotEqual(NowEditCopy.voiceOverHint, NowEditCopy.hint)
    }

    // MARK: Drag payload

    func testADraggedWidgetIsAPrivateTypeNotText() throws {
        let type = UTType.nowWidget
        XCTAssertEqual(type.identifier, "zeroSixteen.stackconnect.now-widget")
        XCTAssertFalse(type.conforms(to: .text), "Text dropped from elsewhere can't be taken for a widget")

        let item = NowWidgetDragItem(id: UUID())
        let decoded = try JSONDecoder().decode(NowWidgetDragItem.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(decoded, item)
    }
}
