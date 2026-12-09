import XCTest
@testable import StackConnect

@MainActor
final class ProjectsListViewModelTests: XCTestCase {

    private var store: MockProjectStore!
    private var center: NotificationCenter!
    private var storage: MockPersistentStorable!
    private var catalog: MockFirebaseProjectCatalog!

    private let asc = AccountModel(id: "asc", name: "Acme Inc.", providerType: .apple)
    private let play = AccountModel(id: "play", name: "Acme Play", providerType: .googlePlay)
    private let firebase = AccountModel(id: "fb", name: "Acme Firebase", providerType: .firebase)

    override func setUp() async throws {
        try await super.setUp()
        store = MockProjectStore()
        center = NotificationCenter()
        storage = MockPersistentStorable()
        catalog = MockFirebaseProjectCatalog()
    }

    override func tearDown() async throws {
        store = nil
        center = nil
        storage = nil
        catalog = nil
        try await super.tearDown()
    }

    private func makeSUT() -> ProjectsListViewModel {
        ProjectsListViewModel(
            store: store,
            candidates: ProjectLinkCandidatesLoader(storage: storage),
            firebaseCatalog: catalog,
            notificationCenter: center
        )
    }

    private func project(_ name: String, index: Int, links: [LinkedItemRef] = []) -> ProjectModel {
        ProjectModel(name: name, colorKey: .orange, links: links.map { ProjectLink(item: $0) }, sortIndex: index)
    }

    func testLoadMapsProjectsToCardsInOrder() async {
        await store.seed(project("B", index: 1))
        await store.seed(project("A", index: 0, links: [
            .appStoreApp(accountId: "a", appId: "1"),
            .appStoreApp(accountId: "a", appId: "2"),
            .firebaseProject(accountId: "f", projectId: "p"),
            .unknown(raw: Data("{}".utf8))
        ]))
        let sut = makeSUT()

        await sut.load()

        XCTAssertTrue(sut.uiState.hasLoaded)
        XCTAssertEqual(sut.uiState.items.map(\.name), ["A", "B"])
        XCTAssertEqual(sut.uiState.items[0].linkCount, 3, "Unknown links aren't counted")
        XCTAssertEqual(sut.uiState.items[0].services, [.appStore, .firebase])
        XCTAssertEqual(sut.uiState.items[0].color, .orange)
    }

    func testEmptyStateAfterLoad() async {
        let sut = makeSUT()

        await sut.load()

        XCTAssertTrue(sut.uiState.hasLoaded)
        XCTAssertTrue(sut.uiState.items.isEmpty)
    }

    func testSearchFiltersByName() async {
        await store.seed(project("Stack Connect", index: 0))
        await store.seed(project("Clínica Vida", index: 1))
        let sut = makeSUT()
        await sut.load()

        sut.uiState.searchText = "clinica"

        XCTAssertEqual(sut.uiState.filteredItems.map(\.name), ["Clínica Vida"])
    }

    func testMoveSavesTheNewOrder() async {
        let a = project("A", index: 0)
        let b = project("B", index: 1)
        await store.seed(a)
        await store.seed(b)
        let sut = makeSUT()
        await sut.load()

        await sut.move(from: IndexSet(integer: 1), to: 0)

        XCTAssertEqual(sut.uiState.items.map(\.name), ["B", "A"])
        let calls = await store.reorderCalls
        XCTAssertEqual(calls, [[b.id, a.id]])
    }

    func testMoveIsIgnoredWhileSearching() async {
        await store.seed(project("A", index: 0))
        await store.seed(project("B", index: 1))
        let sut = makeSUT()
        await sut.load()
        sut.uiState.searchText = "a"

        await sut.move(from: IndexSet(integer: 1), to: 0)

        let calls = await store.reorderCalls
        XCTAssertTrue(calls.isEmpty)
    }

    func testLoadFailureShowsAnError() async {
        await store.failReads()
        let sut = makeSUT()

        await sut.load()

        XCTAssertTrue(sut.uiState.hasLoaded)
        XCTAssertNotNil(sut.uiState.errorMessage)
    }

    func testReloadsWhenProjectsChange() async {
        let sut = makeSUT()
        await sut.load()
        await store.seed(project("New", index: 0))

        center.post(name: .projectsDidChange, object: nil)

        await waitUntil { sut.uiState.items.count == 1 }
        XCTAssertEqual(sut.uiState.items.first?.name, "New")
    }

