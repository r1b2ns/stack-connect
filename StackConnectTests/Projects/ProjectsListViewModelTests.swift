import XCTest
@testable import StackConnect

@MainActor
final class ProjectsListViewModelTests: XCTestCase {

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

    private func makeSUT(inventory: StackProjectInventory = StackProjectFixtures.inventory()) -> ProjectsListViewModel {
        ProjectsListViewModel(store: store, storage: storage, inventory: StubStackProjectInventoryLoader(inventory),
                              analytics: analytics, keychain: MockKeyStorable(), statusProvider: MockAccountStatusProvider(),
                              notificationCenter: center)
    }

    // MARK: - Accounts card

    private func makeSUT(statuses: MockAccountStatusProvider) -> ProjectsListViewModel {
        ProjectsListViewModel(store: store, storage: storage, inventory: StubStackProjectInventoryLoader(StackProjectFixtures.inventory()),
                              analytics: analytics, keychain: MockKeyStorable(), statusProvider: statuses,
                              notificationCenter: center)
    }

    func testLoadReadsTheAccountsSummary() async throws {
        try await storage.save(AccountModel(id: "a1", name: "Acme", providerType: .apple), id: "a1")
        try await storage.save(AccountModel(id: "a2", name: "Side", providerType: .apple), id: "a2")
        try await storage.save(AccountModel(id: "f1", name: "Fire", providerType: .firebase), id: "f1")
        let statuses = MockAccountStatusProvider()
        statuses.statusesById = ["a2": .of(.signInExpired)]
        let sut = makeSUT(statuses: statuses)

        await sut.load()

        let summary = sut.uiState.accountsSummary
        XCTAssertEqual(summary.total, 3)
        XCTAssertEqual(summary.needsAttention, 1)
        XCTAssertEqual(summary.providers, [.init(provider: .apple, count: 2), .init(provider: .firebase, count: 1)])
    }

    func testTheAccountsCardShowsAboveTheEmptyStateToo() async {
        let sut = makeSUT(statuses: MockAccountStatusProvider())
        XCTAssertFalse(sut.uiState.showsAccountsCard, "not before the first load")

        await sut.load()

        XCTAssertTrue(sut.uiState.showsEmptyState)
        XCTAssertTrue(sut.uiState.showsAccountsCard)
        XCTAssertEqual(sut.uiState.accountsSummary, .empty)
    }

    func testTheAccountsCardIsHiddenWhileSearching() async {
        let sut = makeSUT(statuses: MockAccountStatusProvider())
        await sut.load()

        sut.uiState.query = "Volt"
        XCTAssertFalse(sut.uiState.showsAccountsCard)

        sut.clearSearch()
        XCTAssertTrue(sut.uiState.showsAccountsCard)
    }

    /// Coming back from the accounts list: the view's `.task` runs `load()`
    /// again and the card shows what changed there.
    func testLoadingAgainRefreshesTheAccountsSummary() async throws {
        let sut = makeSUT(statuses: MockAccountStatusProvider())
        await sut.load()
        XCTAssertEqual(sut.uiState.accountsSummary.total, 0)

        try await storage.save(AccountModel(id: "a1", name: "Acme", providerType: .apple), id: "a1")
        await sut.load()

        XCTAssertEqual(sut.uiState.accountsSummary.total, 1)
    }

    func testAStatusChangeRefreshesTheAccountsSummary() async throws {
        try await storage.save(AccountModel(id: "a1", name: "Acme", providerType: .apple), id: "a1")
        let statuses = MockAccountStatusProvider()
        let sut = makeSUT(statuses: statuses)
        await sut.load()
        XCTAssertEqual(sut.uiState.accountsSummary.needsAttention, 0)

        statuses.statusesById = ["a1": .of(.signInExpired)]
        statuses.sendChange()

        await projectsEventually("the summary never followed the status change") {
            sut.uiState.accountsSummary.needsAttention == 1
        }
    }

    func testAnAccountAddedElsewhereRefreshesTheAccountsSummary() async throws {
        let sut = makeSUT(statuses: MockAccountStatusProvider())
        await sut.load()

        try await storage.save(AccountModel(id: "a1", name: "Acme", providerType: .apple), id: "a1")
        AccountsChange.post(center: center)

        await projectsEventually("the summary never followed the account change") {
            sut.uiState.accountsSummary.total == 1
        }
    }

