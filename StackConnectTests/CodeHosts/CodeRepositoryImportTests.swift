import XCTest
import StackProtocols
@testable import StackConnect

/// Importing a repository into a code host account's scope and taking one
/// out ("Not Imported Repositories", "Stop Importing"): the scope math, the
/// service's side effects (account, list cache, Today data, push webhook,
/// notifications, follow-up sync) and the screens' view models.
@MainActor
final class CodeRepositoryImportTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var provider: MockCodeHostProvider!
    private var factory: MockCodeHostProviderFactory!
    private var push: MockCIPushSubscriptionService!
    private var sync: RecordingSyncFollowUp!
    private var notificationCenter: NotificationCenter!

    private let one = CodeHostFixtures.repository(path: "octo/one", id: "1")
    private let two = CodeHostFixtures.repository(path: "octo/two", id: "2")
    private let three = CodeHostFixtures.repository(path: "octo/three", id: "3")

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        provider = MockCodeHostProvider(host: .github)
        factory = MockCodeHostProviderFactory(provider: provider)
        push = MockCIPushSubscriptionService()
        sync = RecordingSyncFollowUp()
        notificationCenter = NotificationCenter()
    }

    override func tearDown() async throws {
        storage = nil
        keychain = nil
        analytics = nil
        provider = nil
        factory = nil
        push = nil
        sync = nil
        notificationCenter = nil
        try await super.tearDown()
    }

    // MARK: - Helpers

    private func storedAccount(scope: [String]?) async throws -> AccountModel {
        let account = CodeHostFixtures.account(.github, id: "gh-1", scope: scope)
        CodeHostCredentials(host: .github, token: "t").save(accountId: account.id, keychain: keychain)
        try await storage.save(account, id: account.id)
        return account
    }

    private func storeCache(_ repositories: [CodeRepository], accountId: String = "gh-1") async throws {
        let cache = CodeRepositoryListCache(accountId: accountId, repositories: repositories, fetchedAt: Date(timeIntervalSince1970: 1_800_000_000))
        try await storage.save(cache, id: CodeRepositoryListCache.storageId(accountId: accountId))
    }

    private func makeService() -> CodeRepositoryImportService {
        CodeRepositoryImportService(storage: storage, keychain: keychain, providers: factory,
                                    pushSubscriptions: push, sync: sync, notificationCenter: notificationCenter)
    }

    private func storedScope() async throws -> [String]? {
        try await storage.fetch(AccountModel.self, id: "gh-1")?.appsBundles
    }

    private func cachedPaths() async -> [String] {
        await CodeRepositoryListCache.stored(accountId: "gh-1", storage: storage)?.repositories.map(\.fullPath) ?? []
    }

    // MARK: - Scope math

    func testNotImportedListsTheReachableRepositoriesOutOfTheScope() {
        XCTAssertEqual(CodeRepositoryImportScope.notImported([one, two, three], scope: ["octo/one"]), [two, three])
        XCTAssertEqual(CodeRepositoryImportScope.notImported([one, two], scope: nil), [], "nil: everything is imported")
        XCTAssertEqual(CodeRepositoryImportScope.notImported([one, two], scope: []), [], "empty means all as well")
    }

    func testImportingAddsThePathSorted() {
        let scope = CodeRepositoryImportScope.importing("octo/three", into: ["octo/one"], reachable: [one, two, three])

        XCTAssertEqual(scope, ["octo/one", "octo/three"])
    }

    func testImportingTheLastMissingRepositoryGoesBackToNil() {
        let scope = CodeRepositoryImportScope.importing("octo/two", into: ["octo/one"], reachable: [one, two])

        XCTAssertNil(scope, "Every reachable repository picked: nil, like the wizard, so later ones show up too")
    }

    func testImportingIntoANilScopeKeepsNil() {
        XCTAssertNil(CodeRepositoryImportScope.importing("octo/one", into: nil, reachable: [one, two]))
    }

    func testRemovingFromANilScopeKeepsEveryOtherReachableRepository() {
        let scope = CodeRepositoryImportScope.removing("octo/two", from: nil, reachable: [three, one, two])

        XCTAssertEqual(scope, ["octo/one", "octo/three"])
    }

    func testRemovingFromAnExplicitScope() {
        let scope = CodeRepositoryImportScope.removing("octo/one", from: ["octo/one", "octo/three"], reachable: [])

        XCTAssertEqual(scope, ["octo/three"])
    }

    func testRemovingTheLastRepositoryIsRefused() {
        XCTAssertNil(CodeRepositoryImportScope.removing("octo/one", from: ["octo/one"], reachable: [one, two]),
                     "An empty scope would mean every repository")
        XCTAssertNil(CodeRepositoryImportScope.removing("octo/one", from: nil, reachable: [one]))
    }

    // MARK: - Service: import

    func testImportSavesTheScopeAddsTheRepositoryToTheCacheAndTellsTheApp() async throws {
        let account = try await storedAccount(scope: ["octo/one"])
        try await storeCache([one])
        var scopeChanges = 0
        var accountChanges = 0
        let observers = [
            notificationCenter.addObserver(forName: .codeRepositoryScopeDidChange, object: nil, queue: nil) { _ in scopeChanges += 1 },
            notificationCenter.addObserver(forName: .accountsDidChange, object: nil, queue: nil) { _ in accountChanges += 1 }
        ]
        defer { observers.forEach(notificationCenter.removeObserver) }

        let saved = try await makeService().importRepository(two, account: account, reachable: [one, two, three])

        XCTAssertEqual(saved.appsBundles, ["octo/one", "octo/two"])
        let stored = try await storedScope()
        XCTAssertEqual(stored, ["octo/one", "octo/two"])
        let cached = await cachedPaths()
        XCTAssertEqual(cached, ["octo/one", "octo/two"], "It shows in the list at once")
        XCTAssertEqual(scopeChanges, 1)
        XCTAssertEqual(accountChanges, 1)
        XCTAssertEqual(sync.requests, 1, "Today / Now pick it up")
    }

    func testImportCompletingTheSetSavesNil() async throws {
        let account = try await storedAccount(scope: ["octo/one"])

        let saved = try await makeService().importRepository(two, account: account, reachable: [one, two])

        XCTAssertNil(saved.appsBundles)
        let stored = try await storedScope()
        XCTAssertNil(stored)
    }

    func testImportForAGoneAccountFails() async throws {
        let account = CodeHostFixtures.account(.github, id: "gh-1", scope: ["octo/one"])

        do {
            _ = try await makeService().importRepository(two, account: account, reachable: [one, two])
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? CodeRepositoryImportError, .missingAccount)
        }
    }

    // MARK: - Service: stop importing

    func testStopImportingFromANilScopeAsksTheHostForEveryRepository() async throws {
        let account = try await storedAccount(scope: nil)
        try await storeCache([one, two])
        provider.repositoriesResult = .success([one, two, three])

        let saved = try await makeService().stopImporting(two, account: account)

        XCTAssertEqual(saved.appsBundles, ["octo/one", "octo/three"])
        let stored = try await storedScope()
        XCTAssertEqual(stored, ["octo/one", "octo/three"])
        XCTAssertEqual(provider.repositoriesCalls, 1)
        let cached = await cachedPaths()
        XCTAssertEqual(cached, ["octo/one"], "It leaves the stored list")
        XCTAssertEqual(sync.requests, 1)
    }

    func testStopImportingFromANilScopeOfflineUsesTheStoredList() async throws {
        let account = try await storedAccount(scope: nil)
        try await storeCache([one, two, three])
        provider.repositoriesResult = .failure(.offline)

        let saved = try await makeService().stopImporting(one, account: account)

        XCTAssertEqual(saved.appsBundles, ["octo/three", "octo/two"])
    }

    func testStopImportingFromAnExplicitScopeNeedsNoHost() async throws {
        let account = try await storedAccount(scope: ["octo/one", "octo/two"])
        try await storeCache([one, two])

        let saved = try await makeService().stopImporting(one, account: account)

        XCTAssertEqual(saved.appsBundles, ["octo/two"])
        XCTAssertEqual(provider.repositoriesCalls, 0)
    }

    func testStopImportingTheOnlyRepositoryIsRefused() async throws {
        let account = try await storedAccount(scope: ["octo/one"])

        do {
            _ = try await makeService().stopImporting(one, account: account)
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? CodeRepositoryImportError, .lastRepository)
        }
        let stored = try await storedScope()
        XCTAssertEqual(stored, ["octo/one"], "Unchanged")
        XCTAssertEqual(sync.requests, 0)
    }

    func testStopImportingRemovesItsPushWebhookAndTodayData() async throws {
        let account = try await storedAccount(scope: ["octo/one", "octo/two"])
        push.items = [CIPushSubscription.fixture(accountId: account.id, path: "octo/one"),
                      CIPushSubscription.fixture(accountId: account.id, path: "octo/two", hookId: "hook-2")]
        let snapshotId = CodeHostRepositorySnapshot.storageId(accountId: account.id, repositoryId: one.id)
        let snapshot = CodeHostRepositorySnapshot(accountId: account.id, repository: one, runs: [], pullRequests: [], tags: [],
                                                  tagsFirstSeenAt: [:], fetchedAt: Date())
        try await storage.save(snapshot, id: snapshotId)

        _ = try await makeService().stopImporting(one, account: account)

        XCTAssertEqual(push.disableCalls, [one.id], "Only its webhook")
        let remaining = try await storage.fetch(CodeHostRepositorySnapshot.self, id: snapshotId)
        XCTAssertNil(remaining, "Now / Today stop showing it")
    }

    // MARK: - Not Imported view model

    private func makeNotImported(_ account: AccountModel) -> NotImportedCodeRepositoriesViewModel {
        NotImportedCodeRepositoriesViewModel(account: account, importer: makeService(), analytics: analytics)
    }

    func testNotImportedListsWhatTheScopeLeavesOut() async throws {
        let account = try await storedAccount(scope: ["octo/one"])
        provider.repositoriesResult = .success([one, two, three])
        let sut = makeNotImported(account)

        await sut.load()

        XCTAssertEqual(sut.uiState.repositories, [two, three])
        XCTAssertFalse(sut.uiState.isLoading)
        XCTAssertNil(sut.uiState.error)
        XCTAssertFalse(sut.uiState.isEverythingImported)
    }

    func testNotImportedIsEmptyWhenEverythingIsImported() async throws {
        let account = try await storedAccount(scope: ["octo/one", "octo/two"])
        provider.repositoriesResult = .success([one, two])
        let sut = makeNotImported(account)

        await sut.load()

        XCTAssertTrue(sut.uiState.isEverythingImported)
    }

    func testNotImportedShowsTheErrorAndTryAgainLoads() async throws {
        let account = try await storedAccount(scope: ["octo/one"])
        provider.repositoriesResult = .failure(.offline)
        let sut = makeNotImported(account)

        await sut.load()
        XCTAssertNotNil(sut.uiState.error)
        XCTAssertFalse(sut.uiState.isEverythingImported, "An error is not an empty list")

        provider.repositoriesResult = .success([one, two])
        await sut.load()
        XCTAssertNil(sut.uiState.error)
        XCTAssertEqual(sut.uiState.repositories, [two])
    }

    func testImportingFromTheScreenRemovesTheRowAndTracksIt() async throws {
        let account = try await storedAccount(scope: ["octo/one"])
        provider.repositoriesResult = .success([one, two, three])
        let sut = makeNotImported(account)
        await sut.load()

        await sut.importRepository(two)

        XCTAssertEqual(sut.uiState.repositories, [three])
        XCTAssertEqual(sut.uiState.account.appsBundles, ["octo/one", "octo/two"])
        XCTAssertEqual(sut.uiState.toastMessage?.text, NotImportedCodeRepositoriesCopy.importedToast)
        XCTAssertTrue(sut.uiState.importingIds.isEmpty)
        XCTAssertEqual(analytics.actions(of: .importRepository), [
            .action(.importRepository, on: .notImportedCodeRepositories, result: .success)
        ])
    }

    func testImportingTheLastOneLeavesEverythingImported() async throws {
        let account = try await storedAccount(scope: ["octo/one"])
        provider.repositoriesResult = .success([one, two])
        let sut = makeNotImported(account)
        await sut.load()

        await sut.importRepository(two)

        XCTAssertNil(sut.uiState.account.appsBundles)
        XCTAssertTrue(sut.uiState.isEverythingImported)
    }

    func testAFailedImportSaysSoAndKeepsTheRow() async throws {
        let account = try await storedAccount(scope: ["octo/one"])
        provider.repositoriesResult = .success([one, two])
        let sut = makeNotImported(account)
        await sut.load()
        try await storage.delete(AccountModel.self, id: account.id)

        await sut.importRepository(two)

        XCTAssertEqual(sut.uiState.repositories, [two])
        XCTAssertEqual(sut.uiState.toastMessage?.icon, "exclamationmark.triangle.fill")
        XCTAssertEqual(analytics.actions(of: .importRepository), [
            .action(.importRepository, on: .notImportedCodeRepositories, result: .failure)
        ])
    }

    // MARK: - Repository list

    private func makeList(_ account: AccountModel) -> CodeRepositoryListViewModel {
        CodeRepositoryListViewModel(account: account, storage: storage, keychain: keychain, analytics: analytics,
                                    providers: factory, statusProvider: MockAccountStatusProvider(),
                                    notificationCenter: notificationCenter, importer: makeService())
    }

    func testTheNotImportedRowShowsOnlyForANarrowedScope() async throws {
        let all = CodeRepositoryListUiState(account: CodeHostFixtures.account(.github, scope: nil))
        let narrowed = CodeRepositoryListUiState(account: CodeHostFixtures.account(.github, scope: ["octo/one"]))

        XCTAssertFalse(all.showsNotImportedRepositories)
        XCTAssertTrue(narrowed.showsNotImportedRepositories)
    }

    func testStopImportingFromTheListTakesItOutAndShowsTheNotImportedRow() async throws {
        let account = try await storedAccount(scope: nil)
        provider.repositoriesResult = .success([one, two])
        let sut = makeList(account)
        await sut.load()
        XCTAssertFalse(sut.uiState.showsNotImportedRepositories)

        await sut.stopImporting(two)

        XCTAssertEqual(sut.uiState.repositories, [one])
        XCTAssertEqual(sut.uiState.account.appsBundles, ["octo/one"])
        XCTAssertTrue(sut.uiState.showsNotImportedRepositories)
        XCTAssertEqual(sut.uiState.toastMessage?.text, NotImportedCodeRepositoriesCopy.stoppedToast)
        XCTAssertEqual(analytics.actions(of: .stopImportingRepository), [
            .action(.stopImportingRepository, on: .codeRepositoryList, result: .success)
        ])
    }

    func testStopImportingTheOnlyRepositoryFromTheListExplainsWhy() async throws {
        let account = try await storedAccount(scope: ["octo/one"])
        provider.repositoriesResult = .success([one, two])
        let sut = makeList(account)
        await sut.load()

        await sut.stopImporting(one)

        XCTAssertEqual(sut.uiState.repositories, [one])
        XCTAssertEqual(sut.uiState.toastMessage?.text, CodeRepositoryImportError.lastRepository.message(host: .github))
        XCTAssertEqual(analytics.actions(of: .stopImportingRepository).first,
                       .action(.stopImportingRepository, on: .codeRepositoryList, result: .failure))
    }

    func testAnImportElsewhereShowsUpInTheList() async throws {
        let account = try await storedAccount(scope: ["octo/one"])
        provider.repositoriesResult = .success([one, two])
        let sut = makeList(account)
        await sut.load()
        XCTAssertEqual(sut.uiState.repositories, [one])

        _ = try await makeService().importRepository(two, account: account, reachable: [one, two])
        await sut.scopeDidChange()

        XCTAssertEqual(Set(sut.uiState.repositories.map(\.fullPath)), ["octo/one", "octo/two"])
        XCTAssertNil(sut.uiState.account.appsBundles)
        XCTAssertFalse(sut.uiState.showsNotImportedRepositories)
    }

    // MARK: - Repository Settings

    private func makeStatus(_ repository: CodeRepository, account: AccountModel) -> CodeRepositoryImportStatusViewModel {
        CodeRepositoryImportStatusViewModel(repository: repository, account: account, storage: storage,
                                            importer: makeService(), analytics: analytics)
    }

    func testSettingsOfferStopImportingThenImportAgain() async throws {
        let account = try await storedAccount(scope: ["octo/one", "octo/two"])
        try await storeCache([one, two])
        provider.repositoriesResult = .success([one, two, three])
        let sut = makeStatus(two, account: account)

        await sut.load()
        XCTAssertEqual(sut.uiState.status, .imported)

        await sut.stopImporting()
        XCTAssertEqual(sut.uiState.status, .notImported)
        let afterStop = try await storedScope()
        XCTAssertEqual(afterStop, ["octo/one"])

        await sut.importRepository()
        XCTAssertEqual(sut.uiState.status, .imported)
        let afterImport = try await storedScope()
        XCTAssertEqual(afterImport, ["octo/one", "octo/two"])
        XCTAssertEqual(analytics.actions(of: .stopImportingRepository).map(\.parameters["screen_name"]), [.string("code_repository_settings")])
        XCTAssertEqual(analytics.actions(of: .importRepository).count, 1)
    }

    func testSettingsShowNothingForARepositoryTheTokenDoesNotReach() async throws {
        let account = try await storedAccount(scope: ["octo/one"])
        provider.repositoriesResult = .success([one])
        let elsewhere = CodeHostFixtures.repository(path: "someone/else", id: "9")
        let sut = makeStatus(elsewhere, account: account)

        await sut.load()

        XCTAssertEqual(sut.uiState.status, .unknown)
    }
}

/// Counts the follow-up syncs asked for.
@MainActor
private final class RecordingSyncFollowUp: SyncFollowUpRequesting {
    private(set) var requests = 0

    func requestFollowUpSync(mode: SyncMode, trigger: SyncTrigger, screen: AnalyticsScreen?) -> Task<Void, Never> {
        requests += 1
        return Task {}
    }
}
