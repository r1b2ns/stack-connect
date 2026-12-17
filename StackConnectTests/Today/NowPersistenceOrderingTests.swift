import Combine
import XCTest
@testable import StackConnect

/// Code review fixes, group 1: the layout and the read state are saved in
/// the order they were changed, the stored layout is never overwritten by
/// an edit made before it was read (or after a failed read), and a reload
/// asked while a build ends is not lost.
@MainActor
final class NowPersistenceOrderingTests: XCTestCase {

    private typealias F = TodayFixtures

    private var storage: MockPersistentStorable!
    private var provider: StubTodayProvider!

    override func setUp() async throws {
        storage = MockPersistentStorable()
        provider = StubTodayProvider()
        try await storage.save(F.account(), id: "acc")
        provider.cards = [F.card("l0", section: .live), F.card("att", section: .attention, provider: .github)]
    }

    private func makeNow(layoutStore: NowWidgetLayoutStoring? = nil, readStateStore: TodayReadStateStoring? = nil,
                         queue: TodayReadStateQueue? = nil) -> TodayViewModel {
        TodayViewModel(storage: storage, readStateStore: readStateStore, layoutStore: layoutStore, readStateQueue: queue,
                       providers: [provider], sync: MockTodaySync(), connectivity: MockConnectivityProviding(online: true),
                       analytics: MockAnalyticsTracker(), widgetDataReader: StubNowWidgetDataReader(),
                       now: { F.now }, syncChangeDebounce: .milliseconds(1))
    }

    private func card(_ id: String, in sut: TodayViewModel) throws -> TodayFeedCard {
        try XCTUnwrap(sut.uiState.feed.sections.flatMap(\.allCards).first { $0.id == id })
    }

    // MARK: Layout

    func testLayoutSavesLandInTheOrderTheyWereMade() async throws {
        let store = ControlledLayoutStore()
        let sut = makeNow(layoutStore: store)
        await sut.appeared()
        let first = try XCTUnwrap(sut.uiState.layout.widgets.first)
        // The first save is slow: unordered saves would store it last.
        store.saveDelays = [.milliseconds(150)]

        XCTAssertTrue(sut.removeWidget(id: first.id))
        XCTAssertTrue(sut.addWidget(.releaseRadar, target: nil))
        await sut.pendingLayoutSave?.value

        XCTAssertEqual(store.saved.count, 2)
        XCTAssertEqual(store.saved.last, sut.uiState.layout, "The latest layout is the one stored")
    }

    func testNothingCanChangeTheLayoutBeforeTheStoredOneIsRead() async throws {
        let custom = NowWidgetLayout(widgets: [NowWidgetConfiguration(kind: .reviews)])
        let store = ControlledLayoutStore(stored: custom)
        store.loadDelay = .milliseconds(200)
        let sut = makeNow(layoutStore: store)

        let appearing = Task { await sut.appeared() }
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertFalse(sut.uiState.canEditLayout)
        XCTAssertFalse(sut.addWidget(.releaseRadar, target: nil), "The gallery can't add before the read")
        sut.enterEditMode()
        XCTAssertFalse(sut.uiState.isEditing, "Edit mode waits for the stored layout")
        await appearing.value

        XCTAssertTrue(sut.uiState.canEditLayout)
        XCTAssertEqual(sut.uiState.layout, custom, "The stored layout wins")
        XCTAssertTrue(store.saved.isEmpty, "Nothing was saved over it")
    }

    func testAFailedReadNeverSavesTheDefaultOverTheStoredLayout() async throws {
        let custom = NowWidgetLayout(widgets: [NowWidgetConfiguration(kind: .reviews)])
        let store = ControlledLayoutStore(stored: custom)
        store.failsLoad = true
        let sut = makeNow(layoutStore: store)
        await sut.appeared()

        XCTAssertFalse(sut.uiState.canEditLayout)
        XCTAssertEqual(sut.uiState.layout.kinds, NowWidgetLayout.defaultKinds, "The default shows meanwhile")
        XCTAssertFalse(sut.removeWidget(id: try XCTUnwrap(sut.uiState.layout.widgets.first).id))
        sut.enterEditMode()
        XCTAssertFalse(sut.uiState.isEditing)
        XCTAssertTrue(store.saved.isEmpty)

        // The next load reads it again.
        store.failsLoad = false
        await sut.load()

        XCTAssertTrue(sut.uiState.canEditLayout)
        XCTAssertEqual(sut.uiState.layout, custom)
    }

    func testNothingStoredGivesTheDefaultAndEditing() async {
        let sut = makeNow(layoutStore: ControlledLayoutStore())
        await sut.appeared()

        XCTAssertTrue(sut.uiState.canEditLayout)
        XCTAssertEqual(sut.uiState.layout.kinds, NowWidgetLayout.defaultKinds)
    }

    // MARK: Read state

    func testOpeningACardDoesNotDropADismissalSavedMeanwhile() async throws {
        let store = SlowReadStateStore(storage: storage)
        let sut = makeNow(readStateStore: store, queue: TodayReadStateQueue())
        await sut.appeared()
        await sut.pendingReadStateWrite?.value
        // The "seen" write reads slowly: unqueued, it would save a state
        // without the dismissal that landed meanwhile.
        store.loadDelays = [.milliseconds(150)]

        sut.open(try card("l0", in: sut))
        sut.dismiss(try card("att", in: sut), method: .contextMenu)
        await sut.pendingReadStateWrite?.value

        let stored = await TodayReadStateStore(storage: storage).load()
        XCTAssertEqual(stored.dismissedCardIds, ["att"])
        XCTAssertTrue(stored.hasSeen("l0"))
    }

