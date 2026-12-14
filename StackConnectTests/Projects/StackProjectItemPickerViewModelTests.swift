import XCTest
@testable import StackConnect

@MainActor
final class StackProjectItemPickerViewModelTests: XCTestCase {

    private var firebase: StubStackProjectFirebaseLoader!
    private var changes: [[StackProjectItem]] = []

    override func setUp() async throws {
        try await super.setUp()
        firebase = StubStackProjectFirebaseLoader()
        changes = []
    }

    override func tearDown() async throws {
        firebase = nil
        changes = []
        try await super.tearDown()
    }

    private func makeSUT(selection: [StackProjectItem] = [], inventory: StackProjectInventoryLoading) -> StackProjectItemPickerViewModel {
        StackProjectItemPickerViewModel(selection: selection, inventory: inventory, firebaseLoader: firebase) { [weak self] in
            self?.changes.append($0)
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

    func testToggleSelectsAndDeselectsAndReportsEachChange() async {
        let sut = makeSUT(selection: [StackProjectFixtures.iosItem], inventory: StubStackProjectInventoryLoader())
        await sut.load()

        sut.toggle(StackProjectFixtures.azureItem)
        XCTAssertTrue(sut.uiState.isSelected(StackProjectFixtures.azureItem))
        sut.toggle(StackProjectFixtures.iosItem)
        XCTAssertFalse(sut.uiState.isSelected(StackProjectFixtures.iosItem))

        XCTAssertEqual(changes, [
            [StackProjectFixtures.iosItem, StackProjectFixtures.azureItem],
            [StackProjectFixtures.azureItem]
        ])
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
