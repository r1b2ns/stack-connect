import XCTest
@testable import StackConnect

@MainActor
final class StackProjectViewModelTests: XCTestCase {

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

    private func makeSUT(_ project: StackProject, inventory: StackProjectInventory = StackProjectFixtures.inventory()) -> StackProjectViewModel {
        StackProjectViewModel(projectId: project.id, store: store, storage: storage,
                              inventory: StubStackProjectInventoryLoader(inventory),
                              analytics: analytics, notificationCenter: center)
    }

    // MARK: - Grouping

    /// Contoso: App Store Connect, Google Play, Firebase, then Code, whatever
    /// the order the items were linked in.
    func testItemsAreGroupedByStoreInTheAccountsListOrder() async throws {
        let project = try await store.create(name: "Contoso", items: [
            StackProjectFixtures.azureItem, StackProjectFixtures.firebaseItem,
            StackProjectFixtures.androidItem, StackProjectFixtures.iosItem
        ])
        let sut = makeSUT(project)

        await sut.load()

        XCTAssertEqual(sut.uiState.title, "Contoso")
        XCTAssertEqual(sut.uiState.groups.map(\.id), ["apple", "googlePlay", "firebase", "code"])
        XCTAssertEqual(sut.uiState.groups.map { $0.items.map(\.title) },
                       [["Contoso"], ["Contoso Android"], ["Contoso Prod"], ["contoso-ios"]])
        XCTAssertEqual(sut.uiState.groups.first?.items.first?.account.name, "Contoso Apple")
        XCTAssertFalse(sut.uiState.showsEmptyState)
    }

    /// GitHub, GitLab and Azure DevOps share one "Code" section, by host.
    func testCodeHostsShareOneCodeSection() async throws {
        let project = try await store.create(name: "Contoso", items: [StackProjectFixtures.azureItem, StackProjectFixtures.githubItem])
        let sut = makeSUT(project)

        await sut.load()

        XCTAssertEqual(sut.uiState.groups.count, 1)
        let code = try XCTUnwrap(sut.uiState.groups.first)
        XCTAssertEqual(code.kind, .category(.code))
        XCTAssertEqual(code.kind.title, AccountCategory.code.groupTitle)
        XCTAssertEqual(code.items.map(\.provider), [.github, .azureDevOps])
    }

    /// The Contoso case: only the Azure DevOps repository is in Code.
    func testOnlyTheLinkedRepositoryIsListed() async throws {
        let project = try await store.create(name: "Contoso", items: [StackProjectFixtures.iosItem, StackProjectFixtures.azureItem])
        let sut = makeSUT(project)

        await sut.load()

        XCTAssertEqual(sut.uiState.groups.last?.items.map(\.item), [StackProjectFixtures.azureItem])
    }

    func testAnEmptyProjectShowsTheLinkPrompt() async throws {
        let project = try await store.create(name: "Empty", items: [])
        let sut = makeSUT(project)

        await sut.load()

        XCTAssertTrue(sut.uiState.showsEmptyState)
        XCTAssertFalse(sut.uiState.isMissing)
    }

    func testCollapsingASection() async throws {
        let project = try await store.create(name: "Contoso", items: [StackProjectFixtures.iosItem])
        let sut = makeSUT(project)
        await sut.load()
        let group = try XCTUnwrap(sut.uiState.groups.first)

        sut.setGroup(group.id, expanded: false)
        XCTAssertFalse(sut.uiState.isExpanded(group))

        sut.setGroup(group.id, expanded: true)
        XCTAssertTrue(sut.uiState.isExpanded(group))
    }

    // MARK: - Dangling items

    func testItemsOfADeletedAccountAreHiddenAndCleaned() async throws {
        let gone = StackProjectItem.appStoreApp(accountId: "deleted-account", appId: "7")
        let project = try await store.create(name: "Contoso", items: [gone, StackProjectFixtures.androidItem])
        let sut = makeSUT(project)

        await sut.load()

        XCTAssertEqual(sut.uiState.groups.flatMap(\.items).map(\.item), [StackProjectFixtures.androidItem])
        let stored = try await store.project(id: project.id)
        XCTAssertEqual(stored?.items, [StackProjectFixtures.androidItem], "the dangling link is removed from storage")
    }

