import XCTest
import StackProtocols
@testable import StackConnect

/// Favorite and archive in a code host account's repository list, like an
/// app list's: the Favorites section, archived repositories out of the list
/// and its search, the archived screen (unarchive), flags kept apart from
/// the cache (a sync or a purge never wipes them), per account, removed with
/// the account, and left out of the project linking step and suggestions.
@MainActor
final class CodeRepositoryAnnotationsTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var provider: MockCodeHostProvider!
    private var factory: MockCodeHostProviderFactory!
    private var statuses: MockAccountStatusProvider!
    private var notificationCenter: NotificationCenter!

    private let one = CodeHostFixtures.repository(path: "octo/one", id: "1")
    private let two = CodeHostFixtures.repository(path: "octo/two", id: "2", branch: "develop")
    private let three = CodeHostFixtures.repository(path: "octo/three", id: "3")

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        provider = MockCodeHostProvider(host: .github)
        factory = MockCodeHostProviderFactory(provider: provider)
        statuses = MockAccountStatusProvider()
        notificationCenter = NotificationCenter()
    }

    override func tearDown() async throws {
        storage = nil
        keychain = nil
        analytics = nil
        provider = nil
        factory = nil
        statuses = nil
        notificationCenter = nil
        try await super.tearDown()
    }

    // MARK: - Helpers

    /// A stored GitHub account with a token.
    private func storedAccount(id: String = "gh-1", scope: [String]? = nil) async throws -> AccountModel {
        let account = CodeHostFixtures.account(.github, id: id, scope: scope)
        CodeHostCredentials(host: .github, token: "t").save(accountId: account.id, keychain: keychain)
        try await storage.save(account, id: account.id)
        return account
    }

    private func makeList(_ account: AccountModel) -> CodeRepositoryListViewModel {
        CodeRepositoryListViewModel(account: account, storage: storage, keychain: keychain, analytics: analytics,
                                    providers: factory, statusProvider: statuses, notificationCenter: notificationCenter)
    }

    private func makeArchived(_ account: AccountModel) -> ArchivedCodeRepositoriesViewModel {
        ArchivedCodeRepositoriesViewModel(account: account, storage: storage, analytics: analytics, notificationCenter: notificationCenter)
    }

    /// A loaded list of `repositories` (synced from the mock host).
    private func loadedList(_ repositories: [CodeRepository], account: AccountModel) async -> CodeRepositoryListViewModel {
        provider.repositoriesResult = .success(repositories)
        let sut = makeList(account)
        await sut.load()
        return sut
    }

    private func annotations(_ account: AccountModel) async throws -> [String: RecordAnnotation] {
        try await CodeRepositoryAnnotationStore(storage: storage).annotations(accountId: account.id)
    }

    // MARK: - Favorite

    func testFavoritingMovesARepositoryToTheFavoritesSection() async throws {
        let account = try await storedAccount()
        let sut = await loadedList([one, two], account: account)

        await sut.toggleFavorite(two)

        XCTAssertEqual(sut.uiState.favoriteRepositories, [two])
        XCTAssertEqual(sut.uiState.regularRepositories, [one])
        XCTAssertTrue(sut.uiState.isFavorite(two))
        XCTAssertEqual(sut.uiState.toastMessage?.text, String(localized: "Added to favorites"))
        let stored = try await annotations(account)
        XCTAssertEqual(stored[two.id]?.isFavorite, true, "saved")
        XCTAssertEqual(stored[two.id]?.accountId, account.id)
        XCTAssertEqual(analytics.actions(of: .toggleFavorite), [
            .action(.toggleFavorite, on: .codeRepositoryList, result: .success, parameters: [AnalyticsParameterKey.enabled: .bool(true)])
        ])
    }

    func testUnfavoritingPutsItBackInTheList() async throws {
        let account = try await storedAccount()
        let sut = await loadedList([one, two], account: account)
        await sut.toggleFavorite(two)

        await sut.toggleFavorite(two)

        XCTAssertTrue(sut.uiState.favoriteRepositories.isEmpty)
        XCTAssertEqual(sut.uiState.regularRepositories, [one, two])
        XCTAssertEqual(sut.uiState.toastMessage?.text, String(localized: "Removed from favorites"))
        let stored = try await annotations(account)
        XCTAssertEqual(stored[two.id]?.isFavorite, false)
        XCTAssertEqual(analytics.actions(of: .toggleFavorite).last,
                       .action(.toggleFavorite, on: .codeRepositoryList, result: .success, parameters: [AnalyticsParameterKey.enabled: .bool(false)]))
    }

    // MARK: - Archive

    func testArchivingTakesARepositoryOutOfTheList() async throws {
        let account = try await storedAccount()
        let sut = await loadedList([one, two], account: account)
        await sut.toggleFavorite(one)

        await sut.toggleArchive(one)

        XCTAssertEqual(sut.uiState.filteredRepositories, [two])
        XCTAssertTrue(sut.uiState.favoriteRepositories.isEmpty, "an archived favorite leaves the Favorites section too")
        XCTAssertEqual(sut.uiState.archivedCount, 1)
        XCTAssertEqual(sut.uiState.repositories, [one, two], "still in the account's list, for the archived screen")
        XCTAssertEqual(sut.uiState.toastMessage?.text, StackHideAction.repositoryToast(isHidden: true))
        XCTAssertEqual(sut.uiState.toastMessage?.icon, "eye.slash")
        let stored = try await annotations(account)
        XCTAssertEqual(stored[one.id]?.isArchived, true)
        XCTAssertEqual(analytics.actions(of: .toggleArchive), [
            .action(.toggleArchive, on: .codeRepositoryList, result: .success, parameters: [AnalyticsParameterKey.enabled: .bool(true)])
        ])
    }

    func testUnarchivingFromTheListPutsItBack() async throws {
        let account = try await storedAccount()
        let sut = await loadedList([one, two], account: account)
        await sut.toggleArchive(one)

        await sut.toggleArchive(one)

        XCTAssertEqual(sut.uiState.filteredRepositories, [one, two])
        XCTAssertEqual(sut.uiState.archivedCount, 0)
        XCTAssertEqual(sut.uiState.toastMessage?.text, StackHideAction.repositoryToast(isHidden: false))
        XCTAssertEqual(sut.uiState.toastMessage?.icon, "eye")
    }

    func testEveryRepositoryArchivedIsAnEmptyListWithTheArchivedButton() async throws {
        let account = try await storedAccount()
        let sut = await loadedList([one, two], account: account)
        XCTAssertFalse(sut.uiState.isEveryRepositoryArchived)

        await sut.toggleArchive(one)
        XCTAssertFalse(sut.uiState.isEveryRepositoryArchived)
        await sut.toggleArchive(two)

        XCTAssertTrue(sut.uiState.filteredRepositories.isEmpty)
        XCTAssertTrue(sut.uiState.isEveryRepositoryArchived)
    }

    func testAnEmptyListIsNotEveryRepositoryArchived() async throws {
        let account = try await storedAccount()
        let sut = await loadedList([], account: account)

        XCTAssertFalse(sut.uiState.isEveryRepositoryArchived)
    }

    // MARK: - Search

    func testSearchAppliesToBothSectionsAndLeavesArchivedOut() async throws {
        let account = try await storedAccount()
        let sut = await loadedList([one, two, three], account: account)
        await sut.toggleFavorite(one)
        await sut.toggleArchive(three)

        sut.uiState.searchQuery = "octo"
        XCTAssertEqual(sut.uiState.favoriteRepositories, [one])
        XCTAssertEqual(sut.uiState.regularRepositories, [two])

        sut.uiState.searchQuery = "develop"
        XCTAssertTrue(sut.uiState.favoriteRepositories.isEmpty)
        XCTAssertEqual(sut.uiState.regularRepositories, [two])

        sut.uiState.searchQuery = "ONE"
        XCTAssertEqual(sut.uiState.favoriteRepositories, [one])
        XCTAssertTrue(sut.uiState.regularRepositories.isEmpty)

        sut.uiState.searchQuery = "three"
        XCTAssertTrue(sut.uiState.filteredRepositories.isEmpty, "archived repositories stay out of the list's search")
    }

    // MARK: - Persistence

    func testFlagsSurviveASyncAndACachePurge() async throws {
        let account = try await storedAccount()
        let first = await loadedList([one, two, three], account: account)
        await first.toggleFavorite(one)
        await first.toggleArchive(two)

        // A new screen: the sync rewrites the cache, the flags stay.
        let synced = await loadedList([three, two, one], account: account)
        XCTAssertEqual(synced.uiState.favoriteRepositories, [one])
        XCTAssertEqual(synced.uiState.regularRepositories, [three])
        XCTAssertTrue(synced.uiState.isArchived(two))

        // The cache is purged (and the host is unreachable): once the list
        // comes back, so do its flags.
        try await storage.delete(CodeRepositoryListCache.self, id: CodeRepositoryListCache.storageId(accountId: account.id))
        provider.repositoriesResult = .failure(.offline)
        let purged = makeList(account)
        await purged.load()
        XCTAssertTrue(purged.uiState.repositories.isEmpty)
        XCTAssertTrue(purged.uiState.isFavorite(one), "read apart from the cache")
        XCTAssertTrue(purged.uiState.isArchived(two))

        let resynced = await loadedList([one, two, three], account: account)
        XCTAssertEqual(resynced.uiState.favoriteRepositories, [one])
        XCTAssertEqual(resynced.uiState.regularRepositories, [three])
    }

    func testFlagsArePerAccount() async throws {
        let first = try await storedAccount(id: "gh-1")
        let second = try await storedAccount(id: "gh-2")
        let firstList = await loadedList([one, two], account: first)
        await firstList.toggleFavorite(one)
        await firstList.toggleArchive(two)

        let secondList = await loadedList([one, two], account: second)

        XCTAssertTrue(secondList.uiState.favoriteRepositories.isEmpty, "the same repository in another account keeps its own flags")
        XCTAssertEqual(secondList.uiState.filteredRepositories, [one, two])
        let firstStored = try await annotations(first)
        let secondStored = try await annotations(second)
        XCTAssertEqual(Set(firstStored.keys), [one.id, two.id])
        XCTAssertTrue(secondStored.isEmpty)
    }

    func testNoFlagIsSavedOnceTheAccountIsGone() async throws {
        let account = try await storedAccount()
        let sut = await loadedList([one], account: account)
        try await storage.delete(AccountModel.self, id: account.id)

        await sut.toggleFavorite(one)
        await sut.toggleArchive(one)

        XCTAssertFalse(sut.uiState.isFavorite(one))
        XCTAssertFalse(sut.uiState.isArchived(one))
        let stored = try await annotations(account)
        XCTAssertTrue(stored.isEmpty, "no orphan annotation")
        XCTAssertTrue(analytics.actions(of: .toggleFavorite).isEmpty)
    }

    func testDeletingTheAccountRemovesItsFlagsOnly() async throws {
        let account = try await storedAccount(id: "gh-1")
        let other = try await storedAccount(id: "gh-2")
        let list = await loadedList([one, two], account: account)
        await list.toggleFavorite(one)
        await list.toggleArchive(two)
        let otherList = await loadedList([one], account: other)
        await otherList.toggleFavorite(one)

        try await AccountCascadeDeleter.delete(account, storage: storage, keychain: keychain)

        let deleted = try await annotations(account)
        let kept = try await annotations(other)
        XCTAssertTrue(deleted.isEmpty)
        XCTAssertEqual(kept[one.id]?.isFavorite, true, "the other account keeps its flags")
    }

    // MARK: - Archived screen

    func testTheArchivedScreenListsTheArchivedRepositoriesInScope() async throws {
        let account = try await storedAccount(scope: ["octo/one", "octo/two"])
        let list = await loadedList([one, two, three], account: account)
        await list.toggleArchive(two)
        // Archived, then left out of the account's scope (a list cached
        // before the scope changed): not shown.
        try await CodeRepositoryAnnotationStore(storage: storage).setArchived(true, repository: three, accountId: account.id)
        try await storage.save(CodeRepositoryListCache(accountId: account.id, repositories: [one, two, three], fetchedAt: Date()),
                               id: CodeRepositoryListCache.storageId(accountId: account.id))

        let sut = makeArchived(account)
        await sut.load()

        XCTAssertEqual(sut.uiState.repositories, [two])
        XCTAssertFalse(sut.uiState.isLoading)
    }

    func testTheArchivedScreenSearches() async throws {
        let account = try await storedAccount()
        let list = await loadedList([one, two, three], account: account)
        await list.toggleArchive(one)
        await list.toggleArchive(two)
        let sut = makeArchived(account)
        await sut.load()

        sut.uiState.searchQuery = "develop"
        XCTAssertEqual(sut.uiState.filteredRepositories, [two])
        sut.uiState.searchQuery = "ONE"
        XCTAssertEqual(sut.uiState.filteredRepositories, [one])
        sut.uiState.searchQuery = " "
        XCTAssertEqual(sut.uiState.filteredRepositories, [one, two])
    }

    func testTheArchivedScreenIsEmptyWithoutArchivedRepositories() async throws {
        let account = try await storedAccount()
        _ = await loadedList([one, two], account: account)
        let sut = makeArchived(account)

        await sut.load()

        XCTAssertTrue(sut.uiState.filteredRepositories.isEmpty)
    }

    func testUnarchivingFromTheArchivedScreenPutsItBackInTheList() async throws {
        let account = try await storedAccount()
        let list = await loadedList([one, two], account: account)
        await list.toggleArchive(one)
        let sut = makeArchived(account)
        await sut.load()
        let posted = expectation(forNotification: .codeRepositoryAnnotationsDidChange, object: account.id, notificationCenter: notificationCenter)

        await sut.unarchive(one)

        await fulfillment(of: [posted], timeout: 2)
        XCTAssertTrue(sut.uiState.repositories.isEmpty)
        XCTAssertEqual(sut.uiState.toastMessage?.text, StackHideAction.repositoryToast(isHidden: false))
        XCTAssertEqual(sut.uiState.toastMessage?.icon, "eye")
        let stored = try await annotations(account)
        XCTAssertEqual(stored[one.id]?.isArchived, false)
        XCTAssertEqual(analytics.actions(of: .toggleArchive).last,
                       .action(.toggleArchive, on: .archivedCodeRepositories, result: .success, parameters: [AnalyticsParameterKey.enabled: .bool(false)]))

        // The open list re-reads its flags.
        try await waitUntil { list.uiState.filteredRepositories == [one, two] }
        XCTAssertEqual(list.uiState.archivedCount, 0)
    }

    func testTheArchivedScreenDoesNotUnarchiveOnceTheAccountIsGone() async throws {
        let account = try await storedAccount()
        let list = await loadedList([one], account: account)
        await list.toggleArchive(one)
        let sut = makeArchived(account)
        await sut.load()
        try await storage.delete(AccountModel.self, id: account.id)

        await sut.unarchive(one)

        XCTAssertEqual(sut.uiState.repositories, [one])
        let stored = try await annotations(account)
        XCTAssertEqual(stored[one.id]?.isArchived, true)
    }

    // MARK: - Projects

    func testArchivedRepositoriesAreLeftOutOfTheLinkingStepAndSuggestions() async throws {
        let account = try await storedAccount()
        let list = await loadedList([one, two], account: account)
        await list.toggleArchive(two)
        let loader = ProjectLinkCandidatesLoader(storage: storage)

        let sections = await loader.sections(firebase: .empty)
        let inventory = await loader.suggestionInventory()

        let section = try XCTUnwrap(sections.first { $0.service == .repository(.github) })
        XCTAssertEqual(section.candidates.map(\.detail), ["octo/one"])
        XCTAssertEqual(inventory.repositories.map(\.path), ["octo/one"])
    }

    func testAnArchivedLinkedRepositoryStillResolves() async throws {
        let account = try await storedAccount()
        let list = await loadedList([one], account: account)
        await list.toggleArchive(one)

        let entries = await ProjectRepositoryCatalog.entries(for: [one.linkedItemRef(accountId: account.id)], storage: storage)

        XCTAssertEqual(entries.first?.repository, one, "a project's existing link keeps resolving, like an archived app's")
    }

    // MARK: - Waiting

    private func waitUntil(timeout: TimeInterval = 2, _ condition: @MainActor () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { return XCTFail("Timed out") }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
}
