import XCTest
@testable import StackConnect

@MainActor
final class StackProjectItemPickerViewModelTests: XCTestCase {

    private var firebase: StubStackProjectFirebaseLoader!
    private var analytics: MockAnalyticsTracker!
    private var accountSync: StubStackProjectAccountSync!
    private var notificationCenter: NotificationCenter!
    /// What each Done handed over.
    private var applied: [[StackProjectItem]] = []

    override func setUp() async throws {
        try await super.setUp()
        firebase = StubStackProjectFirebaseLoader()
        analytics = MockAnalyticsTracker()
        accountSync = StubStackProjectAccountSync()
        notificationCenter = NotificationCenter()
        applied = []
    }

    override func tearDown() async throws {
        firebase = nil
        analytics = nil
        accountSync = nil
        notificationCenter = nil
        applied = []
        try await super.tearDown()
    }

    private func makeSUT(selection: [StackProjectItem] = [],
                         inventory: StackProjectInventoryLoading = StubStackProjectInventoryLoader()) -> StackProjectItemPickerViewModel {
        StackProjectItemPickerViewModel(selection: selection, inventory: inventory, firebaseLoader: firebase,
                                        accountSync: accountSync, analytics: analytics,
                                        notificationCenter: notificationCenter) { [weak self] in
            self?.applied.append($0)
        }
    }

    // MARK: - From the caches

    /// The inventory read from the same caches the account screens fill:
    /// App Store apps, the Google Play list, the recorded Firebase projects
    /// and the repository lists; hidden apps are left out.
    func testListsEveryProvidersCachedItemsPerAccount() async throws {
        let storage = MockPersistentStorable()
        try await StackProjectFixtures.seed(storage)
        let loader = StackProjectInventoryLoader(storage: storage, firebaseProjects: { StackProjectFixtures.recordedFirebase })
        let sut = makeSUT(inventory: loader)

        await sut.load()

        XCTAssertEqual(sut.uiState.sections.map(\.account.id), ["asc", "play", "fb", "gh", "az"])
        XCTAssertEqual(sut.uiState.sections.map { $0.candidates.map(\.item) }, [
            [StackProjectFixtures.iosItem],
            [StackProjectFixtures.androidItem],
            [StackProjectFixtures.firebaseItem],
            [StackProjectFixtures.githubItem],
            [StackProjectFixtures.azureItem]
        ])
        XCTAssertEqual(sut.uiState.sections.first?.candidates.first?.detail, "com.contoso.app")
        XCTAssertTrue(firebase.requestedAccountIds.isEmpty, "Firebase projects were cached: no network")
    }

    func testTheAccountScopeNarrowsTheCachedItems() async throws {
        let storage = MockPersistentStorable()
        let scoped = AccountModel(id: "az", name: "Contoso Azure", providerType: .azureDevOps,
                                  appsBundles: ["contoso/Mobile/other"], authMethod: .accessToken)
        try await StackProjectFixtures.seed(storage, accounts: [scoped])
        let sut = makeSUT(inventory: StackProjectInventoryLoader(storage: storage, firebaseProjects: { [] }))

        await sut.load()

        XCTAssertEqual(sut.uiState.sections.map(\.candidates.count), [0])
    }

    func testAFirebaseAccountWithNothingCachedLoadsItsProjectsLive() async {
        var inventory = StackProjectFixtures.inventory()
        inventory.firebaseProjects = [:]
        firebase.results["fb"] = .success([StackProjectFixtures.firebaseProject])
        let sut = makeSUT(inventory: StubStackProjectInventoryLoader(inventory))

        await sut.load()

        XCTAssertEqual(firebase.requestedAccountIds, ["fb"])
        let section = sut.uiState.sections.first { $0.account.id == "fb" }
        XCTAssertEqual(section?.state, .loaded)
        XCTAssertEqual(section?.candidates.map(\.item), [StackProjectFixtures.firebaseItem])
    }

