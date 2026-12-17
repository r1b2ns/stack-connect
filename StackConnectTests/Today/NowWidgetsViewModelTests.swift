import StackProtocols
import XCTest
@testable import StackConnect

/// The Widgets gallery (plan `now-tab.md` §4, task C3): sections, Add,
/// Remove only after confirmation, the entries' button state and the
/// events. Runs against the real `TodayViewModel` as the editor.
@MainActor
final class NowWidgetsViewModelTests: XCTestCase {

    private typealias F = TodayFixtures

    private var storage: MockPersistentStorable!
    private var analytics: MockAnalyticsTracker!
    private var now: TodayViewModel!

    override func setUp() async throws {
        storage = MockPersistentStorable()
        analytics = MockAnalyticsTracker()
        try await storage.save(F.account(), id: "acc")
        let provider = StubTodayProvider()
        provider.cards = (0..<6).map { F.card("l\($0)", section: .live, minutesAgo: Double($0 + 1)) }
            + [F.card("n", section: .numbers)]
        now = TodayViewModel(storage: storage, providers: [provider], sync: MockTodaySync(),
                             connectivity: MockConnectivityProviding(online: true), analytics: MockAnalyticsTracker(),
                             now: { F.now }, syncChangeDebounce: .milliseconds(1))
        await now.appeared()
    }

    private func makeSUT(source: NowWidgetsSource = .toolbar) -> NowWidgetsViewModel {
        NowWidgetsViewModel(source: source, editor: now, analytics: analytics)
    }

