import XCTest
@testable import StackConnect

/// The projects list's groups: sections, the group actions and their
/// confirmation.
@MainActor
final class ProjectsListGroupsViewModelTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var center: NotificationCenter!
    private var store: StackProjectStore!
    private var analytics: MockAnalyticsTracker!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        center = NotificationCenter()
        store = StackProjectStore(storage: storage, notificationCenter: center)
        analytics = MockAnalyticsTracker()
    }

    override func tearDown() async throws {
        storage = nil
        center = nil
        store = nil
        analytics = nil
        try await super.tearDown()
    }

    /// The No Group section's title in the test run's language.
    private var noGroup: String { StackProjectGroupCopy.noGroup }

    private func makeSUT() -> ProjectsListViewModel {
        ProjectsListViewModel(store: store, storage: storage,
                              inventory: StubStackProjectInventoryLoader(StackProjectFixtures.inventory()),
                              analytics: analytics, notificationCenter: center)
    }

    // MARK: - Sections

    func testWithoutGroupsOneSectionWithoutAHeader() async throws {
        try await store.create(name: "Contoso", items: [])
        try await store.create(name: "Summit", items: [])
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(sut.uiState.sections.count, 1)
        XCTAssertNil(sut.uiState.sections[0].title, "no header: the list looks as before groups")
        XCTAssertNil(sut.uiState.sections[0].groupId)
        XCTAssertEqual(sut.uiState.sections[0].rows.map(\.name), ["Contoso", "Summit"])
    }

    func testGroupsInOrderThenNoGroupLast() async throws {
        let clients = try await store.createGroup(name: "Clients")
        let side = try await store.createGroup(name: "Side")
        let contoso = try await store.create(name: "Contoso", items: [])
        try await store.create(name: "Loose", items: [])
        let hobby = try await store.create(name: "Hobby", items: [])
        try await store.moveProject(id: contoso.id, toGroup: clients.id)
        try await store.moveProject(id: hobby.id, toGroup: side.id)
        let sut = makeSUT()

        await sut.load()

        let sections = sut.uiState.sections
        XCTAssertEqual(sections.map(\.title), ["Clients", "Side", noGroup])
        XCTAssertEqual(sections.map(\.groupId), [clients.id, side.id, nil])
        XCTAssertEqual(sections.map { $0.rows.map(\.name) }, [["Contoso"], ["Hobby"], ["Loose"]])
    }

    func testNoGroupIsHiddenWhenEveryProjectIsGrouped() async throws {
        let clients = try await store.createGroup(name: "Clients")
        let contoso = try await store.create(name: "Contoso", items: [])
        try await store.moveProject(id: contoso.id, toGroup: clients.id)
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(sut.uiState.sections.map(\.title), ["Clients"])
    }

    func testAnEmptyGroupIsShownWhenNotSearching() async throws {
        let empty = try await store.createGroup(name: "Empty")
        try await store.create(name: "Contoso", items: [])
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(sut.uiState.sections.map(\.title), ["Empty", noGroup])
        XCTAssertEqual(sut.uiState.sections.map(\.groupId), [empty.id, nil])
        XCTAssertTrue(sut.uiState.sections[0].rows.isEmpty)
    }

    func testOnlyGroupsIsNotTheEmptyState() async throws {
        try await store.createGroup(name: "Empty")
        let sut = makeSUT()

        await sut.load()

        XCTAssertFalse(sut.uiState.showsEmptyState)
        XCTAssertFalse(sut.uiState.showsNoResults)
        XCTAssertEqual(sut.uiState.sections.map(\.title), ["Empty"])
    }

    func testSearchHidesSectionsWithoutMatches() async throws {
        let clients = try await store.createGroup(name: "Clients")
        try await store.createGroup(name: "Empty")
        let contoso = try await store.create(name: "Contoso", items: [])
        try await store.create(name: "Summit", items: [])
        try await store.moveProject(id: contoso.id, toGroup: clients.id)
        let sut = makeSUT()
        await sut.load()

        sut.uiState.query = "volt"
        XCTAssertEqual(sut.uiState.sections.map(\.title), ["Clients"])
        XCTAssertEqual(sut.uiState.visibleRows.map(\.name), ["Contoso"])

        sut.uiState.query = "nothing"
        XCTAssertTrue(sut.uiState.sections.isEmpty)
        XCTAssertTrue(sut.uiState.showsNoResults)
    }

    func testAProjectInAMissingGroupIsUngrouped() async throws {
        try await store.createGroup(name: "Clients")
        var project = try await store.create(name: "Contoso", items: [])
        project.groupId = UUID()
        try await storage.save(project, id: project.storageId)
        let sut = makeSUT()

        await sut.load()

        XCTAssertNil(sut.uiState.rows.first?.groupId)
        XCTAssertEqual(sut.uiState.sections.map(\.title), ["Clients", noGroup])
        XCTAssertEqual(sut.uiState.sections.last?.rows.map(\.name), ["Contoso"])
    }

    func testMoveTargetsOmitTheCurrentPlace() async throws {
        let clients = try await store.createGroup(name: "Clients")
        let side = try await store.createGroup(name: "Side")
        let contoso = try await store.create(name: "Contoso", items: [])
        try await store.create(name: "Loose", items: [])
        try await store.moveProject(id: contoso.id, toGroup: clients.id)
        let sut = makeSUT()
        await sut.load()

        let grouped = try XCTUnwrap(sut.uiState.rows.first { $0.name == "Contoso" })
        let loose = try XCTUnwrap(sut.uiState.rows.first { $0.name == "Loose" })

        XCTAssertEqual(sut.uiState.moveTargets(for: grouped).map(\.title), [noGroup, "Side"])
        XCTAssertEqual(sut.uiState.moveTargets(for: grouped).map(\.groupId), [nil, side.id])
        XCTAssertEqual(sut.uiState.moveTargets(for: loose).map(\.title), ["Clients", "Side"])
    }

    // MARK: - Create / rename

    func testCreateGroupAddsASection() async throws {
        try await store.create(name: "Contoso", items: [])
        let sut = makeSUT()
        await sut.load()

        await sut.createGroup(named: "Clients", moving: nil)

        XCTAssertEqual(sut.uiState.projectGroups.map(\.name), ["Clients"])
        XCTAssertEqual(sut.uiState.sections.map(\.title), ["Clients", noGroup])
    }

    func testCreateGroupWhileMovingMovesTheProjectIntoIt() async throws {
        try await store.create(name: "Contoso", items: [])
        let sut = makeSUT()
        await sut.load()
        let row = try XCTUnwrap(sut.uiState.rows.first)

        await sut.createGroup(named: "Clients", moving: row)

        let group = try XCTUnwrap(sut.uiState.projectGroups.first)
        XCTAssertEqual(sut.uiState.rows.first?.groupId, group.id)
        XCTAssertEqual(sut.uiState.sections.map(\.title), ["Clients"])
    }

    func testABlankNameIsRejected() async throws {
        let sut = makeSUT()
        await sut.load()

        await sut.createGroup(named: "   ", moving: nil)

        let groups = try await store.groups()
        XCTAssertTrue(groups.isEmpty)
        XCTAssertNil(sut.uiState.toastMessage)

        let clients = try await store.createGroup(name: "Clients")
        await sut.load()
        await sut.renameGroup(clients, to: "  ")

        let names = try await store.groups().map(\.name)
        XCTAssertEqual(names, ["Clients"])
    }

    func testRenameGroup() async throws {
        let clients = try await store.createGroup(name: "Clients")
        let sut = makeSUT()
        await sut.load()

        await sut.renameGroup(clients, to: "Customers")

        XCTAssertEqual(sut.uiState.projectGroups.map(\.name), ["Customers"])
    }

    func testRenameAGroupDeletedElsewhereShowsAToast() async throws {
        let clients = try await store.createGroup(name: "Clients")
        let sut = makeSUT()
        await sut.load()
        try await store.deleteGroup(id: clients.id)

        await sut.renameGroup(clients, to: "Customers")

        XCTAssertNotNil(sut.uiState.toastMessage)
    }

    // MARK: - Move

    func testMoveProjectToAGroupAndBack() async throws {
        let clients = try await store.createGroup(name: "Clients")
        try await store.create(name: "Contoso", items: [])
        let sut = makeSUT()
        await sut.load()
        let row = try XCTUnwrap(sut.uiState.rows.first)

        await sut.moveProject(row, toGroup: clients.id)

        XCTAssertEqual(sut.uiState.sections.map(\.title), ["Clients"])
        let stored = try await store.project(id: row.id)
        XCTAssertEqual(stored?.groupId, clients.id)

        await sut.moveProject(try XCTUnwrap(sut.uiState.rows.first), toGroup: nil)

        XCTAssertEqual(sut.uiState.sections.map(\.title), ["Clients", noGroup])
        XCTAssertNil(sut.uiState.rows.first?.groupId)
    }

    func testMoveToAGroupDeletedElsewhereShowsAToast() async throws {
        let clients = try await store.createGroup(name: "Clients")
        try await store.create(name: "Contoso", items: [])
        let sut = makeSUT()
        await sut.load()
        try await store.deleteGroup(id: clients.id)

        await sut.moveProject(try XCTUnwrap(sut.uiState.rows.first), toGroup: clients.id)

        XCTAssertNotNil(sut.uiState.toastMessage)
    }

    func testMoveGroupsReordersTheSections() async throws {
        let a = try await store.createGroup(name: "A")
        let b = try await store.createGroup(name: "B")
        let sut = makeSUT()
        await sut.load()

        await sut.moveGroups(orderedIds: [b.id, a.id])

        XCTAssertEqual(sut.uiState.sections.map(\.title), ["B", "A"])
    }

    // MARK: - Delete

    func testDeleteGroupAsksFirstThenUngroupsItsProjects() async throws {
        let clients = try await store.createGroup(name: "Clients")
        let contoso = try await store.create(name: "Contoso", items: [])
        try await store.moveProject(id: contoso.id, toGroup: clients.id)
        let sut = makeSUT()
        await sut.load()

        sut.requestDeleteGroup(clients)
        let confirmation = ProjectsListUiState.deleteGroupConfirmation(for: clients)
        XCTAssertEqual(sut.uiState.pendingGroupDelete, clients)
        XCTAssertTrue(confirmation.isDestructive)
        XCTAssertEqual(confirmation.title, StackProjectGroupCopy.deleteTitle("Clients"))
        XCTAssertTrue(confirmation.title.contains("Clients"), "the title names the group")
        XCTAssertEqual(confirmation.message, StackProjectGroupCopy.deleteMessage)
        XCTAssertEqual(confirmation.confirmTitle, StackProjectGroupCopy.deleteGroup)
        XCTAssertEqual(confirmation.confirmIdentifier, "projects.group.confirmDelete")
        let stillThere = try await store.groups()
        XCTAssertEqual(stillThere.count, 1, "nothing deleted before the confirmation")

        // The real order: the binding reset, then the button's action.
        sut.cancelDeleteGroup()
        await sut.confirmDeleteGroup(clients)

        XCTAssertNil(sut.uiState.pendingGroupDelete)
        XCTAssertTrue(sut.uiState.projectGroups.isEmpty)
        XCTAssertNil(sut.uiState.rows.first?.groupId)
        XCTAssertEqual(sut.uiState.sections.map(\.title), [nil], "no groups left: the plain list")
        let groups = try await store.groups()
        XCTAssertTrue(groups.isEmpty)
        let stored = try await store.project(id: contoso.id)
        XCTAssertNotNil(stored, "the group's projects are never deleted")
        XCTAssertNil(stored?.groupId)
    }

    func testCancelDeleteGroupKeepsIt() async throws {
        let clients = try await store.createGroup(name: "Clients")
        let sut = makeSUT()
        await sut.load()
        sut.requestDeleteGroup(clients)

        sut.cancelDeleteGroup()

        XCTAssertNil(sut.uiState.pendingGroupDelete)
        let groups = try await store.groups()
        XCTAssertEqual(groups, [clients])
    }

    func testAChangeWhileConfirmingAGroupDeletionIsDeferred() async throws {
        let clients = try await store.createGroup(name: "Clients")
        let sut = makeSUT()
        await sut.load()
        sut.requestDeleteGroup(clients)

        try await store.create(name: "Other", items: [])
        await sut.reloadAfterChange()

        XCTAssertTrue(sut.uiState.rows.isEmpty, "the list under the confirmation doesn't change")

        sut.cancelDeleteGroup()

        await projectsEventually("the deferred reload never ran") { sut.uiState.rows.map(\.name) == ["Other"] }
    }

    func testAPendingGroupDeletedElsewhereClosesTheConfirmation() async throws {
        let clients = try await store.createGroup(name: "Clients")
        let sut = makeSUT()
        await sut.load()
        sut.requestDeleteGroup(clients)

        try await store.deleteGroup(id: clients.id)
        await sut.load()

        XCTAssertNil(sut.uiState.pendingGroupDelete)
        XCTAssertTrue(sut.uiState.projectGroups.isEmpty)
    }
}