    func testNothingIsCleanedWhenTheAccountsCouldNotBeRead() async throws {
        let project = try await store.create(name: "Contoso", items: [StackProjectFixtures.iosItem])
        var inventory = StackProjectInventory()
        inventory.hasReadAccounts = false
        let sut = makeSUT(project, inventory: inventory)

        await sut.load()

        XCTAssertTrue(sut.uiState.groups.isEmpty)
        let stored = try await store.project(id: project.id)
        XCTAssertEqual(stored?.items, [StackProjectFixtures.iosItem])
    }

    func testAnItemMissingFromItsAccountCacheStaysListed() async throws {
        let notCached = StackProjectItem.googlePlayApp(accountId: "play", packageName: "com.contoso.beta")
        let project = try await store.create(name: "Contoso", items: [notCached])
        let sut = makeSUT(project)

        await sut.load()

        let item = try XCTUnwrap(sut.uiState.groups.first?.items.first)
        XCTAssertTrue(item.isMissingFromCache)
        XCTAssertEqual(item.title, "com.contoso.beta")
        let stored = try await store.project(id: project.id)
        XCTAssertEqual(stored?.items, [notCached])
    }

    // MARK: - Destinations

    func testEachKindOpensItsNormalScreen() async throws {
        let project = try await store.create(name: "Contoso", items: [
            StackProjectFixtures.iosItem, StackProjectFixtures.androidItem,
            StackProjectFixtures.firebaseItem, StackProjectFixtures.azureItem
        ])
        let sut = makeSUT(project)
        await sut.load()
        let items = sut.uiState.groups.flatMap(\.items)

        XCTAssertEqual(items.map(sut.route(for:)), [
            .appDetail(app: StackProjectFixtures.iosApp, account: StackProjectFixtures.appStore),
            .googlePlayAppDetail(app: StackProjectFixtures.androidApp, account: StackProjectFixtures.googlePlay),
            .firebaseProjectDetail(project: StackProjectFixtures.firebaseProject, account: StackProjectFixtures.firebase),
            .codeRepositoryDetail(repository: StackProjectFixtures.azureRepository, account: StackProjectFixtures.azure)
        ])
    }

    func testARepositoryMissingFromTheCacheCannotOpen() async throws {
        let project = try await store.create(name: "Contoso", items: [.repository(accountId: "az", host: .azureDevOps, path: "contoso/Mobile/gone")])
        let sut = makeSUT(project)
        await sut.load()

        let item = try XCTUnwrap(sut.uiState.groups.first?.items.first)
        XCTAssertNil(sut.route(for: item))
        XCTAssertEqual(item.title, "gone")
    }

    // MARK: - Delete

    func testDeleteAfterConfirmation() async throws {
        let project = try await store.create(name: "Contoso", items: [StackProjectFixtures.iosItem])
        let sut = makeSUT(project)
        await sut.load()

        sut.requestDelete()
        XCTAssertNotNil(sut.uiState.deleteConfirmation)
        let deleted = await sut.confirmDelete()

        XCTAssertTrue(deleted)
        let stored = try await store.project(id: project.id)
        XCTAssertNil(stored)
        XCTAssertTrue(sut.uiState.isMissing)
        XCTAssertEqual(analytics.trackedEvents.last,
                       .action(.deleteProject, on: .projectDetail, result: .success, parameters: ["count": .string("1")]))
    }

    func testAProjectDeletedElsewhereShowsAsMissing() async throws {
        let project = try await store.create(name: "Contoso", items: [])
        try await store.delete(id: project.id)
        let sut = makeSUT(project)

        await sut.load()

        XCTAssertTrue(sut.uiState.isMissing)
    }
}
