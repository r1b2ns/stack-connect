import XCTest
@testable import StackConnect

@MainActor
final class ProjectServicesViewModelTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var store: MockProjectStore!
    private var catalog: MockFirebaseProjectCatalog!
    private var center: NotificationCenter!

    private let asc = AccountModel(id: "asc", name: "Acme Inc.", providerType: .apple)
    private let firebase = AccountModel(id: "fb", name: "Acme Firebase", providerType: .firebase)

    private let iosApp = LinkedItemRef.appStoreApp(accountId: "asc", appId: "1")
    private let goneApp = LinkedItemRef.appStoreApp(accountId: "asc", appId: "gone")
    private let fbProject = LinkedItemRef.firebaseProject(accountId: "fb", projectId: "acme-prod")

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        store = MockProjectStore()
        catalog = MockFirebaseProjectCatalog()
        center = NotificationCenter()
        try await ProjectTestFixtures.seed(asc, in: storage)
        try await ProjectTestFixtures.seed(firebase, in: storage)
        try await ProjectTestFixtures.seedApp(id: "1", name: "Stack", account: asc, state: .inReview, in: storage)
    }

    override func tearDown() async throws {
        storage = nil
        store = nil
        catalog = nil
        center = nil
        try await super.tearDown()
    }

    private func makeSUT(_ project: ProjectModel) async -> ProjectServicesViewModel {
        await store.seed(project)
        return ProjectServicesViewModel(
            projectId: project.id,
            store: store,
            resolver: ProjectLinkResolver(storage: storage),
            firebaseCatalog: catalog,
            notificationCenter: center
        )
    }

    private func makeProject(_ items: [LinkedItemRef]) -> ProjectModel {
        ProjectModel(name: "Stack", colorKey: .indigo, links: items.map { ProjectLink(item: $0) })
    }

    // MARK: - Load

    func testLoadGroupsLinksByServiceAndNamesFirebaseLive() async {
        catalog.projectsByAccount["fb"] = [FirebaseCatalogProject(accountId: "fb", projectId: "acme-prod", displayName: "Acme Prod")]
        let sut = await makeSUT(makeProject([fbProject, iosApp, goneApp]))

        await sut.load()

        XCTAssertEqual(sut.uiState.name, "Stack")
        XCTAssertEqual(sut.uiState.color, .indigo)
        XCTAssertEqual(sut.uiState.sections.map(\.service), [.appStore, .firebase])
        XCTAssertEqual(sut.uiState.sections[0].links.map(\.title), ["Stack", "gone"])
        XCTAssertEqual(sut.uiState.sections[0].links.map(\.isAvailable), [true, false])
        XCTAssertEqual(sut.uiState.sections[1].links.first?.title, "Acme Prod")
        XCTAssertEqual(sut.uiState.linkCount, 3)
        XCTAssertFalse(sut.uiState.isRefreshing)
    }

    func testOfflineFirebaseKeepsTheStoredId() async {
        catalog.failingAccountIds = ["fb"]
        let sut = await makeSUT(makeProject([fbProject]))

        await sut.load()

        let info = sut.uiState.sections.first?.links.first
        XCTAssertEqual(info?.title, "acme-prod")
        XCTAssertEqual(info?.isAvailable, true)
        XCTAssertNil(sut.uiState.errorMessage)
    }

    func testMissingProject() async {
        let sut = ProjectServicesViewModel(projectId: UUID(), store: store, resolver: ProjectLinkResolver(storage: storage), firebaseCatalog: catalog, notificationCenter: center)

        await sut.load()

        XCTAssertTrue(sut.uiState.isMissing)
    }

    // MARK: - Editing

    func testCommitNameRenamesTrimmed() async {
        let project = makeProject([])
        let sut = await makeSUT(project)
        await sut.load()

        sut.uiState.name = "  Stack Connect "
        await sut.commitName()

        let stored = try? await store.project(id: project.id)
        XCTAssertEqual(stored?.name, "Stack Connect")
        XCTAssertEqual(sut.uiState.title, "Stack Connect")
    }

    func testEmptyNameIsRevertedAndUnchangedNameNotSaved() async {
        let project = makeProject([])
        let sut = await makeSUT(project)
        await sut.load()

        sut.uiState.name = "   "
        await sut.commitName()
        XCTAssertEqual(sut.uiState.name, "Stack")

        await sut.commitName()
        let calls = await store.renameCalls
        XCTAssertTrue(calls.isEmpty)
    }

    func testSetColor() async {
        let project = makeProject([])
        let sut = await makeSUT(project)
        await sut.load()

        await sut.setColor(.red)

        let stored = try? await store.project(id: project.id)
        XCTAssertEqual(stored?.colorKey, .red)
        XCTAssertEqual(sut.uiState.color, .red)
    }

    func testFailedColorChangeIsReverted() async {
        let project = makeProject([])
        let sut = await makeSUT(project)
        await sut.load()
        await store.failWrites()

        await sut.setColor(.red)

        XCTAssertEqual(sut.uiState.color, .indigo)
        XCTAssertNotNil(sut.uiState.errorMessage)
    }

    func testRemoveLink() async throws {
        let project = makeProject([iosApp, goneApp])
        let sut = await makeSUT(project)
        await sut.load()
        let unavailable = try XCTUnwrap(sut.uiState.sections.first?.links.last)

        await sut.removeLink(unavailable)

        let stored = try await store.project(id: project.id)
        XCTAssertEqual(stored?.links.map(\.item), [iosApp])
        XCTAssertEqual(sut.uiState.sections.first?.links.map(\.title), ["Stack"])
        XCTAssertNotNil(sut.uiState.toastMessage)
    }

    func testRemovingTheLastLinkOfAServiceDropsItsSection() async throws {
        let sut = await makeSUT(makeProject([iosApp]))
        await sut.load()

        await sut.removeLink(try XCTUnwrap(sut.uiState.sections.first?.links.first))

        XCTAssertTrue(sut.uiState.sections.isEmpty)
    }

    func testDeleteProject() async throws {
        let project = makeProject([iosApp])
        let sut = await makeSUT(project)
        await sut.load()

        await sut.deleteProject()

        XCTAssertTrue(sut.uiState.isDeleted)
        let stored = try await store.project(id: project.id)
        XCTAssertNil(stored)
    }

    func testFailedDeleteStaysOnScreen() async {
        let sut = await makeSUT(makeProject([iosApp]))
        await sut.load()
        await store.failWrites()

        await sut.deleteProject()

        XCTAssertFalse(sut.uiState.isDeleted)
        XCTAssertNotNil(sut.uiState.errorMessage)
    }

    func testReloadsWhenLinksAreAddedElsewhere() async {
        let project = makeProject([iosApp])
        let sut = await makeSUT(project)
        await sut.load()
        _ = try? await store.addLinks([fbProject], to: project.id)

        center.post(name: .projectsDidChange, object: nil)

        let deadline = Date().addingTimeInterval(2)
        while sut.uiState.linkCount < 2 && Date() < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(sut.uiState.linkCount, 2)
    }
}
