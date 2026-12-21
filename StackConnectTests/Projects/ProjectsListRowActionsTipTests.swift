import XCTest
@testable import StackConnect

/// The projects list's row actions tip ("Move or Delete Projects"): shown
/// only with project rows, hidden while searching, and told once when a
/// row's Move or Delete is used.
@MainActor
final class ProjectsListRowActionsTipTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var center: NotificationCenter!
    private var store: StackProjectStore!
    private var tip: MockProjectsRowActionsTipRecorder!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        center = NotificationCenter()
        store = StackProjectStore(storage: storage, notificationCenter: center)
        tip = MockProjectsRowActionsTipRecorder()
    }

    override func tearDown() async throws {
        storage = nil
        center = nil
        store = nil
        tip = nil
        try await super.tearDown()
    }

    private func makeSUT() -> ProjectsListViewModel {
        ProjectsListViewModel(store: store, storage: storage,
                              inventory: StubStackProjectInventoryLoader(StackProjectFixtures.inventory()),
                              analytics: MockAnalyticsTracker(), keychain: MockKeyStorable(),
                              statusProvider: MockAccountStatusProvider(), notificationCenter: center,
                              rowActionsTip: tip)
    }

    // MARK: - Visibility

    func testTheTipIsHiddenBeforeTheFirstLoad() async throws {
        try await store.create(name: "Contoso", items: [])
        let sut = makeSUT()

        XCTAssertFalse(sut.uiState.showsRowActionsTip)
    }

    func testTheTipShowsWithAtLeastOneProject() async throws {
        try await store.create(name: "Contoso", items: [])
        let sut = makeSUT()

        await sut.load()

        XCTAssertTrue(sut.uiState.showsRowActionsTip)
    }

    func testTheTipIsHiddenWithoutProjects() async {
        let sut = makeSUT()

        await sut.load()

        XCTAssertTrue(sut.uiState.showsEmptyState)
        XCTAssertFalse(sut.uiState.showsRowActionsTip)
    }

    /// An empty group shows its "Add Project" row, not a project row.
    func testTheTipIsHiddenWithOnlyAnEmptyGroup() async throws {
        let sut = makeSUT()
        await sut.load()
        await sut.createGroup(named: "Clients", moving: nil)

        XCTAssertFalse(sut.uiState.projectGroups.isEmpty)
        XCTAssertFalse(sut.uiState.showsRowActionsTip)
    }

    func testTheTipIsHiddenWhileSearching() async throws {
        try await store.create(name: "Contoso", items: [])
        let sut = makeSUT()
        await sut.load()

        sut.uiState.query = "Cont"
        XCTAssertFalse(sut.uiState.showsRowActionsTip)

        sut.clearSearch()
        XCTAssertTrue(sut.uiState.showsRowActionsTip)
    }

    func testTheTipShowsAsTheProjectsTabRootToo() async throws {
        try await store.create(name: "Contoso", items: [])
        let sut = ProjectsListViewModel(store: store, storage: storage,
                                        inventory: StubStackProjectInventoryLoader(StackProjectFixtures.inventory()),
                                        analytics: MockAnalyticsTracker(), keychain: MockKeyStorable(),
                                        statusProvider: MockAccountStatusProvider(), notificationCenter: center,
                                        rowActionsTip: tip, isTabRoot: true)

        await sut.load()

        XCTAssertTrue(sut.uiState.showsRowActionsTip)
    }

    // MARK: - Used action

    func testUsingARowActionTellsTheTip() {
        let sut = makeSUT()

        sut.rowActionUsed()

        XCTAssertEqual(tip.rowActionUsedCount, 1)
    }

    func testTheTipIsToldOncePerList() {
        let sut = makeSUT()

        sut.rowActionUsed()
        sut.rowActionUsed()
        sut.rowActionUsed()

        XCTAssertEqual(tip.rowActionUsedCount, 1)
    }

    func testRequestingADeleteAloneDoesNotTellTheTip() async throws {
        try await store.create(name: "Contoso", items: [])
        let sut = makeSUT()
        await sut.load()
        let row = try XCTUnwrap(sut.uiState.rows.first)

        sut.requestDelete(row)

        XCTAssertEqual(sut.uiState.pendingDelete, row)
        XCTAssertEqual(tip.rowActionUsedCount, 0, "the view tells the tip, so other callers don't hide it")
    }
}

@MainActor
final class MockProjectsRowActionsTipRecorder: ProjectsRowActionsTipRecording {
    private(set) var rowActionUsedCount = 0

    func rowActionUsed() {
        rowActionUsedCount += 1
    }
}
