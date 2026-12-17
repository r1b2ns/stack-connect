import UniformTypeIdentifiers
import XCTest
@testable import StackConnect

/// Code review fixes, group 2: dismissal uses the system's context menu and
/// swipe actions, edit mode is reachable without a long press (VoiceOver, the gallery),
/// nothing reacts to taps in edit mode, and a dragged widget carries a
/// private type.
@MainActor
final class NowGestureAndEditAccessTests: XCTestCase {

    private typealias F = TodayFixtures

    // MARK: Native dismissal

    /// The hand-built swipe (and its tap gate) gave way to the system's
    /// context menu (Now) and swipe actions (full lists).
    func testOnlyLiveAndNeedsAttentionCardsHaveTheDismissContextMenu() {
        for kind in NowWidgetKind.allCases {
            XCTAssertEqual(kind.hasDismissibleCards, kind == .live || kind == .attention, "\(kind)")
        }
    }

    func testTheDismissAndEditModeSourcesAreTracked() {
        XCTAssertEqual(NowDismissMethod.swipe.rawValue, "swipe")
        XCTAssertEqual(NowDismissMethod.contextMenu.rawValue, "context_menu")
        XCTAssertEqual(NowDismissMethod.voiceover.rawValue, "voiceover")
        XCTAssertEqual(NowEditModeSource.contextMenu.rawValue, "context_menu")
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