    // MARK: - Apps without a project

    /// Acme on both stores, Trailhead on the App Store with a Firebase
    /// project registering it (apps loaded live), Solo on the App Store only.
    private func seedApps() async throws {
        for account in [asc, play, firebase] {
            try await ProjectTestFixtures.seed(account, in: storage)
        }
        try await ProjectTestFixtures.seedApp(id: "1", name: "Acme", bundleId: "com.acme", account: asc, in: storage)
        try await ProjectTestFixtures.seedApp(id: "2", name: "Trailhead", bundleId: "com.trailhead", account: asc, in: storage)
        try await ProjectTestFixtures.seedApp(id: "3", name: "Solo", bundleId: "com.solo", account: asc, in: storage)
        try await ProjectTestFixtures.seedPlayApps([ProjectTestFixtures.playApp("com.acme", title: "Acme")], account: play, in: storage)
        catalog.projectsByAccount["fb"] = [FirebaseCatalogProject(accountId: "fb", projectId: "th-prod", displayName: "TH Production")]
        catalog.appsByProject["th-prod"] = [FirebaseCatalogApp(appId: "1:1:ios:1", displayName: "TH iOS", identifier: "com.trailhead")]
    }

    func testTheCardListsAppsThatMatchAnotherServiceIncludingFirebaseLoadedLive() async throws {
        try await seedApps()
        let sut = makeSUT()
        await sut.load()
        XCTAssertFalse(sut.uiState.showsSuggestionsCard, "Nothing computed yet")

        await sut.loadSuggestions()

        XCTAssertEqual(sut.uiState.unlinkedGroups.map(\.name), ["Acme", "Trailhead"], "Solo matches nothing")
        XCTAssertEqual(sut.uiState.unlinkedGroups[1].services, [.appStore, .firebase])
        XCTAssertTrue(sut.uiState.showsSuggestionsCard)
        XCTAssertTrue(sut.uiState.suggestionsCardTitle.hasPrefix("2 "), sut.uiState.suggestionsCardTitle)
    }

    func testTheCardShowsTheStoredMatchesWhenFirebaseFails() async throws {
        try await seedApps()
        catalog.failingAccountIds = ["fb"]
        catalog.failingAppsAccountIds = ["fb"]
        let sut = makeSUT()
        await sut.load()

        await sut.loadSuggestions()

        XCTAssertEqual(sut.uiState.unlinkedGroups.map(\.name), ["Acme"])
    }

    func testNoCardWithoutMatches() async throws {
        try await ProjectTestFixtures.seed(asc, in: storage)
        try await ProjectTestFixtures.seedApp(id: "3", name: "Solo", bundleId: "com.solo", account: asc, in: storage)
        let sut = makeSUT()
        await sut.load()

        await sut.loadSuggestions()

        XCTAssertTrue(sut.uiState.unlinkedGroups.isEmpty)
        XCTAssertFalse(sut.uiState.showsSuggestionsCard)
    }

    func testTheCardHidesWhileSearching() async throws {
        try await seedApps()
        let sut = makeSUT()
        await sut.load()
        await sut.loadSuggestions()

        sut.uiState.searchText = "acme"

        XCTAssertFalse(sut.uiState.showsSuggestionsCard)
    }

    func testLinkingAnAppRecomputesTheGroupsWithoutReloadingThem() async throws {
        try await seedApps()
        let sut = makeSUT()
        await sut.load()
        await sut.loadSuggestions()
        XCTAssertEqual(sut.uiState.unlinkedGroups.count, 2)

        try await store.create(name: "Acme", color: .blue, items: [.googlePlayApp(accountId: "play", packageName: "com.acme")])
        center.post(name: .projectsDidChange, object: nil)

        await waitUntil { sut.uiState.unlinkedGroups.count == 1 }
        XCTAssertEqual(sut.uiState.unlinkedGroups.map(\.name), ["Trailhead"])
        await sut.loadSuggestions()
        XCTAssertEqual(catalog.requestedAccountIds, ["fb"], "The inventory is cached: Firebase loads once")
        XCTAssertEqual(catalog.requestedAppsProjectIds, [["th-prod"]])
    }

    private func waitUntil(timeout: TimeInterval = 2, _ condition: @escaping @MainActor () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }
}