    func testAFailedFirebaseLoadCanBeRetried() async {
        var inventory = StackProjectFixtures.inventory()
        inventory.firebaseProjects = [:]
        firebase.results["fb"] = .failure(URLError(.notConnectedToInternet))
        let sut = makeSUT(inventory: StubStackProjectInventoryLoader(inventory))

        await sut.load()
        guard case .failed? = sut.uiState.sections.first(where: { $0.account.id == "fb" })?.state else {
            return XCTFail("Expected a failed section")
        }

        firebase.results["fb"] = .success([StackProjectFixtures.firebaseProject])
        await sut.retry(accountId: "fb")

        XCTAssertEqual(sut.uiState.sections.first { $0.account.id == "fb" }?.candidates.count, 1)
    }

    // MARK: - Selection

    func testToggleSelectsAndDeselectsWithoutApplyingAnything() async {
        let sut = makeSUT(selection: [StackProjectFixtures.iosItem])
        await sut.load()

        sut.toggle(StackProjectFixtures.azureItem)
        XCTAssertTrue(sut.uiState.isSelected(StackProjectFixtures.azureItem))
        sut.toggle(StackProjectFixtures.iosItem)
        XCTAssertFalse(sut.uiState.isSelected(StackProjectFixtures.iosItem))

        XCTAssertTrue(applied.isEmpty, "selection changes apply only on Done")
        XCTAssertTrue(sut.uiState.hasChanges)
    }

    // MARK: - Done / Back

    func testDoneAppliesTheSelection() async {
        let sut = makeSUT(selection: [StackProjectFixtures.iosItem])
        await sut.load()
        sut.toggle(StackProjectFixtures.azureItem)
        sut.toggle(StackProjectFixtures.iosItem)

        sut.done()

        XCTAssertEqual(applied, [[StackProjectFixtures.azureItem]])
        XCTAssertEqual(analytics.trackedEvents.last, .buttonTap(.done, on: .projectItemPicker))
    }

    func testBackWithoutChangesLeavesSilently() async {
        let sut = makeSUT(selection: [StackProjectFixtures.iosItem])
        await sut.load()

        XCTAssertTrue(sut.requestLeave())

        XCTAssertFalse(sut.uiState.isConfirmingDiscard)
        XCTAssertTrue(applied.isEmpty)
        XCTAssertEqual(analytics.trackedEvents.last, .buttonTap(.back, on: .projectItemPicker))
    }

    /// Selecting then deselecting the same item is no change: no alert.
    func testAChangeUndoneByHandIsNoChange() async {
        let sut = makeSUT(selection: [StackProjectFixtures.iosItem])
        await sut.load()
        sut.toggle(StackProjectFixtures.azureItem)
        sut.toggle(StackProjectFixtures.azureItem)

        XCTAssertFalse(sut.uiState.hasChanges)
        XCTAssertTrue(sut.requestLeave())
    }

    func testBackWithChangesAsksFirst() async {
        let sut = makeSUT(selection: [])
        await sut.load()
        sut.toggle(StackProjectFixtures.androidItem)

        XCTAssertFalse(sut.requestLeave(), "the picker stays until the user answers")

        XCTAssertTrue(sut.uiState.isConfirmingDiscard)
        XCTAssertTrue(applied.isEmpty)
    }

    func testDiscardRestoresTheInitialSelectionAndAppliesNothing() async {
        let sut = makeSUT(selection: [StackProjectFixtures.iosItem])
        await sut.load()
        sut.toggle(StackProjectFixtures.iosItem)
        sut.toggle(StackProjectFixtures.githubItem)
        _ = sut.requestLeave()

        sut.discardChanges()

        XCTAssertFalse(sut.uiState.isConfirmingDiscard)
        XCTAssertEqual(sut.uiState.selection, [StackProjectFixtures.iosItem])
        XCTAssertFalse(sut.uiState.hasChanges)
        XCTAssertTrue(applied.isEmpty)
        XCTAssertEqual(analytics.trackedEvents.last, .buttonTap(.discard, on: .projectItemPicker))
    }

