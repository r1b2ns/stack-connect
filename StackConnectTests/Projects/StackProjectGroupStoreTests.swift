import XCTest
@testable import StackConnect

/// `StackProjectStore`'s groups: the user-made sections of the projects list.
@MainActor
final class StackProjectGroupStoreTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var center: NotificationCenter!
    private var sut: StackProjectStore!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        center = NotificationCenter()
        sut = StackProjectStore(storage: storage, notificationCenter: center)
    }

    override func tearDown() async throws {
        sut = nil
        center = nil
        storage = nil
        try await super.tearDown()
    }

    // MARK: - Create

    func testCreateGroupSavesATrimmedNameUnderItsStorageIdAtTheEnd() async throws {
        let first = try await sut.createGroup(name: "  Clients  ")
        let second = try await sut.createGroup(name: "Side")

        let stored = try await storage.fetch(StackProjectGroup.self, id: "stackprojectgroup.\(first.id.uuidString)")
        XCTAssertEqual(stored, first)
        XCTAssertEqual(first.name, "Clients")
        XCTAssertEqual([first.sortIndex, second.sortIndex], [0, 1])
        let names = try await sut.groups().map(\.name)
        XCTAssertEqual(names, ["Clients", "Side"])
    }

    func testCreateGroupCapsTheName() async throws {
        let group = try await sut.createGroup(name: String(repeating: "a", count: 60))

        XCTAssertEqual(group.name.count, StackProject.maxNameLength)
    }

    func testCreateGroupWithABlankNameThrows() async throws {
        do {
            try await sut.createGroup(name: "   ")
            XCTFail("Expected emptyName")
        } catch {
            XCTAssertEqual(error as? StackProjectStoreError, .emptyName)
        }
        let groups = try await sut.groups()
        XCTAssertTrue(groups.isEmpty)
    }

    func testCreateKeepsCreatingUngroupedProjects() async throws {
        try await sut.createGroup(name: "Clients")

        let project = try await sut.create(name: "Contoso", items: [])

        XCTAssertNil(project.groupId)
    }

    // MARK: - Rename

    func testRenameGroup() async throws {
        let group = try await sut.createGroup(name: "Clients")

        let renamed = try await sut.renameGroup(id: group.id, name: " Customers ")

        XCTAssertEqual(renamed.name, "Customers")
        let names = try await sut.groups().map(\.name)
        XCTAssertEqual(names, ["Customers"])
    }

    func testRenameAMissingGroupThrowsNotFound() async {
        do {
            try await sut.renameGroup(id: UUID(), name: "X")
            XCTFail("Expected notFound")
        } catch {
            XCTAssertEqual(error as? StackProjectStoreError, .notFound)
        }
    }

    func testRenameToABlankNameThrows() async throws {
        let group = try await sut.createGroup(name: "Clients")
        do {
            try await sut.renameGroup(id: group.id, name: "  ")
            XCTFail("Expected emptyName")
        } catch {
            XCTAssertEqual(error as? StackProjectStoreError, .emptyName)
        }
        let names = try await sut.groups().map(\.name)
        XCTAssertEqual(names, ["Clients"])
    }

    // MARK: - Delete

    func testDeleteGroupUngroupsItsProjectsWithoutDeletingThem() async throws {
        let clients = try await sut.createGroup(name: "Clients")
        let side = try await sut.createGroup(name: "Side")
        let contoso = try await sut.create(name: "Contoso", items: [])
        let summit = try await sut.create(name: "Summit", items: [])
        let hobby = try await sut.create(name: "Hobby", items: [])
        try await sut.moveProject(id: contoso.id, toGroup: clients.id)
        try await sut.moveProject(id: summit.id, toGroup: clients.id)
        try await sut.moveProject(id: hobby.id, toGroup: side.id)

        try await sut.deleteGroup(id: clients.id)

        let groups = try await sut.groups()
        XCTAssertEqual(groups.map(\.id), [side.id])
        let projects = try await sut.projects()
        XCTAssertEqual(projects.count, 3, "projects are never deleted with their group")
        XCTAssertNil(projects.first { $0.id == contoso.id }?.groupId)
        XCTAssertNil(projects.first { $0.id == summit.id }?.groupId)
        XCTAssertEqual(projects.first { $0.id == hobby.id }?.groupId, side.id)
    }

    // MARK: - Order

    func testMoveGroupsRewritesTheOrderAndKeepsMissingOnesAfter() async throws {
        let a = try await sut.createGroup(name: "A")
        try await sut.createGroup(name: "B")
        let c = try await sut.createGroup(name: "C")
        try await sut.createGroup(name: "D")

        try await sut.moveGroups(orderedIds: [c.id, UUID(), a.id, c.id])

        let groups = try await sut.groups()
        XCTAssertEqual(groups.map(\.name), ["C", "A", "B", "D"], "unknown and repeated ids are ignored, B and D keep their order")
        XCTAssertEqual(groups.map(\.sortIndex), [0, 1, 2, 3])
    }

    // MARK: - Move a project

    func testMoveProjectGoesToTheEndOfTheTargetGroup() async throws {
        let clients = try await sut.createGroup(name: "Clients")
        let a = try await sut.create(name: "A", items: [])
        let b = try await sut.create(name: "B", items: [])
        let c = try await sut.create(name: "C", items: [])
        try await sut.moveProject(id: c.id, toGroup: clients.id)
        try await sut.moveProject(id: a.id, toGroup: clients.id)

        let moved = try await sut.moveProject(id: b.id, toGroup: clients.id)

        XCTAssertEqual(moved.groupId, clients.id)
        let inGroup = try await sut.projects().filter { $0.groupId == clients.id }.map(\.name)
        XCTAssertEqual(inGroup, ["C", "A", "B"], "each project lands at the end of the group")
    }

    func testMoveProjectBackToNoGroup() async throws {
        let clients = try await sut.createGroup(name: "Clients")
        let a = try await sut.create(name: "A", items: [])
        try await sut.create(name: "B", items: [])
        try await sut.moveProject(id: a.id, toGroup: clients.id)

        let moved = try await sut.moveProject(id: a.id, toGroup: nil)

        XCTAssertNil(moved.groupId)
        let ungrouped = try await sut.projects().filter { $0.groupId == nil }.map(\.name)
        XCTAssertEqual(ungrouped, ["B", "A"], "back at the end of the ungrouped projects")
    }

    func testMoveProjectToAMissingGroupThrowsAndChangesNothing() async throws {
        let a = try await sut.create(name: "A", items: [])
        do {
            try await sut.moveProject(id: a.id, toGroup: UUID())
            XCTFail("Expected notFound")
        } catch {
            XCTAssertEqual(error as? StackProjectStoreError, .notFound)
        }
        let stored = try await sut.project(id: a.id)
        XCTAssertNil(stored?.groupId)
    }

    func testMoveAMissingProjectThrowsNotFound() async throws {
        let clients = try await sut.createGroup(name: "Clients")
        do {
            try await sut.moveProject(id: UUID(), toGroup: clients.id)
            XCTFail("Expected notFound")
        } catch {
            XCTAssertEqual(error as? StackProjectStoreError, .notFound)
        }
    }

    // MARK: - Notifications

    func testEveryGroupWriteThatChangesSomethingPostsTheChange() async throws {
        let counter = ProjectsChangeCounter(center: center)
        defer { counter.invalidate() }

        let clients = try await sut.createGroup(name: "Clients")
        await projectsEventually("create") { counter.count == 1 }
        try await sut.renameGroup(id: clients.id, name: "Customers")
        await projectsEventually("rename") { counter.count == 2 }
        let project = try await sut.create(name: "A", items: [])
        await projectsEventually("project create") { counter.count == 3 }
        try await sut.moveProject(id: project.id, toGroup: clients.id)
        await projectsEventually("move") { counter.count == 4 }
        let side = try await sut.createGroup(name: "Side")
        await projectsEventually("second create") { counter.count == 5 }
        try await sut.moveGroups(orderedIds: [side.id, clients.id])
        await projectsEventually("reorder") { counter.count == 6 }
        try await sut.deleteGroup(id: clients.id)
        await projectsEventually("delete") { counter.count == 7 }
    }

    func testNoOpGroupWritesDoNotPostTheChange() async throws {
        let clients = try await sut.createGroup(name: "Clients")
        let project = try await sut.create(name: "A", items: [])
        try await sut.moveProject(id: project.id, toGroup: clients.id)
        try? await Task.sleep(for: .milliseconds(100))
        let counter = ProjectsChangeCounter(center: center)
        defer { counter.invalidate() }

        try await sut.renameGroup(id: clients.id, name: "Clients")
        try await sut.moveProject(id: project.id, toGroup: clients.id)
        try await sut.moveGroups(orderedIds: [clients.id])
        try await sut.deleteGroup(id: UUID())
        try? await Task.sleep(for: .milliseconds(100))

        XCTAssertEqual(counter.count, 0)
    }
}
