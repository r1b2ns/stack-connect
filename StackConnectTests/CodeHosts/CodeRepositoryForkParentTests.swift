import XCTest
import StackProtocols
@testable import StackConnect

/// "Fork of owner/name" on the repository home: tapping it opens the parent
/// (original) repository in the app with the same account. The parent comes
/// from the extras when the host described it, else it is looked up by its
/// path (`CodeRepositoryLookup`); a failed lookup shows a toast. Mocked
/// provider, no network.
@MainActor
final class CodeRepositoryForkParentTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!

    private let parentPath = "upstream/hello"

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
    }

    override func tearDown() async throws {
        storage = nil
        keychain = nil
        analytics = nil
        try await super.tearDown()
    }

    // MARK: - Helpers

    private func makeHome(_ host: CodeHostKind = .github, provider: MockCodeHostProvider) -> CodeRepositoryHomeViewModel {
        let account = CodeHostFixtures.account(host == .gitlab ? .gitlab : .github, id: "acc-\(host.rawValue)")
        CodeHostCredentials(host: host, token: "t").save(accountId: account.id, keychain: keychain)
        let repository = CodeHostFixtures.repository(host, path: "octo/hello", id: "1", branch: "main")
        let factory = MockCodeBrowsingProviderFactory(provider: provider, browser: MockCodeHostBrowser(host: host))
        return CodeRepositoryHomeViewModel(repository: repository, account: account, storage: storage, keychain: keychain,
                                           analytics: analytics, providers: factory)
    }

    private func parent(_ host: CodeHostKind = .github) -> CodeRepository {
        CodeHostFixtures.repository(host, path: parentPath, id: "77", branch: "develop", visibility: .public)
    }

    private func lookups(_ provider: MockCodeHostProvider) -> [String] {
        provider.discoveryCalls.filter { $0.hasPrefix("lookup:") }
    }

    // MARK: - Described by the host

    func testParentDescribedInTheExtrasOpensWithoutAnotherRead() async {
        let provider = MockCodeHostProvider(host: .github)
        provider.extrasResult = .success(CodeRepositoryExtras(forkedFrom: parentPath, parent: parent()))
        let sut = makeHome(provider: provider)

        await sut.load()

        XCTAssertEqual(sut.uiState.parentPath, parentPath)
        XCTAssertTrue(sut.uiState.canOpenParent)
        let opened = await sut.openParentRepository()
        XCTAssertEqual(opened, parent())
        XCTAssertTrue(lookups(provider).isEmpty, "The extras already describe the parent")
        XCTAssertNil(sut.toastMessage)
        XCTAssertFalse(sut.uiState.isOpeningParent)
    }

    // MARK: - Looked up by path

    func testParentOnlyNamedIsLookedUpByItsPath() async {
        let provider = MockCodeHostProvider(host: .gitlab)
        provider.extrasResult = .success(CodeRepositoryExtras(forkedFrom: parentPath))
        provider.lookupResults[parentPath] = .success(parent(.gitlab))
        let sut = makeHome(.gitlab, provider: provider)

        await sut.load()

        XCTAssertTrue(sut.uiState.canLookUpRepositories)
        XCTAssertTrue(sut.uiState.canOpenParent)
        let opened = await sut.openParentRepository()
        XCTAssertEqual(opened, parent(.gitlab))
        XCTAssertEqual(lookups(provider), ["lookup:\(parentPath)"])
        XCTAssertNil(sut.toastMessage)
        XCTAssertFalse(sut.uiState.isOpeningParent, "The loading state ends with the read")
    }

    func testAParentTheTokenCannotSeeShowsAToastAndStays() async {
        let provider = MockCodeHostProvider(host: .github)
        provider.extrasResult = .success(CodeRepositoryExtras(forkedFrom: parentPath))
        provider.lookupResults[parentPath] = .failure(.notFound)
        let sut = makeHome(provider: provider)
        await sut.load()

        let opened = await sut.openParentRepository()

        XCTAssertNil(opened, "Nothing to navigate to")
        XCTAssertEqual(sut.toastMessage?.text, CodeDiscoveryCopy.parentUnavailable(parentPath))
        XCTAssertEqual(sut.toastMessage?.icon, "exclamationmark.triangle.fill")
        XCTAssertFalse(sut.uiState.isOpeningParent)
        XCTAssertTrue(sut.uiState.canOpenParent, "Still tappable: a later try may work")
    }

    func testAnOfflineLookupShowsTheHostErrorMessage() async {
        let provider = MockCodeHostProvider(host: .github)
        provider.extrasResult = .success(CodeRepositoryExtras(forkedFrom: parentPath))
        provider.lookupResults[parentPath] = .failure(.offline)
        let sut = makeHome(provider: provider)
        await sut.load()

        let opened = await sut.openParentRepository()

        XCTAssertNil(opened)
        XCTAssertEqual(sut.toastMessage?.text, CodeHostError.offline.message(host: .github))
    }

    // MARK: - Not a fork

    func testARepositoryThatIsNotAForkHasNoParentToOpen() async {
        let provider = MockCodeHostProvider(host: .github)
        provider.extrasResult = .success(CodeRepositoryExtras(stars: 3))
        let sut = makeHome(provider: provider)
        await sut.load()

        XCTAssertNil(sut.uiState.parentPath)
        XCTAssertFalse(sut.uiState.canOpenParent)
        let opened = await sut.openParentRepository()
        XCTAssertNil(opened)
        XCTAssertTrue(lookups(provider).isEmpty)
        XCTAssertNil(sut.toastMessage)
    }

    func testAnEmptyParentNameIsNotAFork() async {
        let provider = MockCodeHostProvider(host: .github)
        provider.extrasResult = .success(CodeRepositoryExtras(forkedFrom: ""))
        let sut = makeHome(provider: provider)
        await sut.load()

        XCTAssertNil(sut.uiState.parentPath)
        XCTAssertFalse(sut.uiState.canOpenParent)
    }
}