    /// Regression: SwiftUI resets the alert's binding (the view sets
    /// `isConfirmingDiscard = false`) before "Discard"'s action runs. Discard
    /// must still restore the selection, and only Discard is tracked.
    func testDiscardAfterTheBindingResetStillDiscards() async {
        let sut = makeSUT(selection: [StackProjectFixtures.iosItem])
        await sut.load()
        sut.toggle(StackProjectFixtures.githubItem)
        _ = sut.requestLeave()

        sut.uiState.isConfirmingDiscard = false
        sut.discardChanges()

        XCTAssertEqual(sut.uiState.selection, [StackProjectFixtures.iosItem])
        XCTAssertFalse(sut.uiState.hasChanges)
        XCTAssertTrue(applied.isEmpty)
        XCTAssertFalse(analytics.trackedEvents.contains(.buttonTap(.keepEditing, on: .projectItemPicker)))
        XCTAssertEqual(analytics.trackedEvents.last, .buttonTap(.discard, on: .projectItemPicker))
    }

    func testKeepEditingKeepsTheChanges() async {
        let sut = makeSUT(selection: [])
        await sut.load()
        sut.toggle(StackProjectFixtures.androidItem)
        _ = sut.requestLeave()

        sut.keepEditing()

        XCTAssertFalse(sut.uiState.isConfirmingDiscard)
        XCTAssertEqual(sut.uiState.selection, [StackProjectFixtures.androidItem])
        XCTAssertEqual(analytics.trackedEvents.last, .buttonTap(.keepEditing, on: .projectItemPicker))
    }

    // MARK: - Add Account

    func testTheAddAccountRowHidesWhileSearching() async {
        let sut = makeSUT()
        await sut.load()
        XCTAssertTrue(sut.uiState.showsAddAccountRow)

        sut.uiState.query = "cont"

        XCTAssertFalse(sut.uiState.showsAddAccountRow)
    }

    /// The wizard saved an account (`.accountsDidChange`): its section shows
    /// and the unsaved selection survives, so Done and Discard still work.
    func testAnAccountAddedWhileOpenShowsItsSectionAndKeepsTheSelection() async throws {
        var inventory = StackProjectFixtures.inventory()
        inventory.accounts.removeAll { $0.id == "gh" }
        inventory.repositories["gh"] = nil
        let loader = StubStackProjectInventoryLoader(inventory)
        let sut = makeSUT(selection: [StackProjectFixtures.iosItem], inventory: loader)
        await sut.load()
        sut.toggle(StackProjectFixtures.androidItem)
        XCTAssertFalse(sut.uiState.sections.contains { $0.account.id == "gh" })

        loader.inventory = StackProjectFixtures.inventory()
        notificationCenter.post(name: .accountsDidChange, object: nil)

        await projectsEventually("the new account's section never showed") {
            sut.uiState.sections.contains { $0.account.id == "gh" }
        }
        let section = try XCTUnwrap(sut.uiState.sections.first { $0.account.id == "gh" })
        XCTAssertEqual(section.candidates.map(\.item), [StackProjectFixtures.githubItem])
        XCTAssertEqual(sut.uiState.selection, [StackProjectFixtures.iosItem, StackProjectFixtures.androidItem])
        XCTAssertTrue(sut.uiState.hasChanges)
        XCTAssertEqual(accountSync.syncCount, 0, "the new account had cached items: no sync")

        sut.discardChanges()
        XCTAssertEqual(sut.uiState.selection, [StackProjectFixtures.iosItem])
    }

    /// A brand-new App Store Connect account has no cached apps: the picker
    /// runs the sync that fills them, then shows them.
    func testANewAccountWithNothingCachedIsSyncedThenListed() async throws {
        let full = StackProjectFixtures.inventory()
        var withoutASC = full
        withoutASC.accounts.removeAll { $0.id == "asc" }
        withoutASC.appStoreApps["asc"] = nil
        let loader = StubStackProjectInventoryLoader(withoutASC)
        let sut = makeSUT(selection: [StackProjectFixtures.githubItem], inventory: loader)
        await sut.load()

        var justAdded = full
        justAdded.appStoreApps["asc"] = nil
        loader.inventory = justAdded
        accountSync.onSync = { loader.inventory = full }

        await sut.reloadAccounts()

        XCTAssertEqual(accountSync.syncCount, 1)
        let section = try XCTUnwrap(sut.uiState.sections.first { $0.account.id == "asc" })
        XCTAssertEqual(section.state, .loaded)
        XCTAssertEqual(section.candidates.map(\.item), [StackProjectFixtures.iosItem])
        XCTAssertEqual(sut.uiState.selection, [StackProjectFixtures.githubItem])
    }

