import XCTest
import StackProtocols
@testable import StackConnect

/// The repository home's toolbar (like the App Store Connect app detail's):
/// the pin is StackConnect's own flag — the repository list's Pinned section,
/// not the host's star of the action row — and the "…" menu's Show / Hide
/// takes the repository out of its list. Both write
/// `CodeRepositoryAnnotationStore` and post
/// `codeRepositoryAnnotationsDidChange`, so an open list follows.
@MainActor
final class CodeRepositoryHomePinHideTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var provider: MockCodeHostProvider!
    private var browser: MockCodeHostBrowser!
    private var factory: MockCodeBrowsingProviderFactory!
    private var notificationCenter: NotificationCenter!

    private let one = CodeHostFixtures.repository(path: "octo/one", id: "1", branch: "main")
    private let two = CodeHostFixtures.repository(path: "octo/two", id: "2", branch: "main")

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        provider = MockCodeHostProvider(host: .github)
        browser = MockCodeHostBrowser()
        factory = MockCodeBrowsingProviderFactory(provider: provider, browser: browser)
        notificationCenter = NotificationCenter()
    }

    override func tearDown() async throws {
        storage = nil
        keychain = nil
        analytics = nil
        provider = nil
        browser = nil
        factory = nil
        notificationCenter = nil
        try await super.tearDown()
    }

    // MARK: - Helpers

    /// A stored GitHub account with a token (flags are only written for an
    /// account that still exists).
    private func storedAccount() async throws -> AccountModel {
        let account = CodeHostFixtures.account(.github, id: "gh-1")
        CodeHostCredentials(host: .github, token: "t").save(accountId: account.id, keychain: keychain)
        try await storage.save(account, id: account.id)
        return account
    }

    private func makeSUT(_ repository: CodeRepository? = nil, account: AccountModel) -> CodeRepositoryHomeViewModel {
        CodeRepositoryHomeViewModel(repository: repository ?? one, account: account, storage: storage, keychain: keychain,
                                    analytics: analytics, providers: factory, notificationCenter: notificationCenter)
    }

    private func annotations(_ account: AccountModel) async throws -> [String: RecordAnnotation] {
        try await CodeRepositoryAnnotationStore(storage: storage).annotations(accountId: account.id)
    }

    // MARK: - Pin

    func testPinPersistsTracksToastsAndNotifies() async throws {
        let account = try await storedAccount()
        let sut = makeSUT(account: account)
        let notified = expectation(forNotification: .codeRepositoryAnnotationsDidChange, object: account.id,
                                   notificationCenter: notificationCenter)

        await sut.toggleFavorite()

        await fulfillment(of: [notified], timeout: 1)
        XCTAssertTrue(sut.uiState.isPinned)
        XCTAssertFalse(sut.uiState.isHidden)
        let stored = try await annotations(account)
        XCTAssertEqual(stored[one.id]?.isFavorite, true)
        XCTAssertEqual(stored[one.id]?.accountId, account.id)
        XCTAssertEqual(sut.toastMessage?.text, StackPinAction.toast(isPinned: true))
        XCTAssertEqual(sut.toastMessage?.icon, "pin.fill")
        XCTAssertEqual(analytics.taps(of: .favorite), [.buttonTap(.favorite, on: .codeRepositoryHome)])
        XCTAssertEqual(analytics.actions(of: .toggleFavorite), [
            .action(.toggleFavorite, on: .codeRepositoryHome, result: .success, parameters: [AnalyticsParameterKey.enabled: .bool(true)])
        ])
    }

    func testPinTwiceUnpins() async throws {
        let account = try await storedAccount()
        let sut = makeSUT(account: account)
        await sut.toggleFavorite()

        await sut.toggleFavorite()

        XCTAssertFalse(sut.uiState.isPinned)
        let stored = try await annotations(account)
        XCTAssertEqual(stored[one.id]?.isFavorite, false)
        XCTAssertEqual(sut.toastMessage?.text, StackPinAction.toast(isPinned: false))
        XCTAssertEqual(sut.toastMessage?.icon, "pin.slash.fill")
    }

    func testNothingIsWrittenOnceTheAccountIsGone() async throws {
        let account = CodeHostFixtures.account(.github, id: "gone")
        let sut = makeSUT(account: account)

        await sut.toggleFavorite()
        await sut.toggleArchive()

        XCTAssertFalse(sut.uiState.isPinned)
        XCTAssertFalse(sut.uiState.isHidden)
        XCTAssertNil(sut.toastMessage)
        let stored = try await annotations(account)
        XCTAssertTrue(stored.isEmpty)
    }

    // MARK: - Show / Hide

    func testHideThenShowPersistsTracksAndToasts() async throws {
        let account = try await storedAccount()
        let sut = makeSUT(account: account)

        await sut.toggleArchive()

        XCTAssertTrue(sut.uiState.isHidden)
        var stored = try await annotations(account)
        XCTAssertEqual(stored[one.id]?.isArchived, true)
        XCTAssertEqual(sut.toastMessage?.text, StackHideAction.repositoryToast(isHidden: true))
        XCTAssertEqual(sut.toastMessage?.icon, "eye.slash")
        XCTAssertEqual(analytics.taps(of: .archive), [.buttonTap(.archive, on: .codeRepositoryHome)])

        await sut.toggleArchive()

        XCTAssertFalse(sut.uiState.isHidden)
        stored = try await annotations(account)
        XCTAssertEqual(stored[one.id]?.isArchived, false)
        XCTAssertEqual(sut.toastMessage?.text, StackHideAction.repositoryToast(isHidden: false))
        XCTAssertEqual(analytics.taps(of: .unarchive), [.buttonTap(.unarchive, on: .codeRepositoryHome)])
        XCTAssertEqual(analytics.actions(of: .toggleArchive), [
            .action(.toggleArchive, on: .codeRepositoryHome, result: .success, parameters: [AnalyticsParameterKey.enabled: .bool(true)]),
            .action(.toggleArchive, on: .codeRepositoryHome, result: .success, parameters: [AnalyticsParameterKey.enabled: .bool(false)])
        ])
    }

    // MARK: - Load / list

    func testLoadReadsTheStoredFlags() async throws {
        let account = try await storedAccount()
        try await CodeRepositoryAnnotationStore(storage: storage).setFavorite(true, repository: one, accountId: account.id)
        let sut = makeSUT(account: account)

        await sut.load()

        XCTAssertTrue(sut.uiState.isPinned)
        XCTAssertFalse(sut.uiState.isHidden)
    }

    /// The repository list open behind the home follows the toolbar: the
    /// pinned repository moves to Pinned, a hidden one leaves the list.
    func testTheRepositoryListReflectsThePinAndHide() async throws {
        let account = try await storedAccount()
        provider.repositoriesResult = .success([one, two])
        let list = CodeRepositoryListViewModel(account: account, storage: storage, keychain: keychain, analytics: analytics,
                                               providers: factory, statusProvider: MockAccountStatusProvider(),
                                               notificationCenter: notificationCenter)
        await list.load()
        XCTAssertTrue(list.uiState.favoriteRepositories.isEmpty)

        await makeSUT(one, account: account).toggleFavorite()
        await makeSUT(two, account: account).toggleArchive()

        let deadline = Date().addingTimeInterval(2)
        while (list.uiState.favoriteRepositories != [one] || list.uiState.filteredRepositories.contains(two)), Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(list.uiState.favoriteRepositories, [one])
        XCTAssertFalse(list.uiState.filteredRepositories.contains(two), "hidden from the list")
    }
}