    func testReappearingAfterADismissalDoesNotBringTheCardBack() async throws {
        let store = SlowReadStateStore(storage: storage)
        let sut = makeNow(readStateStore: store, queue: TodayReadStateQueue())
        await sut.appeared()
        await sut.pendingReadStateWrite?.value
        store.loadDelays = [.milliseconds(150)]

        sut.dismiss(try card("att", in: sut), method: .contextMenu)
        await sut.reappeared()

        XCTAssertNil(sut.uiState.feed.section(.attention), "The dismissed card stays gone")
    }

    func testTheFullListAndNowShareOneQueue() async throws {
        let store = SlowReadStateStore(storage: storage)
        let queue = TodayReadStateQueue()
        let sut = makeNow(readStateStore: store, queue: queue)
        await sut.appeared()
        await sut.pendingReadStateWrite?.value
        let list = NowWidgetListViewModel(kind: .attention, newSince: nil, storage: storage, readStateStore: store,
                                          readStateQueue: queue, providers: [provider],
                                          widgetDataReader: StubNowWidgetDataReader(), analytics: MockAnalyticsTracker(),
                                          now: { F.now })
        await list.load()
        store.loadDelays = [.milliseconds(150)]

        list.dismiss(try XCTUnwrap(list.uiState.items.first), method: .swipe)
        // Back on Now right away: it waits for the list's write.
        await sut.reappeared()

        XCTAssertNil(sut.uiState.feed.section(.attention))
    }

    func testTheListReloadingAfterADismissalKeepsItHidden() async throws {
        let store = SlowReadStateStore(storage: storage)
        let list = NowWidgetListViewModel(kind: .attention, newSince: nil, storage: storage, readStateStore: store,
                                          readStateQueue: TodayReadStateQueue(), providers: [provider],
                                          widgetDataReader: StubNowWidgetDataReader(), analytics: MockAnalyticsTracker(),
                                          now: { F.now })
        await list.load()
        store.loadDelays = [.milliseconds(150)]

        list.dismiss(try XCTUnwrap(list.uiState.items.first), method: .swipe)
        await list.load()

        XCTAssertTrue(list.uiState.items.isEmpty)
    }

    // MARK: Single flight

    func testAReloadAskedAsABuildEndsIsNotLost() async throws {
        let sut = makeNow()
        var cancellable: AnyCancellable?
        // Fires synchronously on the last change of the first build; the
        // load it asks runs right as that build ends.
        cancellable = sut.$uiState.map(\.hasLoaded).removeDuplicates().filter { $0 }.first().sink { _ in
            Task { await sut.load() }
        }
        await sut.load()

        for _ in 0..<100 where sut.buildCount < 2 {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(sut.buildCount, 2, "The second load built again")
        cancellable?.cancel()
    }
}

// MARK: - Fakes

/// A layout store whose reads and saves can be slowed or fail.
private final class ControlledLayoutStore: NowWidgetLayoutStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var _stored: NowWidgetLayout?
    private var _saved: [NowWidgetLayout] = []
    private var _saveDelays: [Duration] = []
    private var _failsLoad = false
    private var _loadDelay: Duration?

    init(stored: NowWidgetLayout? = nil) {
        _stored = stored
    }

    var saved: [NowWidgetLayout] { lock.withLock { _saved } }
    var saveDelays: [Duration] {
        get { lock.withLock { _saveDelays } }
        set { lock.withLock { _saveDelays = newValue } }
    }
    var failsLoad: Bool {
        get { lock.withLock { _failsLoad } }
        set { lock.withLock { _failsLoad = newValue } }
    }
    var loadDelay: Duration? {
        get { lock.withLock { _loadDelay } }
        set { lock.withLock { _loadDelay = newValue } }
    }

    func load() async throws -> NowWidgetLayout? {
        if let delay = loadDelay { try? await Task.sleep(for: delay) }
        if failsLoad { throw URLError(.cannotDecodeContentData) }
        return lock.withLock { _stored }
    }

    func save(_ layout: NowWidgetLayout) async {
        let delay: Duration? = lock.withLock { _saveDelays.isEmpty ? nil : _saveDelays.removeFirst() }
        if let delay { try? await Task.sleep(for: delay) }
        lock.withLock {
            _stored = layout
            _saved.append(layout)
        }
    }
}

/// The real read-state store, with its next reads slowed down.
private final class SlowReadStateStore: TodayReadStateStoring, @unchecked Sendable {
    private let base: TodayReadStateStore
    private let lock = NSLock()
    private var _loadDelays: [Duration] = []

    init(storage: PersistentStorable) {
        base = TodayReadStateStore(storage: storage)
    }

    var loadDelays: [Duration] {
        get { lock.withLock { _loadDelays } }
        set { lock.withLock { _loadDelays = newValue } }
    }

    func load() async -> TodayReadState {
        let delay: Duration? = lock.withLock { _loadDelays.isEmpty ? nil : _loadDelays.removeFirst() }
        let state = await base.load()
        if let delay { try? await Task.sleep(for: delay) }
        return state
    }

    func save(_ state: TodayReadState) async {
        await base.save(state)
    }
}
