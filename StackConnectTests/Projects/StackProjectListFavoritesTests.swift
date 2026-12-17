import XCTest
@testable import StackConnect

/// A project's Favorites section holds the items favorited in their own list
/// (App Store / Google Play app lists, repository lists) as well as the ones
/// pinned in the project: on top, in the store sections' order, never
/// repeated below; "Unfavorite" clears the list's favorite too. Read and
/// written through the real inventory loader and storage.
@MainActor
final class StackProjectListFavoritesTests: XCTestCase {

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
        try await StackProjectFixtures.seed(storage)
    }

    override func tearDown() async throws {
        storage = nil
        center = nil
        store = nil
        analytics = nil
        try await super.tearDown()
    }

    private func makeSUT(_ project: StackProject) -> StackProjectViewModel {
        StackProjectViewModel(projectId: project.id, store: store, storage: storage,
                              inventory: StackProjectInventoryLoader(storage: storage) { StackProjectFixtures.recordedFirebase },
                              firebaseLoader: StubStackProjectFirebaseLoader(),
                              analytics: analytics, notificationCenter: center)
    }

    /// Every kind linked: App Store, Google Play, Firebase, two repositories.
    private func makeProject() async throws -> StackProject {
        try await store.create(name: "Contoso", items: [
            StackProjectFixtures.githubItem, StackProjectFixtures.firebaseItem, StackProjectFixtures.azureItem,
            StackProjectFixtures.androidItem, StackProjectFixtures.iosItem
        ])
    }

    // MARK: - Favorites of their lists (as the lists write them)

    private func favoriteIosAppInItsList(_ isFavorite: Bool = true) async throws {
        var app = StackProjectFixtures.iosApp
        app.isFavorite = isFavorite
        try await storage.save(app, id: "asc.\(app.id)")
    }

    private func favoriteAndroidAppInItsList() async throws {
        var app = StackProjectFixtures.androidApp
        app.isFavorite = true
        try await storage.save([app], id: GooglePlayAppItem.cacheKey(accountId: "play"))
    }

    private func favoriteRepositoryInItsList(_ repository: CodeRepository, accountId: String) async throws {
        try await CodeRepositoryAnnotationStore(storage: storage).setFavorite(true, repository: repository, accountId: accountId)
    }

    private func titles(_ items: [StackProjectResolvedItem]) -> [String] { items.map(\.title) }

    // MARK: - Tests

    func testListFavoritesGoToTheTopSectionAndLeaveTheirStoreSection() async throws {
        try await favoriteIosAppInItsList()
        try await favoriteRepositoryInItsList(StackProjectFixtures.azureRepository, accountId: "az")
        let sut = makeSUT(try await makeProject())

        await sut.load()

        XCTAssertEqual(titles(sut.uiState.favorites), ["Contoso", "contoso-ios"])
        XCTAssertEqual(sut.uiState.groups.map(\.id), ["googlePlay", "firebase", "code"], "App Store Connect has nothing left")
        let code = try XCTUnwrap(sut.uiState.groups.last)
        XCTAssertEqual(titles(code.items), ["backend"], "The section counts only what it shows")
        XCTAssertEqual(sut.uiState.itemCount, 5, "No item repeated")
        XCTAssertTrue(sut.uiState.favorites.allSatisfy(sut.uiState.isFavorite))
    }

    func testFavoritesKeepTheStoreSectionsOrder() async throws {
        try await favoriteRepositoryInItsList(StackProjectFixtures.githubRepository, accountId: "gh")
        try await favoriteRepositoryInItsList(StackProjectFixtures.azureRepository, accountId: "az")
        try await favoriteAndroidAppInItsList()
        try await favoriteIosAppInItsList()
        let project = try await makeProject()
        try await store.setFavorite(StackProjectFixtures.firebaseItem, isFavorite: true, inProject: project.id)
        let sut = makeSUT(project)

        await sut.load()

        // App Store Connect, Google Play, Firebase, then Code by host (GitHub, Azure DevOps).
        XCTAssertEqual(titles(sut.uiState.favorites), ["Contoso", "Contoso Android", "Contoso Prod", "backend", "contoso-ios"])
        XCTAssertTrue(sut.uiState.groups.isEmpty)
        XCTAssertFalse(sut.uiState.showsEmptyState)
    }

    func testWithoutFavoritesThereIsNoFavoritesSection() async throws {
        let sut = makeSUT(try await makeProject())

        await sut.load()

        XCTAssertTrue(sut.uiState.favorites.isEmpty)
        XCTAssertTrue(sut.uiState.listFavorites.isEmpty)
        XCTAssertEqual(sut.uiState.groups.map(\.id), ["apple", "googlePlay", "firebase", "code"])
    }

    func testAnItemFavoritedInItsListMeanwhileMovesUpOnReload() async throws {
        let sut = makeSUT(try await makeProject())
        await sut.load()
        XCTAssertTrue(sut.uiState.favorites.isEmpty)

        try await favoriteIosAppInItsList()
        await sut.reloadAfterChange()

        XCTAssertEqual(titles(sut.uiState.favorites), ["Contoso"])
        XCTAssertNotEqual(sut.uiState.groups.first?.id, "apple")
    }

    func testFavoritingHereMovesTheItemUpWithoutTouchingItsList() async throws {
        let sut = makeSUT(try await makeProject())
        await sut.load()
        let ios = try XCTUnwrap(sut.uiState.groups.first?.items.first)

        await sut.toggleFavorite(ios)

        XCTAssertEqual(titles(sut.uiState.favorites), ["Contoso"])
        XCTAssertEqual(sut.uiState.groups.map(\.id), ["googlePlay", "firebase", "code"])
        let stored = try await storage.fetch(AppModel.self, id: "asc.1001")
        XCTAssertEqual(stored?.isFavorite, false, "Pinned in the project only")
    }

    func testUnfavoritingAListFavoriteClearsItsListAndMovesItBack() async throws {
        try await favoriteIosAppInItsList()
        try await favoriteAndroidAppInItsList()
        try await favoriteRepositoryInItsList(StackProjectFixtures.azureRepository, accountId: "az")
        let sut = makeSUT(try await makeProject())
        await sut.load()
        XCTAssertEqual(sut.uiState.favorites.count, 3)

        for item in sut.uiState.favorites {
            await sut.toggleFavorite(item)
        }

        XCTAssertTrue(sut.uiState.favorites.isEmpty)
        XCTAssertEqual(sut.uiState.groups.map(\.id), ["apple", "googlePlay", "firebase", "code"])
        let app = try await storage.fetch(AppModel.self, id: "asc.1001")
        XCTAssertEqual(app?.isFavorite, false)
        let android = try await storage.fetch([GooglePlayAppItem].self, id: GooglePlayAppItem.cacheKey(accountId: "play"))
        XCTAssertEqual(android?.map(\.isFavorite), [false])
        let annotations = try await CodeRepositoryAnnotationStore(storage: storage).annotations(accountId: "az")
        XCTAssertEqual(annotations[StackProjectFixtures.azureRepository.id]?.isFavorite, false)
        XCTAssertNil(sut.uiState.toastMessage)
    }

    func testUnfavoritingAnItemBothPinnedAndListFavoriteClearsBoth() async throws {
        try await favoriteIosAppInItsList()
        let project = try await makeProject()
        try await store.setFavorite(StackProjectFixtures.iosItem, isFavorite: true, inProject: project.id)
        let sut = makeSUT(project)
        await sut.load()
        let ios = try XCTUnwrap(sut.uiState.favorites.first)

        await sut.toggleFavorite(ios)

        XCTAssertTrue(sut.uiState.favorites.isEmpty)
        let saved = try await store.project(id: project.id)
        XCTAssertEqual(saved?.isFavorite(StackProjectFixtures.iosItem), false)
        let app = try await storage.fetch(AppModel.self, id: "asc.1001")
        XCTAssertEqual(app?.isFavorite, false)
    }

    func testTheFavoritesSectionCollapsesLikeTheOthers() async throws {
        try await favoriteIosAppInItsList()
        let sut = makeSUT(try await makeProject())
        await sut.load()
        XCTAssertTrue(sut.uiState.isFavoritesExpanded)

        sut.setGroup(StackProjectUiState.favoritesSectionId, expanded: false)

        XCTAssertFalse(sut.uiState.isFavoritesExpanded)
        XCTAssertTrue(sut.uiState.groups.allSatisfy(sut.uiState.isExpanded), "The store sections stay open")
    }
}
