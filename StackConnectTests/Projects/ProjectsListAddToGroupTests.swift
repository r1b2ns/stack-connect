import XCTest
@testable import StackConnect

/// An empty group's "Add Project" on the projects list: which options it
/// offers, a new project created in the group, and the "Move Existing
/// Project…" sheet that brings projects from elsewhere into it.
@MainActor
final class ProjectsListAddToGroupTests: XCTestCase {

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

    private func makeList() -> ProjectsListViewModel {
        ProjectsListViewModel(store: store, storage: storage,
                              inventory: StubStackProjectInventoryLoader(StackProjectFixtures.inventory()),
                              analytics: analytics, notificationCenter: center)
    }

    private func makeEditor(_ mode: StackProjectEditorMode) -> StackProjectEditorViewModel {
        StackProjectEditorViewModel(mode: mode, store: store, storage: storage,
                                    inventory: StubStackProjectInventoryLoader(),
                                    firebaseLoader: StubStackProjectFirebaseLoader(), analytics: analytics)
    }

    // MARK: - Options

    func testWithoutAnyProjectTheButtonGoesStraightToANewProject() async throws {
        let clients = try await store.createGroup(name: "Clients")
        let sut = makeList()

        await sut.load()

        XCTAssertEqual(sut.uiState.addToGroupOptions(for: clients.id), .newProject)
    }

    func testProjectsInNoGroupOfferMovingThemIn() async throws {
        let clients = try await store.createGroup(name: "Clients")
        try await store.create(name: "Loose", items: [])
        let sut = makeList()

        await sut.load()

        XCTAssertEqual(sut.uiState.addToGroupOptions(for: clients.id), .newOrMoveExisting)
    }

    func testProjectsInAnotherGroupOfferMovingThemIn() async throws {
        let clients = try await store.createGroup(name: "Clients")
        let side = try await store.createGroup(name: "Side")
        let hobby = try await store.create(name: "Hobby", items: [])
        try await store.moveProject(id: hobby.id, toGroup: side.id)
        let sut = makeList()

        await sut.load()

        XCTAssertEqual(sut.uiState.addToGroupOptions(for: clients.id), .newOrMoveExisting)
        XCTAssertEqual(sut.uiState.addToGroupOptions(for: side.id), .newProject,
                       "every project is already in Side: nothing could move into it")
    }

    func testTheSearchDoesNotHideTheProjectsThatCouldMove() async throws {
        let clients = try await store.createGroup(name: "Clients")
        try await store.create(name: "Loose", items: [])
        let sut = makeList()
        await sut.load()

        sut.uiState.query = "nothing matches"

        XCTAssertEqual(sut.uiState.addToGroupOptions(for: clients.id), .newOrMoveExisting)
    }

    // MARK: - New Project in the group

    func testTheCoordinatorStartsTheCreateFlowForTheGroup() {
        let coordinator = ProjectsListCoordinator()
        let groupId = UUID()

        coordinator.presentCreate(inGroup: groupId)

        XCTAssertEqual(coordinator.editorMode, .createInGroup(groupId))
        XCTAssertEqual(coordinator.editorMode?.isCreate, true)
    }

    func testANewProjectCreatedForTheGroupEndsUpInIt() async throws {
        let clients = try await store.createGroup(name: "Clients")
        let editor = makeEditor(.createInGroup(clients.id))
        XCTAssertTrue(editor.uiState.isNew)
        XCTAssertEqual(editor.uiState.title, makeEditor(.create).uiState.title, "the same New Project sheet")
        editor.uiState.name = "Contoso"

        let result = await editor.save()

        let saved = try XCTUnwrap(result)
        XCTAssertEqual(saved.groupId, clients.id)
        let list = makeList()
        await list.load()
        XCTAssertEqual(list.uiState.sections.map(\.title), ["Clients"])
        XCTAssertEqual(list.uiState.sections.first?.rows.map(\.name), ["Contoso"])
        XCTAssertEqual(list.uiState.addToGroupOptions(for: clients.id), .newProject)
        XCTAssertEqual(analytics.trackedEvents.last,
                       .action(.createProject, on: .projectEditor, result: .success, parameters: ["count": .string("0")]))
    }

    func testANewProjectForADeletedGroupIsStillSavedUngrouped() async throws {
        let clients = try await store.createGroup(name: "Clients")
        let editor = makeEditor(.createInGroup(clients.id))
        try await store.deleteGroup(id: clients.id)
        editor.uiState.name = "Contoso"

        let result = await editor.save()

        let saved = try XCTUnwrap(result, "the project exists: the save succeeded")
        XCTAssertNil(saved.groupId)
        let stored = try await store.projects()
        XCTAssertEqual(stored.map(\.name), ["Contoso"])
    }

    // MARK: - Move Existing Project…

