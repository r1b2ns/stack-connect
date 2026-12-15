import XCTest
@testable import StackConnect

final class StackProjectStoreTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var center: NotificationCenter!
    private var sut: StackProjectStore!

    private let ios = StackProjectFixtures.iosItem
    private let android = StackProjectFixtures.androidItem
    private let azure = StackProjectFixtures.azureItem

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

    func testCreateSavesUnderItsStorageIdWithATrimmedNameAndDedupedItems() async throws {
        let project = try await sut.create(name: "  Contoso  ", items: [ios, android, ios])

        let stored = try await storage.fetch(StackProject.self, id: "stackproject.\(project.id.uuidString)")
        XCTAssertEqual(stored, project)
        XCTAssertEqual(project.name, "Contoso")
        XCTAssertEqual(project.items, [ios, android])
    }

    func testCreateAppendsToTheEndOfTheList() async throws {
        let first = try await sut.create(name: "A", items: [])
        let second = try await sut.create(name: "B", items: [])

        XCTAssertEqual(first.sortIndex, 0)
        XCTAssertEqual(second.sortIndex, 1)
        let names = try await sut.projects().map(\.name)
        XCTAssertEqual(names, ["A", "B"])
    }

    func testCreateWithAnEmptyNameThrows() async {
        do {
            try await sut.create(name: "   ", items: [ios])
            XCTFail("Expected emptyName")
        } catch {
            XCTAssertEqual(error as? StackProjectStoreError, .emptyName)
        }
        let count = try? await sut.projects().count
        XCTAssertEqual(count, 0)
    }

    func testAnItemCanBelongToSeveralProjects() async throws {
        try await sut.create(name: "A", items: [ios])
        try await sut.create(name: "B", items: [ios])

        let projects = try await sut.projects()
        XCTAssertEqual(projects.map(\.items), [[ios], [ios]])
    }

    // MARK: - Update

    func testUpdateRenamesAndReplacesTheItemsKeepingUnknownOnes() async throws {
        let unknown = try JSONDecoder().decode(StackProjectItem.self, from: Data(#"{"type":"future","accountId":"x"}"#.utf8))
        var project = try await sut.create(name: "A", items: [ios])
        project.items.append(unknown)
        try await storage.save(project, id: project.storageId)

        let updated = try await sut.update(id: project.id, name: " B ", description: nil, items: [android, azure, android])

        XCTAssertEqual(updated.name, "B")
        XCTAssertEqual(updated.items, [android, azure, unknown])
        let stored = try await sut.project(id: project.id)
        XCTAssertEqual(stored, updated)
    }

    func testUpdateOfADeletedProjectThrowsNotFound() async {
        do {
            try await sut.update(id: UUID(), name: "A", description: nil, items: [])
            XCTFail("Expected notFound")
        } catch {
            XCTAssertEqual(error as? StackProjectStoreError, .notFound)
        }
    }

    // MARK: - Delete

    func testDeleteRemovesOnlyThatProject() async throws {
        let kept = try await sut.create(name: "Kept", items: [ios])
        let deleted = try await sut.create(name: "Deleted", items: [ios])

        try await sut.delete(id: deleted.id)

        let ids = try await sut.projects().map(\.id)
        XCTAssertEqual(ids, [kept.id])
    }

    // MARK: - Account items

    func testRemoveItemsOfAnAccountKeepsTheProjectsAndOtherItems() async throws {
        let first = try await sut.create(name: "A", items: [ios, android])
        let second = try await sut.create(name: "B", items: [ios])

        let removed = try await sut.removeItems(ofAccount: "asc")

        XCTAssertEqual(removed, 2)
        let firstItems = try await sut.project(id: first.id)?.items
        let secondItems = try await sut.project(id: second.id)?.items
        XCTAssertEqual(firstItems, [android])
        XCTAssertEqual(secondItems, [], "the project stays, empty")
    }

    func testRemoveItemsKeepingAccountsDropsDanglingItems() async throws {
        let project = try await sut.create(name: "A", items: [ios, android, azure])

        let removed = try await sut.removeItems(keepingAccounts: ["play"])

        XCTAssertEqual(removed, 2)
        let items = try await sut.project(id: project.id)?.items
        XCTAssertEqual(items, [android])
    }

    // MARK: - Notification

    @MainActor
    func testEveryWritePostsTheChangeNotification() async throws {
        let posts = ProjectsChangeCounter(center: center)
        defer { posts.invalidate() }

        let project = try await sut.create(name: "A", items: [ios])
        await projectsEventually("create posted nothing") { posts.count == 1 }

        try await sut.update(id: project.id, name: "B", description: nil, items: [])
        await projectsEventually("update posted nothing") { posts.count == 2 }

        try await sut.delete(id: project.id)
        await projectsEventually("delete posted nothing") { posts.count == 3 }
    }

    @MainActor
    func testRemovingNothingPostsNothing() async throws {
        try await sut.create(name: "A", items: [android])
        try await Task.sleep(for: .milliseconds(50))
        let posts = ProjectsChangeCounter(center: center)
        defer { posts.invalidate() }

        let removed = try await sut.removeItems(ofAccount: "asc")

        XCTAssertEqual(removed, 0)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(posts.count, 0)
    }

    // MARK: - Concurrency

    /// An account deletion racing an edit on the same store: whatever the
    /// order, the deleted account's items stay removed.
    func testConcurrentEditAndAccountCascadeEndWithTheItemsRemoved() async throws {
        for attempt in 0..<20 {
            let store = StackProjectStore(storage: YieldingStackProjectStorage(), notificationCenter: NotificationCenter())
            let project = try await store.create(name: "P", items: [ios])

            async let removed = store.removeItems(ofAccount: "asc")
            async let created = store.create(name: "Q", items: [android])
            async let deleted: Void = store.delete(id: UUID())
            _ = try await (removed, created, deleted)

            let stored = try await store.project(id: project.id)
            XCTAssertEqual(stored?.items, [], "attempt \(attempt)")
            let names = try await store.projects().map(\.name)
            XCTAssertEqual(names, ["P", "Q"], "attempt \(attempt)")
        }
    }

    func testConcurrentCreatesGetDistinctPositions() async throws {
        let store = StackProjectStore(storage: YieldingStackProjectStorage(), notificationCenter: NotificationCenter())

        async let a = store.create(name: "A", items: [])
        async let b = store.create(name: "B", items: [])
        async let c = store.create(name: "C", items: [])
        let created = try await [a, b, c]

        XCTAssertEqual(Set(created.map(\.sortIndex)), [0, 1, 2])
    }

    // MARK: - Favorites / remove one item

    func testSetFavoriteAddsAndRemovesALinkedItem() async throws {
        let project = try await sut.create(name: "Contoso", items: [ios, android])

        try await sut.setFavorite(android, isFavorite: true, inProject: project.id)
        try await sut.setFavorite(android, isFavorite: true, inProject: project.id)
        var stored = try await sut.project(id: project.id)
        XCTAssertEqual(stored?.favoriteItems, [android], "favoriting twice keeps one")

        try await sut.setFavorite(android, isFavorite: false, inProject: project.id)
        stored = try await sut.project(id: project.id)
        XCTAssertEqual(stored?.favoriteItems, [])
    }

    func testAnItemThatIsNotLinkedCannotBeFavorited() async throws {
        let project = try await sut.create(name: "Contoso", items: [ios])

        let saved = try await sut.setFavorite(azure, isFavorite: true, inProject: project.id)

        XCTAssertEqual(saved.favoriteItems, [])
    }

    func testRemoveItemUnlinksAndUnfavoritesIt() async throws {
        let project = try await sut.create(name: "Contoso", items: [ios, android])
        try await sut.setFavorite(ios, isFavorite: true, inProject: project.id)

        try await sut.removeItem(ios, fromProject: project.id)

        let stored = try await sut.project(id: project.id)
        XCTAssertEqual(stored?.items, [android])
        XCTAssertEqual(stored?.favoriteItems, [])
    }

    func testUpdatesDropFavoritesThatAreNoLongerLinked() async throws {
        let project = try await sut.create(name: "Contoso", items: [ios, android, azure])
        try await sut.setFavorite(ios, isFavorite: true, inProject: project.id)
        try await sut.setFavorite(azure, isFavorite: true, inProject: project.id)

        try await sut.update(id: project.id, name: "Contoso", description: nil, items: [android, azure])
        var stored = try await sut.project(id: project.id)
        XCTAssertEqual(stored?.favoriteItems, [azure])

        try await sut.updateItems(id: project.id, items: [android])
        stored = try await sut.project(id: project.id)
        XCTAssertEqual(stored?.name, "Contoso")
        XCTAssertEqual(stored?.items, [android])
        XCTAssertEqual(stored?.favoriteItems, [])
    }

    func testTheAccountCascadeRemovesFavoritesToo() async throws {
        let project = try await sut.create(name: "Contoso", items: [ios, azure])
        try await sut.setFavorite(azure, isFavorite: true, inProject: project.id)
        try await sut.setFavorite(ios, isFavorite: true, inProject: project.id)

        try await sut.removeItems(ofAccount: "az")

        let stored = try await sut.project(id: project.id)
        XCTAssertEqual(stored?.items, [ios])
        XCTAssertEqual(stored?.favoriteItems, [ios])
    }

    func testFavoritingInADeletedProjectThrowsNotFound() async {
        do {
            try await sut.setFavorite(ios, isFavorite: true, inProject: UUID())
            XCTFail("Expected notFound")
        } catch {
            XCTAssertEqual(error as? StackProjectStoreError, .notFound)
        }
    }

    @MainActor
    func testInjectedStorageGetsItsOwnStore() {
        let injected = MockPersistentStorable()
        if let appStorage = SwiftDataStorable.shared {
            XCTAssertTrue(StackProjectStore.store(for: appStorage) === StackProjectStore.shared)
        }
        XCTAssertFalse(StackProjectStore.store(for: injected) === StackProjectStore.store(for: injected),
                       "tests keep their own store")
    }
}