    func testNoProjectShowsTheEmptyState() async {
        let sut = makeSUT()
        XCTAssertFalse(sut.uiState.showsEmptyState, "not before the first load")

        await sut.load()

        XCTAssertTrue(sut.uiState.hasLoaded)
        XCTAssertTrue(sut.uiState.showsEmptyState)
    }

    func testRowsCountTheResolvedItemsPerStoreInSectionOrder() async throws {
        try await store.create(name: "Contoso", items: [StackProjectFixtures.azureItem, StackProjectFixtures.iosItem,
                                                       StackProjectFixtures.githubItem, StackProjectFixtures.androidItem,
                                                       .appStoreApp(accountId: "gone", appId: "9")])
        let sut = makeSUT()

        await sut.load()

        let row = try XCTUnwrap(sut.uiState.rows.first)
        XCTAssertEqual(row.name, "Contoso")
        XCTAssertEqual(row.itemCount, 4, "the item of a deleted account isn't counted")
        XCTAssertEqual(row.groups.map(\.id), ["apple", "googlePlay", "code"])
        XCTAssertEqual(row.groups.map(\.count), [1, 1, 2])
        XCTAssertFalse(sut.uiState.showsEmptyState)
    }

    func testACreatedProjectAppearsThroughTheChangeNotification() async throws {
        let sut = makeSUT()
        await sut.load()

        XCTAssertTrue(sut.uiState.rows.isEmpty)

        // No direct reload: only the store's change notification can bring the row in.
        try await store.create(name: "New", items: [])

        await projectsEventually("the created project never appeared") { sut.uiState.rows.map(\.name) == ["New"] }
    }

    func testSearchFiltersByName() async throws {
        try await store.create(name: "Contoso", items: [])
        try await store.create(name: "Trailhead", items: [])
        let sut = makeSUT()
        await sut.load()

        sut.uiState.query = "VOLT"
        XCTAssertEqual(sut.uiState.visibleRows.map(\.name), ["Contoso"])

        sut.uiState.query = "nothing"
        XCTAssertTrue(sut.uiState.showsNoResults)

        sut.clearSearch()
        XCTAssertEqual(sut.uiState.visibleRows.count, 2)
    }

    func testDeleteAsksFirstThenDeletesAndTracks() async throws {
        let project = try await store.create(name: "Contoso", items: [StackProjectFixtures.iosItem])
        let sut = makeSUT()
        await sut.load()
        let row = try XCTUnwrap(sut.uiState.rows.first)

        sut.requestDelete(row)
        XCTAssertEqual(sut.uiState.deleteConfirmation?.isDestructive, true)
        let stillStored = try await store.project(id: project.id)
        XCTAssertNotNil(stillStored, "nothing deleted before the confirmation")

        await sut.confirmDelete(row)

        XCTAssertNil(sut.uiState.pendingDelete)
        XCTAssertTrue(sut.uiState.rows.isEmpty)
        XCTAssertTrue(sut.uiState.showsEmptyState)
        let stored = try await store.project(id: project.id)
        XCTAssertNil(stored)
        XCTAssertEqual(analytics.trackedEvents.last,
                       .action(.deleteProject, on: .projects, result: .success, parameters: ["count": .string("1")]))
    }

    func testCancelDeleteKeepsTheProject() async throws {
        try await store.create(name: "Contoso", items: [])
        let sut = makeSUT()
        await sut.load()
        sut.requestDelete(try XCTUnwrap(sut.uiState.rows.first))

        sut.cancelDelete()

        XCTAssertNil(sut.uiState.deleteConfirmation)
        let count = try await store.projects().count
        XCTAssertEqual(count, 1)
        XCTAssertEqual(sut.uiState.rows.map(\.name), ["Contoso"])
    }

    // MARK: - Regression: "Delete Project" closed the alert without deleting

    /// The real order of a tap on "Delete Project": SwiftUI sets the alert's
    /// binding to `false` (→ `cancelDelete()`) before the button's action
    /// runs, then the action confirms the row the alert presented.
    func testConfirmAfterTheBindingResetDeletesThePresentedRow() async throws {
        let project = try await store.create(name: "Trailhead", items: [StackProjectFixtures.iosItem])
        let sut = makeSUT()
        await sut.load()
        let row = try XCTUnwrap(sut.uiState.rows.first)
        sut.requestDelete(row)

        sut.cancelDelete()
        await sut.confirmDelete(row)

        let stored = try await store.project(id: project.id)
        XCTAssertNil(stored, "the project must be deleted even though the binding reset cleared pendingDelete first")
        XCTAssertTrue(sut.uiState.rows.isEmpty)
        XCTAssertTrue(sut.uiState.showsEmptyState)
        XCTAssertNil(sut.uiState.pendingDelete)
    }