    func testTheSheetListsTheProjectsOutsideTheGroupWithWhereTheyAre() async throws {
        let clients = try await store.createGroup(name: "Clients")
        let side = try await store.createGroup(name: "Side")
        let hobby = try await store.create(name: "Hobby", items: [])
        try await store.create(name: "Loose", items: [])
        try await store.moveProject(id: hobby.id, toGroup: side.id)
        let list = makeList()
        await list.load()

        let sut = list.makeMoveIntoGroupViewModel(for: clients)

        XCTAssertEqual(sut.uiState.groupName, "Clients")
        XCTAssertEqual(sut.uiState.title, StackProjectGroupCopy.moveIntoTitle("Clients"))
        XCTAssertEqual(sut.uiState.candidates.map(\.name), ["Hobby", "Loose"])
        XCTAssertEqual(sut.uiState.candidates.map(\.currentPlace), ["Side", StackProjectGroupCopy.noGroup])
        XCTAssertFalse(sut.uiState.canMove, "nothing picked yet")
    }

    func testTheSheetLeavesOutTheProjectsAlreadyInTheGroup() async throws {
        let clients = try await store.createGroup(name: "Clients")
        let contoso = try await store.create(name: "Contoso", items: [])
        try await store.create(name: "Loose", items: [])
        try await store.moveProject(id: contoso.id, toGroup: clients.id)
        let list = makeList()
        await list.load()

        let sut = list.makeMoveIntoGroupViewModel(for: clients)

        XCTAssertEqual(sut.uiState.candidates.map(\.name), ["Loose"])
    }

    func testMovingThePickedProjectsBringsThemIntoTheGroup() async throws {
        let clients = try await store.createGroup(name: "Clients")
        let side = try await store.createGroup(name: "Side")
        let hobby = try await store.create(name: "Hobby", items: [])
        let loose = try await store.create(name: "Loose", items: [])
        try await store.create(name: "Stays", items: [])
        try await store.moveProject(id: hobby.id, toGroup: side.id)
        let list = makeList()
        await list.load()
        let sut = list.makeMoveIntoGroupViewModel(for: clients)

        sut.toggle(loose.id)
        sut.toggle(hobby.id)
        XCTAssertTrue(sut.uiState.canMove)
        await sut.moveSelected()

        XCTAssertTrue(sut.uiState.isFinished)
        XCTAssertFalse(sut.uiState.isSaving)
        await list.load()
        let sections = list.uiState.sections
        XCTAssertEqual(sections.map(\.title), ["Clients", "Side", StackProjectGroupCopy.noGroup])
        XCTAssertEqual(sections[0].rows.map(\.name), ["Hobby", "Loose"], "in the list's order")
        XCTAssertTrue(sections[1].rows.isEmpty, "Side is empty now")
        XCTAssertEqual(sections[2].rows.map(\.name), ["Stays"], "unpicked projects stay where they were")
    }

    func testToggleTwiceUnpicksAndNothingPickedMovesNothing() async throws {
        let clients = try await store.createGroup(name: "Clients")
        let loose = try await store.create(name: "Loose", items: [])
        let list = makeList()
        await list.load()
        let sut = list.makeMoveIntoGroupViewModel(for: clients)

        sut.toggle(loose.id)
        sut.toggle(loose.id)
        await sut.moveSelected()

        XCTAssertFalse(sut.uiState.isFinished)
        let stored = try await store.projects()
        XCTAssertNil(stored.first?.groupId)
    }

    func testAFailedMoveShowsAnErrorAndKeepsTheSheetOpen() async throws {
        let clients = try await store.createGroup(name: "Clients")
        let loose = try await store.create(name: "Loose", items: [])
        let list = makeList()
        await list.load()
        let sut = list.makeMoveIntoGroupViewModel(for: clients)
        try await store.deleteGroup(id: clients.id)

        sut.toggle(loose.id)
        await sut.moveSelected()

        XCTAssertFalse(sut.uiState.isFinished)
        XCTAssertNotNil(sut.uiState.toastMessage)
        XCTAssertFalse(sut.uiState.isSaving)
    }

    func testTheSearchNarrowsByNameOrCurrentGroup() async throws {
        let clients = try await store.createGroup(name: "Clients")
        let side = try await store.createGroup(name: "Side")
        let hobby = try await store.create(name: "Hobby", items: [])
        try await store.create(name: "Loose", items: [])
        try await store.moveProject(id: hobby.id, toGroup: side.id)
        let list = makeList()
        await list.load()
        let sut = list.makeMoveIntoGroupViewModel(for: clients)

        sut.uiState.query = "side"
        XCTAssertEqual(sut.uiState.visibleCandidates.map(\.name), ["Hobby"])

        sut.uiState.query = "loo"
        XCTAssertEqual(sut.uiState.visibleCandidates.map(\.name), ["Loose"])

        sut.uiState.query = "zzz"
        XCTAssertTrue(sut.uiState.showsNoResults)
    }
}
