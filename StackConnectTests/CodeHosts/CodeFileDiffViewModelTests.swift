import XCTest
import StackProtocols
@testable import StackConnect

/// Diff viewer (code navigation, phase 3): the shown file's diff read once
/// and kept, previous / next wrapping around the commit's files, the "Wrap
/// Lines" and "Only Changes" toggles, binary / too large / unchanged files,
/// the failure paths, and the rows built from a diff.
@MainActor
final class CodeFileDiffViewModelTests: XCTestCase {

    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var provider: MockCodeHostProvider!
    private var browser: MockCodeHostBrowser!
    private var factory: MockCodeBrowsingProviderFactory!

    private let repository = CodeHostFixtures.repository(path: "octo/hello", id: "1", branch: "main")
    private let detail = CodeBrowsingFixtures.detail()
    private var paths: [String] { detail.files.map(\.path) }
    private let parsed = CodeUnifiedDiffParser.parse(CodeBrowsingFixtures.patch)

    override func setUp() async throws {
        try await super.setUp()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        provider = MockCodeHostProvider(host: .github)
        browser = MockCodeHostBrowser()
        factory = MockCodeBrowsingProviderFactory(provider: provider, browser: browser)
    }

    override func tearDown() async throws {
        keychain = nil
        analytics = nil
        provider = nil
        browser = nil
        factory = nil
        try await super.tearDown()
    }

    private func account(withToken: Bool = true) -> AccountModel {
        let account = CodeHostFixtures.account(.github, id: "gh-1")
        if withToken {
            CodeHostCredentials(host: .github, token: "t").save(accountId: account.id, keychain: keychain)
        }
        return account
    }

    private func makeSUT(path: String? = nil, commit: CodeCommitDetail? = nil, account: AccountModel? = nil) -> CodeFileDiffViewModel {
        let commit = commit ?? detail
        return CodeFileDiffViewModel(commit: commit, path: path ?? commit.files[0].path, repository: repository,
                                     account: account ?? self.account(), keychain: keychain, analytics: analytics,
                                     providers: factory)
    }

    private func enabled(_ event: AnalyticsEvent?) -> AnalyticsValue? {
        event?.parameters[AnalyticsParameterKey.enabled]
    }

    // MARK: - Loading

    func testStartsOnTheTappedFileAndReadsItsDiffOnce() async {
        browser.diffResults[paths[1]] = .success(parsed)
        let sut = makeSUT(path: paths[1])
        XCTAssertEqual(sut.uiState.position, 2)
        XCTAssertNil(sut.uiState.content)

        await sut.load()
        await sut.load()

        XCTAssertEqual(browser.diffCalls, [paths[1]])
        XCTAssertEqual(sut.uiState.rows.map(\.kind), [.hunk, .context, .removed, .added, .added, .context, .context])
        XCTAssertEqual(sut.uiState.additions, 2)
        XCTAssertEqual(sut.uiState.deletions, 1)
        XCTAssertFalse(sut.uiState.isLoading)
    }

    func testAnUnknownPathFallsBackToTheFirstFile() {
        XCTAssertEqual(makeSUT(path: "gone.swift").uiState.position, 1)
    }

    func testTheDiffCountsReplaceMissingHostCounts() async {
        let file = CodeBrowsingFixtures.file("a.swift", additions: nil, deletions: nil)
        let commit = CodeBrowsingFixtures.detail(files: [file])
        browser.diffResults[file.path] = .success(parsed)
        let sut = makeSUT(commit: commit)
        XCTAssertNil(sut.uiState.additions, "Azure DevOps: unknown until computed")

        await sut.load()

        XCTAssertEqual(sut.uiState.additions, 2)
        XCTAssertEqual(sut.uiState.deletions, 1)
    }

    func testFailureShowsTheHostMessageAndRetries() async {
        browser.diffResults[paths[0]] = .failure(.offline)
        let sut = makeSUT()

        await sut.load()
        XCTAssertEqual(sut.uiState.error, CodeHostError.offline.message(host: .github))
        await sut.load()
        XCTAssertEqual(browser.diffCalls.count, 1, "no automatic retry")

        browser.diffResults[paths[0]] = .success(parsed)
        await sut.retry()

        XCTAssertNil(sut.uiState.error)
        XCTAssertNotNil(sut.uiState.lineRows)
        XCTAssertEqual(browser.diffCalls.count, 2)
    }

    func testWithoutATokenSaysSo() async {
        let sut = makeSUT(account: account(withToken: false))

        await sut.load()

        XCTAssertEqual(sut.uiState.error, CodeBrowsingCopy.noCredentials)
        XCTAssertTrue(browser.diffCalls.isEmpty)
    }

    // MARK: - Special files

    func testBinaryTooLargeAndUnchangedFiles() async {
        browser.diffResults[paths[0]] = .success(.binary)
        browser.diffResults[paths[1]] = .success(.tooLarge)
        browser.diffResults[paths[2]] = .success(CodeDiff(hunks: []))
        let sut = makeSUT()

        await sut.load()
        XCTAssertEqual(sut.uiState.content, .binary)
        XCTAssertTrue(sut.uiState.rows.isEmpty)
        XCTAssertNil(sut.uiState.lineRows, "the toggles are off without lines")

        sut.showNextFile()
        await sut.load()
        XCTAssertEqual(sut.uiState.content, .tooLarge)

        sut.showNextFile()
        await sut.load()
        XCTAssertEqual(sut.uiState.content, .noChanges)
    }