    func testABindingResetWithADeferredReloadDoesNotBringTheDeletedRowBack() async throws {
        let summit = try await store.create(name: "Summit", items: [])
        let sut = makeSUT()
        await sut.load()
        let row = try XCTUnwrap(sut.uiState.rows.first)
        sut.requestDelete(row)
        try await store.create(name: "Other", items: [])
        await sut.reloadAfterChange()

        sut.cancelDelete() // starts the deferred reload
        await sut.confirmDelete(row)

        let stored = try await store.project(id: summit.id)
        XCTAssertNil(stored)
        await projectsEventually("the list never settled on the remaining project") { sut.uiState.rows.map(\.name) == ["Other"] }
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(sut.uiState.rows.map(\.name), ["Other"], "a reload started before the deletion must not restore the row")
    }
    // MARK: - Reloads under a pending deletion (regression: the confirmation vanished)

    func testAReloadWithIdenticalDataDoesNotRepublishTheState() async throws {
        try await store.create(name: "Summit", items: [StackProjectFixtures.iosItem])
        let sut = makeSUT()
        await sut.load()
        // Let the create's change notification (and its reload) settle first.
        await projectsEventually { sut.uiState.rows.count == 1 }
        try? await Task.sleep(for: .milliseconds(100))

        var publishes = 0
        let cancellable = sut.objectWillChange.sink { publishes += 1 }
        await sut.load()
        cancellable.cancel()

        XCTAssertEqual(publishes, 0, "an identical reload must not touch uiState (it redrew the rows under the confirmation)")
    }

    func testPendingDeleteSurvivesAReload() async throws {
        try await store.create(name: "Summit", items: [])
        let sut = makeSUT()
        await sut.load()
        let row = try XCTUnwrap(sut.uiState.rows.first)
        sut.requestDelete(row)

        await sut.load()

        XCTAssertEqual(sut.uiState.pendingDelete, row)
        XCTAssertEqual(sut.uiState.deleteConfirmation, ProjectsListUiState.deleteConfirmation(for: row))
        XCTAssertEqual(sut.uiState.deleteConfirmation?.isDestructive, true)
        XCTAssertEqual(sut.uiState.deleteConfirmation?.confirmIdentifier, "projects.confirmDelete")
    }

    func testAChangeWhileConfirmingIsDeferredUntilCancel() async throws {
        try await store.create(name: "Summit", items: [])
        let sut = makeSUT()
        await sut.load()
        let row = try XCTUnwrap(sut.uiState.rows.first)
        sut.requestDelete(row)

        try await store.create(name: "Other", items: [])
        await sut.reloadAfterChange()

        XCTAssertEqual(sut.uiState.rows.map(\.name), ["Summit"], "the list under the confirmation doesn't change")
        XCTAssertEqual(sut.uiState.pendingDelete, row)

        sut.cancelDelete()

        XCTAssertNil(sut.uiState.pendingDelete)
        await projectsEventually("the deferred reload never ran") { sut.uiState.rows.count == 2 }
    }

    func testConfirmAfterADeferredChangeDeletesAndReloads() async throws {
        let summit = try await store.create(name: "Summit", items: [])
        let sut = makeSUT()
        await sut.load()
        let row = try XCTUnwrap(sut.uiState.rows.first)
        sut.requestDelete(row)
        try await store.create(name: "Other", items: [])
        await sut.reloadAfterChange()

        await sut.confirmDelete(row)

        let stored = try await store.project(id: summit.id)
        XCTAssertNil(stored)
        await projectsEventually("the deferred reload never ran") { sut.uiState.rows.map(\.name) == ["Other"] }
    }

    func testAPendingProjectDeletedElsewhereClosesTheConfirmation() async throws {
        let summit = try await store.create(name: "Summit", items: [])
        let sut = makeSUT()
        await sut.load()
        sut.requestDelete(try XCTUnwrap(sut.uiState.rows.first))

        try await store.delete(id: summit.id)
        await sut.load()

        XCTAssertNil(sut.uiState.pendingDelete)
        XCTAssertTrue(sut.uiState.rows.isEmpty)
    }
}
