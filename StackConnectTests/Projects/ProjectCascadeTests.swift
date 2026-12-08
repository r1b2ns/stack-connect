import XCTest
@testable import StackConnect

/// `AccountCascadeDeleter` removes the deleted account's links from every
/// project, and nothing else.
@MainActor
final class ProjectCascadeTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!

    private let deleted = AccountModel(id: "deleted", name: "Deleted Team", providerType: .apple)
    private let kept = AccountModel(id: "kept", name: "Kept Team", providerType: .apple)

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        try await storage.save(deleted, id: deleted.id)
        try await storage.save(kept, id: kept.id)
    }

    override func tearDown() async throws {
        storage = nil
        keychain = nil
        try await super.tearDown()
    }

    func testDeletingAnAccountRemovesItsLinksFromEveryProjectOnly() async throws {
        let deletedApp = LinkedItemRef.appStoreApp(accountId: deleted.id, appId: "1")
        let deletedApp2 = LinkedItemRef.appStoreApp(accountId: deleted.id, appId: "2")
        let keptApp = LinkedItemRef.appStoreApp(accountId: kept.id, appId: "1")
        let firebase = LinkedItemRef.firebaseProject(accountId: "fb", projectId: "acme")
        let mixed = ProjectModel(name: "Mixed", colorKey: .green, links: [deletedApp, keptApp, firebase].map { ProjectLink(item: $0) }, sortIndex: 0)
        let onlyDeleted = ProjectModel(name: "Only deleted", links: [deletedApp, deletedApp2].map { ProjectLink(item: $0) }, sortIndex: 1)
        let untouched = ProjectModel(name: "Untouched", links: [ProjectLink(item: keptApp)], sortIndex: 2)
        for project in [mixed, onlyDeleted, untouched] {
            try await storage.save(project, id: project.storageId)
        }

        try await AccountCascadeDeleter.delete(deleted, storage: storage, keychain: keychain)

        let projects = try await ProjectStore(storage: storage).projects()
        XCTAssertEqual(projects.map(\.name), ["Mixed", "Only deleted", "Untouched"], "Projects stay, even emptied")
        XCTAssertEqual(projects[0].links.map(\.item), [keptApp, firebase])
        XCTAssertEqual(projects[0].links.map(\.id), [mixed.links[1].id, mixed.links[2].id], "Kept links keep their ids")
        XCTAssertEqual(projects[0].name, "Mixed")
        XCTAssertEqual(projects[0].colorKey, .green)
        XCTAssertTrue(projects[1].links.isEmpty)
        XCTAssertEqual(projects[2], untouched)
        let remaining = try await storage.fetch(AccountModel.self, id: deleted.id)
        XCTAssertNil(remaining)
    }

    func testAFailingProjectCleanupDoesNotBlockTheAccountDeletion() async throws {
        let project = ProjectModel(name: "P", links: [ProjectLink(item: .appStoreApp(accountId: deleted.id, appId: "1"))])
        try await storage.save(project, id: project.storageId)
        await storage.failFetchAll(ProjectModel.self)

        try await AccountCascadeDeleter.delete(deleted, storage: storage, keychain: keychain)

        let remaining = try await storage.fetch(AccountModel.self, id: deleted.id)
        XCTAssertNil(remaining)
    }
}