    private func entry(_ kind: NowWidgetKind, in sut: NowWidgetsViewModel) throws -> NowWidgetGalleryEntry {
        try XCTUnwrap(sut.uiState.sections.flatMap(\.entries).first { $0.kind == kind })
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

    // MARK: Sections

    func testOnlyGroupsWithAnOfferedKindShowWithLiveFirst() {
        let sut = makeSUT()

        XCTAssertEqual(sut.uiState.sections.map(\.group), [.essentials, .stores, .growth], "Code and Projects wait for their Phase D task")
        XCTAssertEqual(sut.uiState.sections.first?.entries.map(\.kind), [.live, .attention, .numbers, .activity, .reviews])
    }

    func testEveryKindIsInExactlyOneGroup() {
        let grouped = NowWidgetGalleryGroup.allCases.flatMap(\.kinds)
        XCTAssertEqual(grouped.count, Set(grouped).count)
        XCTAssertEqual(Set(grouped), Set(NowWidgetKind.allCases))
    }

    func testAKindTurnedOnLaterShowsItsGroup() {
        // Pure builder: every group shows once one of its kinds is offered.
        let sections = NowWidgetsViewModel.sections(layout: .makeDefault(), feed: .empty)
        XCTAssertTrue(sections.allSatisfy { !$0.entries.isEmpty })
        XCTAssertTrue(sections.flatMap(\.entries).allSatisfy { $0.kind.isAvailable })
    }

    func testPreviewsAreBuiltFromTheUsersDataAndShowTwoItems() throws {
        let sut = makeSUT()

        let live = try entry(.live, in: sut)
        XCTAssertEqual(live.preview?.total, 6, "The real section: See all keeps the full count")
        XCTAssertEqual(live.preview?.section?.cards.prefix(NowFeedWidgetView.previewItemCount).count, 2)
        XCTAssertNotNil(try entry(.numbers, in: sut).preview)
        XCTAssertNil(try entry(.reviews, in: sut).preview, "Nothing to show yet")
    }

    // MARK: Button state

    func testKindsOnNowShowRemoveTheOthersAdd() async throws {
        let first = try XCTUnwrap(now.widgetLayout.widgets.first { $0.kind == .numbers })
        now.removeWidget(id: first.id)

        let sut = makeSUT()

        XCTAssertTrue(try entry(.live, in: sut).isOnNow)
        XCTAssertFalse(try entry(.numbers, in: sut).isOnNow)
    }

    // MARK: Add

    func testAddAppendsSavesSwitchesToRemoveAndTracks() async throws {
        let numbers = try XCTUnwrap(now.widgetLayout.widgets.first { $0.kind == .numbers })
        now.removeWidget(id: numbers.id)
        let sut = makeSUT(source: .editMode)

        sut.add(.numbers)

        XCTAssertEqual(now.widgetLayout.kinds, [.live, .attention, .activity, .reviews, .numbers])
        XCTAssertTrue(try entry(.numbers, in: sut).isOnNow)
        await waitForStoredKinds([.live, .attention, .activity, .reviews, .numbers])
        let event = try XCTUnwrap(analytics.actions(of: .nowWidgetAdded).first)
        XCTAssertEqual(event.parameters["kind"], .string("numbers"))
        XCTAssertEqual(event.parameters["source"], .string("edit_mode"))
        XCTAssertEqual(event.parameters["screen_name"], .string("now_widgets"))
    }

    func testAddingAKindAlreadyOnNowDoesNothing() {
        let sut = makeSUT()

        sut.add(.live)

        XCTAssertEqual(now.widgetLayout.kinds, NowWidgetLayout.defaultKinds)
        XCTAssertTrue(analytics.actions(of: .nowWidgetAdded).isEmpty)
    }

    // MARK: Remove

    func testRemoveOnlyAsksFirst() throws {
        let sut = makeSUT()

        sut.askToRemove(.attention)

        let removal = try XCTUnwrap(sut.uiState.pendingRemoval)
        XCTAssertEqual(removal.kind, .attention)
        XCTAssertEqual(removal.source, .gallery)
        XCTAssertEqual(now.widgetLayout.kinds, NowWidgetLayout.defaultKinds)
        XCTAssertTrue(try entry(.attention, in: sut).isOnNow)
    }

    func testConfirmedRemovalTakesItOffSwitchesBackToAddAndTracks() async throws {
        let sut = makeSUT()
        sut.askToRemove(.attention)
        let removal = try XCTUnwrap(sut.uiState.pendingRemoval)

        sut.clearPendingRemoval()
        sut.confirmRemoval(removal)

        XCTAssertNil(sut.uiState.pendingRemoval)
        XCTAssertEqual(now.widgetLayout.kinds, [.live, .numbers, .activity, .reviews])
        XCTAssertFalse(try entry(.attention, in: sut).isOnNow, "The entry shows Add again")
        await waitForStoredKinds([.live, .numbers, .activity, .reviews])
        let event = try XCTUnwrap(analytics.actions(of: .nowWidgetRemoved).first)
        XCTAssertEqual(event.parameters["kind"], .string("attention"))
        XCTAssertEqual(event.parameters["source"], .string("gallery"))
        XCTAssertEqual(event.parameters["screen_name"], .string("now_widgets"))
    }

    func testCancelledRemovalKeepsItAndTracks() throws {
        let sut = makeSUT()
        sut.askToRemove(.live)
        let removal = try XCTUnwrap(sut.uiState.pendingRemoval)

        sut.clearPendingRemoval()
        sut.cancelRemoval(removal)

        XCTAssertEqual(now.widgetLayout.kinds, NowWidgetLayout.defaultKinds)
        XCTAssertTrue(try entry(.live, in: sut).isOnNow)
        XCTAssertTrue(analytics.actions(of: .nowWidgetRemoved).isEmpty)
        XCTAssertEqual(analytics.actions(of: .nowWidgetRemoveCancelled).first?.parameters["source"], .string("gallery"))
    }

    func testRemovingEverythingFromTheGalleryShowsNowsEmptyState() throws {
        let sut = makeSUT()

        for kind in NowWidgetLayout.defaultKinds {
            sut.askToRemove(kind)
            sut.confirmRemoval(try XCTUnwrap(sut.uiState.pendingRemoval))
        }

        XCTAssertTrue(now.uiState.showsEmptyLayout)
        XCTAssertTrue(sut.uiState.sections.flatMap(\.entries).allSatisfy { !$0.isOnNow })
    }

    // MARK: Opening

    func testOpeningIsTrackedOnceWithItsSource() {
        let sut = makeSUT(source: .emptyState)

        sut.appeared()
        sut.appeared()

        XCTAssertEqual(analytics.actions(of: .nowWidgetsOpened).count, 1)
        XCTAssertEqual(analytics.actions(of: .nowWidgetsOpened).first?.parameters["source"], .string("empty_state"))
        XCTAssertEqual(analytics.actions(of: .nowWidgetsOpened).first?.parameters["screen_name"], .string("now_widgets"))
    }

    func testThePresentationGoesThroughTheCoordinator() {
        let coordinator = HomeCoordinator()

        coordinator.presentNowWidgets(source: .toolbar)
        XCTAssertEqual(coordinator.nowWidgetsRequest?.source, .toolbar)

        coordinator.dismissNowWidgets()
        XCTAssertNil(coordinator.nowWidgetsRequest)
    }
}
