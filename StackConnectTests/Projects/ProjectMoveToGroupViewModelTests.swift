import XCTest
@testable import StackConnect

/// The projects list's "Move to Group" sheet: the choices (No Group first,
/// the current place checked), the search, the empty state, moving, and
/// creating a group that the project moves into.
@MainActor
final class ProjectMoveToGroupViewModelTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var center: NotificationCenter!
    private var store: StackProjectStore!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        center = NotificationCenter()
        store = StackProjectStore(storage: storage, notificationCenter: center)
    }

    override func tearDown() async throws {
        storage = nil
        center = nil
        store = nil
        try await super.tearDown()
    }

    private var noGroup: String { StackProjectGroupCopy.noGroup }

    /// The sheet for `name`, made by the loaded list (as the list's sheet is).
    private func makeSUT(for name: String) async throws -> ProjectMoveToGroupViewModel {
        let list = ProjectsListViewModel(store: store, storage: storage,
                                         inventory: StubStackProjectInventoryLoader(StackProjectFixtures.inventory()),
                                         analytics: MockAnalyticsTracker(), notificationCenter: center)
        await list.load()
        let row = try XCTUnwrap(list.uiState.rows.first { $0.name == name })
        return list.makeMoveToGroupViewModel(for: row)
    }

    private func storedGroupId(of id: UUID) async throws -> UUID? {
        try await store.project(id: id)?.groupId
    }

    // MARK: - Choices

    func testNoGroupFirstThenTheGroupsWithTheCurrentOneChecked() async throws {
        let clients = try await store.createGroup(name: "Clients")
        let side = try await store.createGroup(name: "Side")
        let contoso = try await store.create(name: "Contoso", items: [])
        try await store.moveProject(id: contoso.id, toGroup: side.id)

        let sut = try await makeSUT(for: "Contoso")

        XCTAssertEqual(sut.uiState.visibleChoices.map(\.title), [noGroup, "Clients", "Side"])
        XCTAssertEqual(sut.uiState.visibleChoices.map(\.groupId), [nil, clients.id, side.id])
        XCTAssertEqual(sut.uiState.visibleChoices.map(\.isCurrent), [false, false, true])
        XCTAssertTrue(sut.uiState.allowsSearch)
        XCTAssertFalse(sut.uiState.showsEmptyState)
    }

    func testAnUngroupedProjectHasNoGroupChecked() async throws {
        try await store.createGroup(name: "Clients")
        try await store.create(name: "Loose", items: [])

        let sut = try await makeSUT(for: "Loose")

        XCTAssertEqual(sut.uiState.visibleChoices.filter(\.isCurrent).map(\.groupId), [nil])
    }

    // MARK: - Search

    func testSearchFiltersTheGroupsByName() async throws {
        try await store.createGroup(name: "Clientes São Paulo")
        try await store.createGroup(name: "Side")
        try await store.create(name: "Contoso", items: [])
        let sut = try await makeSUT(for: "Contoso")

        sut.uiState.query = "  sao "
        XCTAssertEqual(sut.uiState.visibleChoices.map(\.title), ["Clientes São Paulo"], "trimmed, case- and diacritic-insensitive")
        XCTAssertFalse(sut.uiState.showsNoResults)

        sut.uiState.query = "zzz"
        XCTAssertTrue(sut.uiState.visibleChoices.isEmpty)
        XCTAssertTrue(sut.uiState.showsNoResults)
        XCTAssertFalse(sut.uiState.showsEmptyState)

        sut.uiState.query = "   "
        XCTAssertFalse(sut.uiState.isSearching)
        XCTAssertEqual(sut.uiState.visibleChoices.count, 3)
    }

    // MARK: - Empty state

    func testWithoutGroupsTheEmptyStateShowsWithoutSearch() async throws {
        try await store.create(name: "Contoso", items: [])

        let sut = try await makeSUT(for: "Contoso")

        XCTAssertTrue(sut.uiState.showsEmptyState)
        XCTAssertFalse(sut.uiState.showsNoResults)
        XCTAssertFalse(sut.uiState.allowsSearch)
        XCTAssertTrue(sut.uiState.visibleChoices.isEmpty)
    }

    func testLoadReadsTheGroupsAgain() async throws {
        try await store.create(name: "Contoso", items: [])
        let sut = try await makeSUT(for: "Contoso")
        try await store.createGroup(name: "Later")

        await sut.load()

        XCTAssertEqual(sut.uiState.groups.map(\.name), ["Later"])
        XCTAssertFalse(sut.uiState.showsEmptyState)
    }

    // MARK: - Move

    func testSelectingAGroupMovesTheProjectAndFinishes() async throws {
        let clients = try await store.createGroup(name: "Clients")
        let contoso = try await store.create(name: "Contoso", items: [])
        let sut = try await makeSUT(for: "Contoso")

        await sut.select(clients.id)

        let groupId = try await storedGroupId(of: contoso.id)
        XCTAssertEqual(groupId, clients.id)
        XCTAssertTrue(sut.uiState.isFinished)
        XCTAssertFalse(sut.uiState.isSaving)
    }

    func testSelectingNoGroupTakesTheProjectOut() async throws {
        let clients = try await store.createGroup(name: "Clients")
        let contoso = try await store.create(name: "Contoso", items: [])
        try await store.moveProject(id: contoso.id, toGroup: clients.id)
        let sut = try await makeSUT(for: "Contoso")

        await sut.select(nil)

        let groupId = try await storedGroupId(of: contoso.id)
        XCTAssertNil(groupId)
        XCTAssertTrue(sut.uiState.isFinished)
    }

    func testSelectingTheCurrentPlaceOnlyCloses() async throws {
        let clients = try await store.createGroup(name: "Clients")
        let contoso = try await store.create(name: "Contoso", items: [])
        try await store.moveProject(id: contoso.id, toGroup: clients.id)
        let sut = try await makeSUT(for: "Contoso")
        let changed = expectation(forNotification: .stackProjectsDidChange, object: nil, notificationCenter: center)
        changed.isInverted = true

        await sut.select(clients.id)

        await fulfillment(of: [changed], timeout: 0.2)
        XCTAssertTrue(sut.uiState.isFinished)
    }

    // MARK: - Create and move

    func testCreatingAGroupMovesTheProjectIntoIt() async throws {
        let contoso = try await store.create(name: "Contoso", items: [])
        let sut = try await makeSUT(for: "Contoso")

        sut.requestNewGroup()
        XCTAssertTrue(sut.uiState.isNamingGroup)
        XCTAssertEqual(sut.uiState.newGroupPrompt?.title, StackProjectGroupCopy.newGroup)

        await sut.createGroup(named: "Clients")

        let groups = try await store.groups()
        XCTAssertEqual(groups.map(\.name), ["Clients"])
        let groupId = try await storedGroupId(of: contoso.id)
        XCTAssertEqual(groupId, groups.first?.id)
        XCTAssertFalse(sut.uiState.isNamingGroup)
        XCTAssertTrue(sut.uiState.isFinished)
    }

    func testABlankNameCreatesNothing() async throws {
        let contoso = try await store.create(name: "Contoso", items: [])
        let sut = try await makeSUT(for: "Contoso")
        sut.requestNewGroup()

        await sut.createGroup(named: "   ")

        let groups = try await store.groups()
        XCTAssertTrue(groups.isEmpty)
        let groupId = try await storedGroupId(of: contoso.id)
        XCTAssertNil(groupId)
        XCTAssertFalse(sut.uiState.isNamingGroup)
        XCTAssertFalse(sut.uiState.isFinished)
    }

    func testCancellingTheNameKeepsTheSheet() async throws {
        try await store.create(name: "Contoso", items: [])
        let sut = try await makeSUT(for: "Contoso")
        sut.requestNewGroup()

        sut.cancelNewGroup()

        XCTAssertFalse(sut.uiState.isNamingGroup)
        XCTAssertNil(sut.uiState.newGroupPrompt)
        XCTAssertFalse(sut.uiState.isFinished)
    }

    func testAMoveToAGroupDeletedMeanwhileShowsAnErrorAndStays() async throws {
        let clients = try await store.createGroup(name: "Clients")
        try await store.create(name: "Contoso", items: [])
        let sut = try await makeSUT(for: "Contoso")
        try await store.deleteGroup(id: clients.id)

        await sut.select(clients.id)

        XCTAssertNotNil(sut.uiState.toastMessage)
        XCTAssertFalse(sut.uiState.isFinished)
        XCTAssertFalse(sut.uiState.isSaving)
    }
}
