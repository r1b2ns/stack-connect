import XCTest
import StackProtocols
@testable import StackConnect

/// The code browser's screens (repository home's Code row): a directory and
/// a file, served by the fake data provider through the factory, with the
/// missing-credentials and error paths.
@MainActor
final class CodeFilesViewModelTests: XCTestCase {

    private let clock = FakeClock(now: Date(timeIntervalSince1970: 1_796_000_000))
    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!

    override func setUp() async throws {
        try await super.setUp()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
    }

    override func tearDown() async throws {
        keychain = nil
        analytics = nil
        try await super.tearDown()
    }

    private func account(withToken: Bool = true) -> AccountModel {
        let account = CodeHostFixtures.account(.github, id: "acc-files")
        if withToken {
            CodeHostCredentials(host: .github, token: FakeCodeHostCatalog.placeholderToken).save(accountId: account.id, keychain: keychain)
        }
        return account
    }

    private func repository() throws -> CodeRepository {
        try XCTUnwrap(FakeCodeHostCatalog.repositories(for: .github, clock: clock).first?.repository)
    }

    private func directory(_ path: String, withToken: Bool = true) throws -> CodeFilesViewModel {
        CodeFilesViewModel(repository: try repository(), account: account(withToken: withToken), ref: .branch("main"), path: path,
                           keychain: keychain, analytics: analytics, providers: FakeCodeHostProviderFactory(clock: clock))
    }

    private func file(_ path: String) throws -> CodeFileViewModel {
        CodeFileViewModel(repository: try repository(), account: account(), ref: .branch("main"), path: path,
                          keychain: keychain, analytics: analytics, providers: FakeCodeHostProviderFactory(clock: clock))
    }

    // MARK: - Directory

    func testTheRootListsFoldersFirstUnderTheCodeTitle() async throws {
        let sut = try directory("")

        await sut.load()

        let state = sut.uiState
        XCTAssertEqual(state.title, CodeFilesCopy.code)
        XCTAssertTrue(state.hasLoaded)
        XCTAssertNil(state.error)
        let firstFile = try XCTUnwrap(state.entries.firstIndex { !$0.isDirectory })
        XCTAssertTrue(state.entries[..<firstFile].allSatisfy(\.isDirectory), "Folders first")
        XCTAssertFalse(state.isEmpty)
    }

    func testASubfolderIsTitledByItsName() async throws {
        let sut = try directory("/Sources/")

        await sut.load()

        XCTAssertEqual(sut.uiState.path, "Sources")
        XCTAssertEqual(sut.uiState.title, "Sources")
        XCTAssertFalse(sut.uiState.entries.isEmpty)
    }

    func testAMissingFolderShowsTheHostError() async throws {
        let sut = try directory("nope")

        await sut.load()

        XCTAssertEqual(sut.uiState.error, CodeHostError.notFound.message(host: .github))
        XCTAssertTrue(sut.uiState.entries.isEmpty)
        XCTAssertFalse(sut.uiState.isEmpty, "An error isn't an empty folder")
    }

    func testWithoutCredentialsItSaysSo() async throws {
        let sut = try directory("", withToken: false)

        await sut.load()

        XCTAssertEqual(sut.uiState.error, CodeBrowsingCopy.noCredentials)
    }

    func testRefreshIsTracked() async throws {
        let sut = try directory("")

        await sut.refresh()

        XCTAssertTrue(analytics.trackedEvents.contains(.action(.refresh, on: .codeFiles, result: .success)))
    }

    // MARK: - File

    func testATextFileShowsItsLines() async throws {
        let sut = try file("Package.swift")

        await sut.load()

        XCTAssertEqual(sut.uiState.title, "Package.swift")
        XCTAssertEqual(sut.uiState.lines.first, "// swift-tools-version: 5.10")
        XCTAssertNotNil(sut.uiState.webURL)
    }

    func testABinaryFileHasNoLines() async throws {
        let sut = try file("Assets/logo.png")

        await sut.load()

        XCTAssertEqual(sut.uiState.content?.body, .binary)
        XCTAssertTrue(sut.uiState.lines.isEmpty)
    }

    func testFileRefreshIsTracked() async throws {
        let sut = try file("missing.txt")

        await sut.refresh()

        XCTAssertNotNil(sut.uiState.error)
        XCTAssertTrue(analytics.trackedEvents.contains(.action(.refresh, on: .codeFile, result: .failure)))
    }
}