    func testARenameWithoutChangesHasNoLines() {
        let renamed = CodeFileChange(path: "New.swift", previousPath: "Old.swift", kind: .renamed, additions: 0, deletions: 0, patch: nil)
        XCTAssertEqual(CodeFileDiffContent(CodeUnifiedDiffParser.diff(of: renamed)), .noChanges)
    }

    // MARK: - Files

    func testNextAndPreviousWrapAroundWithoutReadingTwice() async {
        for path in paths { browser.diffResults[path] = .success(parsed) }
        let sut = makeSUT()
        await sut.load()

        sut.showNextFile()
        await sut.load()
        sut.showNextFile()
        await sut.load()
        XCTAssertEqual(sut.uiState.position, 3)

        sut.showNextFile()
        XCTAssertEqual(sut.uiState.position, 1, "after the last, the first")
        XCTAssertNotNil(sut.uiState.content, "already read")

        sut.showPreviousFile()
        XCTAssertEqual(sut.uiState.position, 3, "before the first, the last")
        await sut.load()

        XCTAssertEqual(browser.diffCalls, paths)
        XCTAssertEqual(analytics.taps(of: .nextFile).count, 3)
        XCTAssertEqual(analytics.taps(of: .previousFile).count, 1)
    }

    func testASingleFileDoesNotSwitch() {
        let sut = makeSUT(commit: CodeBrowsingFixtures.detail(files: [CodeBrowsingFixtures.file("a.swift")]))

        sut.showNextFile()
        sut.showPreviousFile()

        XCTAssertFalse(sut.uiState.canSwitchFiles)
        XCTAssertEqual(sut.uiState.position, 1)
        XCTAssertTrue(analytics.trackedEvents.isEmpty)
    }

    // MARK: - Toggles

    func testOnlyChangesKeepsHunkHeadersAndChangedLines() async {
        browser.diffResults[paths[0]] = .success(parsed)
        let sut = makeSUT()
        await sut.load()

        sut.setShowsOnlyChanges(true)

        XCTAssertEqual(sut.uiState.rows.map(\.kind), [.hunk, .removed, .added, .added])
        XCTAssertEqual(sut.uiState.rows.map(\.id), [0, 2, 3, 4], "ids stay those of the whole diff")
        XCTAssertEqual(enabled(analytics.taps(of: .onlyChanges).last), .bool(true))

        sut.setShowsOnlyChanges(true)
        XCTAssertEqual(analytics.taps(of: .onlyChanges).count, 1, "no change, no event")

        sut.setShowsOnlyChanges(false)
        XCTAssertEqual(sut.uiState.rows.count, 7)
        XCTAssertEqual(enabled(analytics.taps(of: .onlyChanges).last), .bool(false))
    }

    func testTogglesStayFromFileToFile() async {
        for path in paths { browser.diffResults[path] = .success(parsed) }
        let sut = makeSUT()

        sut.setWrapsLines(true)
        sut.setShowsOnlyChanges(true)
        sut.showNextFile()
        await sut.load()

        XCTAssertTrue(sut.uiState.wrapsLines)
        XCTAssertTrue(sut.uiState.showsOnlyChanges)
        XCTAssertEqual(sut.uiState.rows.count, 4)
        XCTAssertEqual(enabled(analytics.taps(of: .wrapLines).first), .bool(true))
        XCTAssertEqual(analytics.taps(of: .wrapLines).first?.parameters[AnalyticsParameterKey.screenName],
                       .string(AnalyticsScreen.codeFileDiff.rawValue))
    }

    // MARK: - Rows

    func testRowsCarryNumbersAndColumnSizes() {
        let rows = CodeDiffRows(parsed)

        XCTAssertEqual(rows.all.first?.kind, .hunk)
        XCTAssertEqual(rows.all.first?.text, "@@ -1,4 +1,5 @@ struct App")
        XCTAssertEqual(rows.all.first?.number, 1)
        let removed = rows.all[2]
        XCTAssertEqual(removed.oldNumber, 2)
        XCTAssertNil(removed.newNumber)
        XCTAssertEqual(removed.number, 2, "a removed line reads its old number")
        XCTAssertEqual(rows.all[3].newNumber, 2)
        XCTAssertEqual(rows.numberDigits, 2, "at least two digits")
        XCTAssertEqual(rows.widestColumns, "@@ -1,4 +1,5 @@ struct App".count)
    }

    func testDisplayTextExpandsTabsAndCutsVeryLongLines() {
        XCTAssertEqual(CodeDiffRows.displayText("\tlet a = 1\r"), "    let a = 1")
        let long = String(repeating: "x", count: CodeDiffRows.maxColumns + 50)
        let shown = CodeDiffRows.displayText(long)
        XCTAssertEqual(shown.count, CodeDiffRows.maxColumns + 1)
        XCTAssertTrue(shown.hasSuffix("…"))
    }

    func testLargeLineNumbersWidenTheGutter() {
        let hunk = CodeDiffHunk(oldStart: 12_340, oldCount: 1, newStart: 12_340, newCount: 1, section: nil,
                                lines: [CodeDiffLine(kind: .context, oldNumber: 12_340, newNumber: 12_340, text: "x")])
        XCTAssertEqual(CodeDiffRows(CodeDiff(hunks: [hunk])).numberDigits, 5)
    }
}