    func testANewAccountStillEmptyAfterTheSyncShowsTheHint() async throws {
        var withoutPlay = StackProjectFixtures.inventory()
        withoutPlay.accounts.removeAll { $0.id == "play" }
        withoutPlay.googlePlayApps["play"] = nil
        let loader = StubStackProjectInventoryLoader(withoutPlay)
        let sut = makeSUT(inventory: loader)
        await sut.load()

        var justAdded = StackProjectFixtures.inventory()
        justAdded.googlePlayApps["play"] = nil
        loader.inventory = justAdded

        await sut.reloadAccounts()

        XCTAssertEqual(accountSync.syncCount, 1)
        let section = try XCTUnwrap(sut.uiState.sections.first { $0.account.id == "play" })
        XCTAssertEqual(section.state, .loaded)
        XCTAssertTrue(section.candidates.isEmpty, "the view shows the \"open it once\" hint")
    }

    func testANewFirebaseAccountLoadsLiveWithoutASync() async throws {
        var withoutFirebase = StackProjectFixtures.inventory()
        withoutFirebase.accounts.removeAll { $0.id == "fb" }
        withoutFirebase.firebaseProjects = [:]
        let loader = StubStackProjectInventoryLoader(withoutFirebase)
        let sut = makeSUT(inventory: loader)
        await sut.load()
        firebase.results["fb"] = .success([StackProjectFixtures.firebaseProject])

        var justAdded = StackProjectFixtures.inventory()
        justAdded.firebaseProjects = [:]
        loader.inventory = justAdded
        await sut.reloadAccounts()

        XCTAssertEqual(firebase.requestedAccountIds, ["fb"])
        XCTAssertEqual(accountSync.syncCount, 0)
        let section = try XCTUnwrap(sut.uiState.sections.first { $0.account.id == "fb" })
        XCTAssertEqual(section.candidates.map(\.item), [StackProjectFixtures.firebaseItem])
    }

    func testASectionLoadedLiveKeepsItsItemsOnAReload() async throws {
        var inventory = StackProjectFixtures.inventory()
        inventory.firebaseProjects = [:]
        firebase.results["fb"] = .success([StackProjectFixtures.firebaseProject])
        let sut = makeSUT(inventory: StubStackProjectInventoryLoader(inventory))
        await sut.load()

        await sut.reloadAccounts()

        XCTAssertEqual(firebase.requestedAccountIds, ["fb"], "not loaded again")
        let section = try XCTUnwrap(sut.uiState.sections.first { $0.account.id == "fb" })
        XCTAssertEqual(section.candidates.map(\.item), [StackProjectFixtures.firebaseItem])
    }

    // MARK: - Search

    func testSearchMatchesItemsAndAccounts() async {
        let sut = makeSUT(inventory: StubStackProjectInventoryLoader())
        await sut.load()

        sut.uiState.query = "contoso-ios"
        XCTAssertEqual(sut.uiState.visibleSections.flatMap(\.candidates).map(\.item), [StackProjectFixtures.azureItem])

        sut.uiState.query = "com.contoso.android"
        XCTAssertEqual(sut.uiState.visibleSections.map(\.account.id), ["play"])

        sut.uiState.query = "Octo"
        XCTAssertEqual(sut.uiState.visibleSections.flatMap(\.candidates).map(\.item), [StackProjectFixtures.githubItem],
                       "an account name match lists its items")

        sut.uiState.query = "nothing like it"
        XCTAssertTrue(sut.uiState.showsNoResults)

        sut.clearSearch()
        XCTAssertEqual(sut.uiState.visibleSections.count, 5)
    }

    func testNoAccountMeansNothingToLink() async {
        let sut = makeSUT(inventory: StubStackProjectInventoryLoader(StackProjectInventory()))

        await sut.load()

        XCTAssertTrue(sut.uiState.showsNoAccounts)
    }
}
