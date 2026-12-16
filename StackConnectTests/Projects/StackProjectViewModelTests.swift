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
                              firebaseLoader: StubStackProjectFirebaseLoader(),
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

    func testTheDescriptionIsShownUnderTheName() async throws {
        let described = try await store.create(name: "Contoso", description: "Charging apps", color: nil,
                                                items: [StackProjectFixtures.iosItem])
        let plain = try await store.create(name: "Plain", items: [])
        let sut = makeSUT(described)
        let plainSUT = makeSUT(plain)

        await sut.load()
        await plainSUT.load()

        XCTAssertEqual(sut.uiState.projectDescription, "Charging apps")
        XCTAssertNil(plainSUT.uiState.projectDescription)

        // An edit elsewhere (the editor) reaches the open project.
        _ = try await store.update(id: described.id, name: "Contoso", description: "Charging and payments",
                                   items: [StackProjectFixtures.iosItem])
        await sut.load()
        XCTAssertEqual(sut.uiState.projectDescription, "Charging and payments")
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

    // MARK: - Favorites

    /// Favorites sit on top, in the sections' order (store, then name), and
    /// are not repeated in their store's section.
    func testFavoritesAreOnTopAndNotRepeated() async throws {
        let project = try await store.create(name: "Contoso", items: [
            StackProjectFixtures.iosItem, StackProjectFixtures.androidItem,
            StackProjectFixtures.azureItem, StackProjectFixtures.firebaseItem
        ])
        try await store.setFavorite(StackProjectFixtures.azureItem, isFavorite: true, inProject: project.id)
        try await store.setFavorite(StackProjectFixtures.iosItem, isFavorite: true, inProject: project.id)
        let sut = makeSUT(project)

        await sut.load()

        XCTAssertEqual(sut.uiState.favorites.map(\.item), [StackProjectFixtures.iosItem, StackProjectFixtures.azureItem])
        XCTAssertEqual(sut.uiState.groups.map(\.id), ["googlePlay", "firebase"])
        XCTAssertEqual(sut.uiState.itemCount, 4)
        XCTAssertTrue(sut.uiState.favorites.allSatisfy(sut.uiState.isFavorite))
    }

    func testAProjectWhoseItemsAreAllFavoritesIsNotEmpty() async throws {
        let project = try await store.create(name: "Contoso", items: [StackProjectFixtures.iosItem])
        try await store.setFavorite(StackProjectFixtures.iosItem, isFavorite: true, inProject: project.id)
        let sut = makeSUT(project)

        await sut.load()

        XCTAssertTrue(sut.uiState.groups.isEmpty)
        XCTAssertFalse(sut.uiState.showsEmptyState)
    }

    func testToggleFavoriteIsPersistedAndTracked() async throws {
        let project = try await store.create(name: "Contoso", items: [StackProjectFixtures.iosItem, StackProjectFixtures.androidItem])
        let sut = makeSUT(project)
        await sut.load()
        let android = try XCTUnwrap(sut.uiState.groups.flatMap(\.items).first { $0.item == StackProjectFixtures.androidItem })

        await sut.toggleFavorite(android)

        XCTAssertEqual(sut.uiState.favorites.map(\.item), [StackProjectFixtures.androidItem])
        XCTAssertEqual(sut.uiState.groups.map(\.id), ["apple"])
        var stored = try await store.project(id: project.id)
        XCTAssertEqual(stored?.favoriteItems, [StackProjectFixtures.androidItem])
        XCTAssertEqual(analytics.trackedEvents.suffix(2), [
            .buttonTap(.favorite, on: .projectDetail),
            .action(.toggleFavorite, on: .projectDetail, result: .success, parameters: [AnalyticsParameterKey.enabled: .bool(true)])
        ])

        await sut.toggleFavorite(android)

        XCTAssertTrue(sut.uiState.favorites.isEmpty)
        XCTAssertEqual(sut.uiState.groups.map(\.id), ["apple", "googlePlay"])
        stored = try await store.project(id: project.id)
        XCTAssertEqual(stored?.favoriteItems, [])
        XCTAssertEqual(analytics.trackedEvents.suffix(2), [
            .buttonTap(.unfavorite, on: .projectDetail),
            .action(.toggleFavorite, on: .projectDetail, result: .success, parameters: [AnalyticsParameterKey.enabled: .bool(false)])
        ])
    }

    /// The swipe's Favorite works for every kind: each item moves into
    /// Favorites and back out to its own section.
    func testFavoriteSwipeTogglesEveryKind() async throws {
        let items = [StackProjectFixtures.iosItem, StackProjectFixtures.androidItem,
                     StackProjectFixtures.firebaseItem, StackProjectFixtures.githubItem]
        let project = try await store.create(name: "Contoso", items: items)
        let sut = makeSUT(project)
        await sut.load()

        for item in sut.uiState.groups.flatMap(\.items) {
            await sut.toggleFavorite(item)
        }
        XCTAssertEqual(Set(sut.uiState.favorites.map(\.item)), Set(items))
        XCTAssertTrue(sut.uiState.groups.isEmpty)

        for item in sut.uiState.favorites {
            await sut.toggleFavorite(item)
        }
        XCTAssertTrue(sut.uiState.favorites.isEmpty)
        XCTAssertEqual(sut.uiState.groups.map(\.id), ["apple", "googlePlay", "firebase", "code"])
        let stored = try await store.project(id: project.id)
        XCTAssertEqual(stored?.favoriteItems, [])
    }

    /// A pin that can't be saved (the project was deleted meanwhile) shows a
    /// toast and is tracked as a failure.
    func testAFailedFavoriteIsTrackedAsAFailure() async throws {
        let project = try await store.create(name: "Contoso", items: [StackProjectFixtures.iosItem])
        let sut = makeSUT(project)
        await sut.load()
        let ios = try XCTUnwrap(sut.uiState.groups.first?.items.first)
        try await store.delete(id: project.id)

        await sut.toggleFavorite(ios)

        XCTAssertNotNil(sut.uiState.toastMessage)
        XCTAssertEqual(analytics.trackedEvents.last,
                       .action(.toggleFavorite, on: .projectDetail, result: .failure, parameters: [AnalyticsParameterKey.enabled: .bool(true)]))
    }

    /// A reopened screen shows the favorites saved before.
    func testFavoritesSurviveAReload() async throws {
        let project = try await store.create(name: "Contoso", items: [StackProjectFixtures.iosItem, StackProjectFixtures.githubItem])
        let first = makeSUT(project)
        await first.load()
        let github = try XCTUnwrap(first.uiState.groups.flatMap(\.items).first { $0.item == StackProjectFixtures.githubItem })
        await first.toggleFavorite(github)

        let second = makeSUT(project)
        await second.load()

        XCTAssertEqual(second.uiState.favorites.map(\.item), [StackProjectFixtures.githubItem])
    }

    // MARK: - Remove (swipe)

    func testRemoveUnlinksTheItemAndItsFavorite() async throws {
        let project = try await store.create(name: "Contoso", items: [StackProjectFixtures.iosItem, StackProjectFixtures.androidItem])
        try await store.setFavorite(StackProjectFixtures.iosItem, isFavorite: true, inProject: project.id)
        let sut = makeSUT(project)
        await sut.load()
        let ios = try XCTUnwrap(sut.uiState.favorites.first)

        await sut.remove(ios)

        XCTAssertTrue(sut.uiState.favorites.isEmpty)
        XCTAssertEqual(sut.uiState.groups.flatMap(\.items).map(\.item), [StackProjectFixtures.androidItem])
        let stored = try await store.project(id: project.id)
        XCTAssertEqual(stored?.items, [StackProjectFixtures.androidItem])
        XCTAssertEqual(stored?.favoriteItems, [])
        XCTAssertEqual(analytics.trackedEvents.last, .buttonTap(.remove, on: .projectDetail))
    }

    func testRemovingTheLastItemShowsTheLinkPrompt() async throws {
        let project = try await store.create(name: "Contoso", items: [StackProjectFixtures.iosItem])
        let sut = makeSUT(project)
        await sut.load()
        let ios = try XCTUnwrap(sut.uiState.groups.first?.items.first)

        await sut.remove(ios)

        XCTAssertTrue(sut.uiState.showsEmptyState)
    }

    func testRemoveFromAProjectDeletedMeanwhileShowsAToast() async throws {
        let project = try await store.create(name: "Contoso", items: [StackProjectFixtures.iosItem])
        let sut = makeSUT(project)
        await sut.load()
        let ios = try XCTUnwrap(sut.uiState.groups.first?.items.first)
        try await store.delete(id: project.id)

        await sut.remove(ios)

        XCTAssertNotNil(sut.uiState.toastMessage)
    }

    // MARK: - Link Items (empty project)

    /// The empty project's "Link Items": Done saves the selection to the
    /// project right away.
    func testLinkItemsDoneSavesToTheProject() async throws {
        let project = try await store.create(name: "Contoso", items: [])
        let sut = makeSUT(project)
        await sut.load()
        XCTAssertTrue(sut.uiState.showsEmptyState)

        let picker = sut.makePickerViewModel()
        await picker.load()
        XCTAssertEqual(picker.uiState.selection, [])
        picker.toggle(StackProjectFixtures.iosItem)
        picker.toggle(StackProjectFixtures.azureItem)
        picker.done()

        await projectsEventually { sut.uiState.groups.map(\.id) == ["apple", "code"] }
        let stored = try await store.project(id: project.id)
        XCTAssertEqual(stored?.items, [StackProjectFixtures.iosItem, StackProjectFixtures.azureItem])
        XCTAssertEqual(stored?.name, "Contoso")
        XCTAssertFalse(sut.uiState.showsEmptyState)
    }

    /// Cancel with changes asks; Discard leaves the project untouched.
    func testLinkItemsDiscardSavesNothing() async throws {
        let project = try await store.create(name: "Contoso", items: [])
        let sut = makeSUT(project)
        await sut.load()

        let picker = sut.makePickerViewModel()
        await picker.load()
        picker.toggle(StackProjectFixtures.androidItem)
        XCTAssertFalse(picker.requestLeave())
        XCTAssertTrue(picker.uiState.isConfirmingDiscard)
        picker.discardChanges()

        let stored = try await store.project(id: project.id)
        XCTAssertEqual(stored?.items, [])
        XCTAssertTrue(sut.uiState.showsEmptyState)
    }

    func testLinkItemsCancelWithoutChangesLeavesSilently() async throws {
        let project = try await store.create(name: "Contoso", items: [])
        let sut = makeSUT(project)
        await sut.load()

        let picker = sut.makePickerViewModel()
        await picker.load()

        XCTAssertTrue(picker.requestLeave())
        XCTAssertFalse(picker.uiState.isConfirmingDiscard)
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

    /// Regression: the real order of a tap on the confirmation's "Delete
    /// Project": SwiftUI resets the binding (→ `cancelDelete()`) before the
    /// button's action confirms.
    func testConfirmAfterTheBindingResetStillDeletes() async throws {
        let project = try await store.create(name: "Trailhead", items: [])
        let sut = makeSUT(project)
        await sut.load()
        sut.requestDelete()

        sut.cancelDelete()
        let deleted = await sut.confirmDelete()

        XCTAssertTrue(deleted)
        let stored = try await store.project(id: project.id)
        XCTAssertNil(stored)
    }

    func testCancelAloneKeepsTheProject() async throws {
        let project = try await store.create(name: "Trailhead", items: [])
        let sut = makeSUT(project)
        await sut.load()
        sut.requestDelete()

        sut.cancelDelete()

        XCTAssertFalse(sut.uiState.isConfirmingDelete)
        XCTAssertNil(sut.uiState.deleteConfirmation)
        let stored = try await store.project(id: project.id)
        XCTAssertNotNil(stored)
        XCTAssertEqual(sut.uiState.title, "Trailhead")
    }

    func testAProjectDeletedElsewhereShowsAsMissing() async throws {
        let project = try await store.create(name: "Contoso", items: [])
        try await store.delete(id: project.id)
        let sut = makeSUT(project)

        await sut.load()

        XCTAssertTrue(sut.uiState.isMissing)
    }
    func testAReloadWithIdenticalDataDoesNotRepublishTheState() async throws {
        let project = try await store.create(name: "Summit", items: [StackProjectFixtures.iosItem])
        let sut = makeSUT(project)
        await sut.load()
        try? await Task.sleep(for: .milliseconds(100))

        var publishes = 0
        let cancellable = sut.objectWillChange.sink { publishes += 1 }
        await sut.load()
        cancellable.cancel()

        XCTAssertEqual(publishes, 0, "an identical reload must not touch uiState")
    }

    func testAChangeWhileConfirmingDeleteIsDeferredUntilCancel() async throws {
        let project = try await store.create(name: "Summit", items: [])
        let sut = makeSUT(project)
        await sut.load()
        sut.requestDelete()

        try await store.update(id: project.id, name: "Renamed", description: nil, items: [])
        await sut.reloadAfterChange()

        XCTAssertEqual(sut.uiState.title, "Summit", "the screen under the confirmation doesn't change")
        XCTAssertTrue(sut.uiState.isConfirmingDelete)
        XCTAssertNotNil(sut.uiState.deleteConfirmation)

        sut.cancelDelete()

        XCTAssertFalse(sut.uiState.isConfirmingDelete)
        await projectsEventually("the deferred reload never ran") { sut.uiState.title == "Renamed" }
        let stored = try await store.project(id: project.id)
        XCTAssertNotNil(stored, "cancel keeps the project")
    }
}
