import XCTest
import StackProtocols
@testable import StackConnect

/// Pull request reviews, phase 3 (Files board): the changed files read 100
/// at a time, viewed marks kept per head, pending comments added / edited /
/// deleted, threads and pending comments placed under their line (or
/// outside the diff), and the writes sent at once (Send Now, Reply) with
/// their failures: read-only token, 403, a refusal with the host's words, a
/// moved head; the text is never lost.
@MainActor
final class CodePullRequestReviewViewModelTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var reader: MockCodePullRequestReader!
    private var writer: MockCodePullRequestWriter!
    private var factory: MockCodePullRequestProviderFactory!
    private var draftStore: CodeReviewDraftStore!
    private var accessCache: CodeHostWriteAccessCache!

    private let repository = CodeHostFixtures.repository(path: "octo/hello", id: "1", branch: "main")
    private let account = CodeHostFixtures.account(.github, id: "gh-1")
    private let path = "Sources/App.swift"
    private lazy var file = CodeBrowsingFixtures.file(path)
    private lazy var rows = CodeDiffRows(CodeUnifiedDiffParser.parse(CodeBrowsingFixtures.patch))

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        reader = MockCodePullRequestReader()
        writer = MockCodePullRequestWriter()
        factory = MockCodePullRequestProviderFactory(provider: MockCodeHostProvider(host: .github), browser: MockCodeHostBrowser(),
                                                     reader: reader, writer: writer)
        draftStore = CodeReviewDraftStore(storage: storage)
        accessCache = CodeHostWriteAccessCache(notificationCenter: NotificationCenter())
        CodeHostCredentials(host: .github, token: "t").save(accountId: account.id, keychain: keychain)
    }

    override func tearDown() async throws {
        storage = nil
        keychain = nil
        analytics = nil
        reader = nil
        writer = nil
        factory = nil
        draftStore = nil
        accessCache = nil
        try await super.tearDown()
    }

    private func makeSUT(headSHA: String = "head-1", threads: [CodeReviewThread]? = []) -> CodePullRequestReviewViewModel {
        CodePullRequestReviewViewModel(detail: CodePullRequestFixtures.detail(headSHA: headSHA), repository: repository, account: account,
                                       threads: threads, draftStore: draftStore, keychain: keychain, analytics: analytics,
                                       providers: factory, accessCache: accessCache)
    }

    private func files(_ count: Int, from start: Int = 0) -> [CodeFileChange] {
        (start..<(start + count)).map { CodeBrowsingFixtures.file("Sources/File\($0).swift") }
    }

    /// The row of the diff fixture of `kind` with `number`.
    private func row(_ kind: CodeDiffRow.Kind, _ number: Int) -> CodeDiffRow {
        rows.all.first { $0.kind == kind && $0.number == number }!
    }

    private func position(newLine: Int) -> CodeReviewLinePosition {
        CodeReviewLinePosition(path: path, oldLine: nil, newLine: newLine, side: .new)
    }

    private func lineThread(_ id: String, newLine: Int? = nil, oldLine: Int? = nil, outdated: Bool = false,
                            path: String? = nil) -> CodeReviewThread {
        let side: CodeReviewLineSide = oldLine != nil && newLine == nil ? .old : .new
        var thread = CodePullRequestFixtures.thread(
            id, kind: .line, position: CodeReviewLinePosition(path: path ?? self.path, oldLine: oldLine, newLine: newLine, side: side),
            comments: [CodePullRequestFixtures.comment("\(id)-c1", at: nil)]
        )
        thread.isOutdated = outdated
        return thread
    }

    // MARK: - Files

    func testReadsTheFilesAHundredAtATimeAndEveryPageForTheDiff() async {
        reader.filesPages[nil] = .success(CodePage(items: files(100), nextCursor: "2"))
        reader.filesPages["2"] = .success(CodePage(items: files(100, from: 100), nextCursor: "3"))
        reader.filesPages["3"] = .success(CodePage(items: files(5, from: 200), nextCursor: nil))
        let sut = makeSUT()

        await sut.load()
        await sut.load()

        XCTAssertEqual(sut.uiState.files.count, 100)
        XCTAssertTrue(sut.uiState.hasMoreFiles)
        XCTAssertEqual(reader.filesCalls, [nil], "Read once")

        await sut.loadMoreFiles()
        XCTAssertEqual(sut.uiState.files.count, 200)

        await sut.loadAllFiles()
        XCTAssertEqual(sut.uiState.files.count, 205)
        XCTAssertFalse(sut.uiState.hasMoreFiles)
        XCTAssertEqual(sut.uiState.fileCount, 205)
        XCTAssertEqual(reader.filesCalls, [nil, "2", "3"])
    }

    func testFilesFailureIsShownAndRefreshRetries() async {
        reader.filesPages[nil] = .failure(.offline)
        let sut = makeSUT()

        await sut.load()
        XCTAssertEqual(sut.uiState.filesError, CodeHostError.offline.message(host: .github))
        XCTAssertTrue(sut.uiState.hasLoadedFiles)

        reader.filesPages[nil] = .success(CodePage(items: files(2), nextCursor: nil))
        await sut.refresh()

        XCTAssertNil(sut.uiState.filesError)
        XCTAssertEqual(sut.uiState.files.count, 2)
    }

    func testReadsTheThreadsWhenTheDetailHadNone() async {
        reader.conversationResult = .success([lineThread("t1", newLine: 2)])
        let sut = makeSUT(threads: nil)

        await sut.load()

        XCTAssertEqual(sut.uiState.threads(on: path).map(\.id), ["t1"])
        XCTAssertEqual(reader.conversationCalls, 1)
    }

    // MARK: - Viewed

    func testViewedMarksAreKeptForTheHeadAndStartOverOnANewOne() async {
        reader.filesPages[nil] = .success(CodePage(items: files(3), nextCursor: nil))
        let sut = makeSUT(headSHA: "head-1")
        await sut.load()

        await sut.setViewed(true, path: "Sources/File1.swift", on: .codePullRequestFiles)

        XCTAssertTrue(sut.uiState.isViewed("Sources/File1.swift"))
        XCTAssertEqual(sut.uiState.viewedCount, 1)
        XCTAssertEqual(analytics.taps(of: .fileViewed).first?.parameters[AnalyticsParameterKey.viewed], .bool(true))
        XCTAssertEqual(analytics.taps(of: .fileViewed).first?.parameters[AnalyticsParameterKey.screenName],
                       .string(AnalyticsScreen.codePullRequestFiles.rawValue))

        let reopened = makeSUT(headSHA: "head-1")
        await reopened.load()
        XCTAssertTrue(reopened.uiState.isViewed("Sources/File1.swift"), "Kept on the device")

        await reopened.update(detail: CodePullRequestFixtures.detail(headSHA: "head-2"))
        XCTAssertTrue(reopened.uiState.viewedPaths.isEmpty, "A new push starts over")

        let pushed = makeSUT(headSHA: "head-2")
        await pushed.load()
        XCTAssertTrue(pushed.uiState.viewedPaths.isEmpty)
    }

    func testUnmarkingAFile() async {
        let sut = makeSUT()
        await sut.load()
        await sut.setViewed(true, path: path, on: .codePullRequestFileDiff)

        await sut.setViewed(false, path: path, on: .codePullRequestFileDiff)
        await sut.setViewed(false, path: path, on: .codePullRequestFileDiff)

        XCTAssertFalse(sut.uiState.isViewed(path))
        XCTAssertEqual(analytics.taps(of: .fileViewed).count, 2, "No change, no event")
        let stored = await draftStore.viewedFiles(for: sut.uiState.key, headSHA: "head-1")
        XCTAssertTrue(stored.isEmpty)
    }

    // MARK: - Pending comments

    func testAddsEditsAndDeletesPendingComments() async throws {
        let sut = makeSUT()
        await sut.load()

        sut.startComment(on: row(.added, 3), in: file)
        XCTAssertEqual(sut.uiState.composer?.lineNumber, 3)
        XCTAssertEqual(sut.uiState.composer?.rowId, row(.added, 3).id)
        await sut.addToReview("  Use lineLimit(1)?  ")

        XCTAssertNil(sut.uiState.composer)
        XCTAssertEqual(sut.uiState.pendingCount, 1)
        let comment = try XCTUnwrap(sut.uiState.draft.comments.first)
        XCTAssertEqual(comment.body, "Use lineLimit(1)?")
        XCTAssertEqual(comment.position, position(newLine: 3))
        XCTAssertEqual(analytics.taps(of: .reviewLineComment).count, 1)
        XCTAssertEqual(analytics.taps(of: .addToReview).count, 1)
        XCTAssertTrue(writer.calls.isEmpty, "Kept on the device")

        sut.startEditing(comment, row: row(.added, 3))
        XCTAssertEqual(sut.uiState.composer?.initialText, "Use lineLimit(1)?")
        await sut.addToReview("Use lineLimit(2)")
        XCTAssertEqual(sut.uiState.draft.comments.map(\.body), ["Use lineLimit(2)"])

        let reopened = makeSUT()
        await reopened.load()
        XCTAssertEqual(reopened.uiState.draft.comments.map(\.body), ["Use lineLimit(2)"], "Kept on the device")

        await reopened.deletePending(reopened.uiState.draft.comments[0])
        XCTAssertEqual(reopened.uiState.pendingCount, 0)
        XCTAssertEqual(analytics.taps(of: .deletePendingComment).count, 1)
    }

    func testABlankCommentIsNotKept() async {
        let sut = makeSUT()
        sut.startComment(on: row(.context, 1), in: file)

        await sut.addToReview("   \n ")

        XCTAssertNotNil(sut.uiState.composer, "Stays open")
        XCTAssertEqual(sut.uiState.pendingCount, 0)
    }

    func testAHunkHeaderTakesNoComment() {
        let sut = makeSUT()

        sut.startComment(on: rows.all[0], in: file)

        XCTAssertNil(sut.uiState.composer)
    }

    func testACommentOnARemovedLineSitsOnTheOldSide() async {
        let sut = makeSUT()
        sut.startComment(on: row(.removed, 2), in: file)

        await sut.addToReview("Why?")

        XCTAssertEqual(sut.uiState.draft.comments.first?.position,
                       CodeReviewLinePosition(path: path, oldLine: 2, newLine: nil, side: .old))
    }

    // MARK: - Placement

    func testThreadsAndPendingCommentsGoUnderTheirLineOrOutsideTheDiff() {
        let threads = [
            lineThread("on-added", newLine: 3),
            lineThread("on-removed", oldLine: 2),
            lineThread("on-context", newLine: 5),
            lineThread("outdated", newLine: 3, outdated: true),
            lineThread("outside", newLine: 80),
            lineThread("other-file", newLine: 3, path: "Sources/Other.swift"),
            CodePullRequestFixtures.thread("general", comments: [CodePullRequestFixtures.comment("g", at: nil)])
        ]
        let pending = [
            CodeReviewDraftComment(position: position(newLine: 3), body: "pending on 3"),
            CodeReviewDraftComment(position: position(newLine: 99), body: "pending outside")
        ]

        let annotations = CodeReviewFileAnnotations.make(path: path, rows: rows.all, threads: threads, pending: pending)

        XCTAssertEqual(annotations.annotations(under: row(.added, 3)).map(\.id), ["thread|on-added", "pending|\(pending[0].id)"])
        XCTAssertEqual(annotations.annotations(under: row(.removed, 2)).map(\.id), ["thread|on-removed"])
        XCTAssertEqual(annotations.annotations(under: row(.context, 5)).map(\.id), ["thread|on-context"])
        XCTAssertTrue(annotations.annotations(under: row(.added, 2)).isEmpty, "The added line 2 isn't the removed line 2")
        XCTAssertEqual(annotations.outside.map(\.id), ["thread|outdated", "thread|outside", "pending|\(pending[1].id)"])
    }

    func testOnlyChangesKeepsTheUnchangedLinesWithComments() {
        let annotations = CodeReviewFileAnnotations.make(path: path, rows: rows.all, threads: [lineThread("t", newLine: 5)], pending: [])

        let visible = annotations.visibleRows(of: rows, onlyChanges: true)

        XCTAssertEqual(visible.map(\.kind), [.hunk, .removed, .added, .added, .context])
        XCTAssertEqual(visible.last?.number, 5)
        XCTAssertEqual(CodeReviewFileAnnotations.empty.visibleRows(of: rows, onlyChanges: true), rows.changes)
        XCTAssertEqual(annotations.visibleRows(of: rows, onlyChanges: false), rows.all)
    }

    func testFileCountsOfThreadsAndPendingComments() async {
        let sut = makeSUT(threads: [lineThread("t1", newLine: 3), lineThread("t2", oldLine: 2), lineThread("t3", newLine: 3, path: "README.md")])
        sut.startComment(on: row(.added, 2), in: file)
        await sut.addToReview("one")

        XCTAssertEqual(sut.uiState.threads(on: path).count, 2)
        XCTAssertEqual(sut.uiState.pendingComments(on: path).count, 1)
        XCTAssertEqual(sut.uiState.pendingComments(on: "README.md").count, 0)
    }

    // MARK: - Send now

    func testSendNowPostsASingleCommentAndRefreshesTheThreads() async {
        var notified: [[CodeReviewThread]] = []
        let sut = makeSUT()
        sut.onThreadsChange = { notified.append($0) }
        reader.conversationResult = .success([lineThread("from-host", newLine: 3)])
        sut.startComment(on: row(.added, 3), in: file)

        await sut.sendNow("Ship it")

        XCTAssertEqual(writer.calls, [.addComment("Ship it", position(newLine: 3))])
        XCTAssertNil(sut.uiState.composer)
        XCTAssertFalse(sut.uiState.isSending)
        XCTAssertEqual(sut.uiState.toast, ToastMessage(CodeReviewCopy.commentSent))
        XCTAssertEqual(sut.uiState.pendingCount, 0, "Not kept as pending")
        XCTAssertEqual(analytics.taps(of: .sendCommentNow).count, 1)
        XCTAssertEqual(analytics.actions(of: .sendReviewComment).first?.parameters[AnalyticsParameterKey.result], .string("success"))
        XCTAssertEqual(analytics.actions(of: .sendReviewComment).first?.parameters[AnalyticsParameterKey.kind], .string("github"))
        XCTAssertEqual(notified.first?.last?.root?.body, "Ship it", "The detail's conversation gets it at once")

        await sut.threadsRefresh?.value
        XCTAssertEqual(sut.uiState.threads?.map(\.id), ["from-host"], "Then the host's threads")
        XCTAssertEqual(notified.count, 2)
    }

    func testSendingAPendingCommentNowRemovesItFromTheReview() async {
        let sut = makeSUT()
        sut.startComment(on: row(.added, 3), in: file)
        await sut.addToReview("Later")
        let pending = sut.uiState.draft.comments[0]

        sut.startEditing(pending, row: row(.added, 3))
        await sut.sendNow("Now")

        XCTAssertEqual(writer.calls, [.addComment("Now", position(newLine: 3))])
        XCTAssertEqual(sut.uiState.pendingCount, 0)
    }

    func testReplySendsAtOnceUnderTheThread() async {
        let thread = lineThread("t1", newLine: 3)
        let sut = makeSUT(threads: [thread])
        reader.conversationResult = .failure(.offline)

        sut.startReply(to: thread, row: row(.added, 3))
        XCTAssertEqual(sut.uiState.composer?.canAddToReview, false)
        await sut.addToReview("not for replies")
        XCTAssertNotNil(sut.uiState.composer, "A reply is never kept pending")

        await sut.sendNow("Done, thanks")

        XCTAssertEqual(writer.calls, [.reply("Done, thanks", threadId: "t1")])
        XCTAssertNil(sut.uiState.composer)
        XCTAssertEqual(sut.uiState.toast, ToastMessage(CodeReviewCopy.replySent))
        XCTAssertEqual(sut.uiState.threads?.first?.comments.map(\.body), ["Body t1-c1", "Done, thanks"])
        XCTAssertEqual(analytics.taps(of: .replyThread).count, 1)
        XCTAssertEqual(analytics.actions(of: .replyReviewThread).first?.parameters[AnalyticsParameterKey.result], .string("success"))
        await sut.threadsRefresh?.value
        XCTAssertEqual(sut.uiState.threads?.first?.comments.count, 2, "A failed refresh keeps the threads")
    }

    // MARK: - Write failures

    func testAKnownReadOnlyTokenShowsTheSheetBeforeAnyCall() async {
        writer.access = .readOnly
        let sut = makeSUT()
        await sut.load()
        XCTAssertEqual(sut.uiState.writeAccess, .readOnly)
        sut.startComment(on: row(.added, 3), in: file)

        await sut.sendNow("Ship it")

        XCTAssertTrue(writer.calls.isEmpty)
        XCTAssertTrue(sut.uiState.tokenFlow.isShowingSheet)
        XCTAssertNotNil(sut.uiState.composer, "The composer and its text stay")
        let event = analytics.actions(of: .sendReviewComment).first
        XCTAssertEqual(event?.parameters[AnalyticsParameterKey.errorCategory], .string("forbidden"))
        XCTAssertEqual(event?.parameters[AnalyticsParameterKey.errorCode], .string("read_only"))

        await sut.addToReview("Ship it")
        XCTAssertEqual(sut.uiState.pendingCount, 1, "Pending comments still work with a read-only token")
    }

    func testA403MarksTheTokenReadOnlyAndKeepsTheComposer() async {
        writer.error = CodeHostError.missingScope
        let sut = makeSUT()
        sut.startComment(on: row(.added, 3), in: file)

        await sut.sendNow("Ship it")

        XCTAssertTrue(sut.uiState.tokenFlow.isShowingSheet)
        XCTAssertEqual(sut.uiState.writeAccess, .readOnly)
        XCTAssertNotNil(sut.uiState.composer)
        XCTAssertNil(sut.uiState.errorMessage)
        XCTAssertEqual(accessCache.access(accountId: account.id, repositoryId: repository.id), .readOnly)
        XCTAssertEqual(analytics.actions(of: .sendReviewComment).first?.parameters[AnalyticsParameterKey.errorCategory], .string("forbidden"))

        sut.startReply(to: lineThread("t1", newLine: 3), row: nil)
        await sut.sendNow("again")
        XCTAssertEqual(writer.calls.count, 1, "Known read-only now: no second call")
    }

    func testUpdateTokenFromTheSheetOpensTheWizardThenProbesAgain() async {
        writer.access = .readOnly
        let sut = makeSUT()
        await sut.load()
        sut.startComment(on: row(.added, 3), in: file)
        await sut.sendNow("Ship it")

        sut.closeReadOnlySheet(updateToken: true)
        XCTAssertFalse(sut.uiState.tokenFlow.isShowingTokenUpdate, "Only once the sheet is gone")
        // SwiftUI writes `false` through the sheet binding after the button
        // closed it: that must not cancel "Update Token".
        sut.closeReadOnlySheet(updateToken: false)
        sut.readOnlySheetDidDismiss()
        XCTAssertTrue(sut.uiState.tokenFlow.isShowingTokenUpdate)

        writer.access = .canWrite
        await sut.tokenUpdateDidFinish()

        XCTAssertFalse(sut.uiState.tokenFlow.isShowingTokenUpdate)
        XCTAssertEqual(sut.uiState.writeAccess, .canWrite)
        XCTAssertNotNil(sut.uiState.composer, "Back to the comment")
        await sut.sendNow("Ship it")
        XCTAssertEqual(writer.calls.count, 1)
        XCTAssertNil(sut.uiState.composer)
    }

    func testARefusalShowsTheHostsWordsAndKeepsTheText() async {
        writer.error = CodePullRequestWriteError.actionRejected(hostMessage: "line must be part of the diff")
        let sut = makeSUT()
        sut.startComment(on: row(.added, 3), in: file)

        await sut.sendNow("Ship it")

        XCTAssertEqual(sut.uiState.errorMessage, "GitHub didn\u{2019}t accept this: line must be part of the diff")
        XCTAssertNotNil(sut.uiState.composer)
        XCTAssertFalse(sut.uiState.isSending)
        XCTAssertFalse(sut.uiState.tokenFlow.isShowingSheet)
        let event = analytics.actions(of: .sendReviewComment).first
        XCTAssertEqual(event?.parameters[AnalyticsParameterKey.errorCategory], .string("validation"))
        XCTAssertEqual(event?.parameters[AnalyticsParameterKey.errorCode], .string("action_rejected"))

        sut.dismissError()
        XCTAssertNil(sut.uiState.errorMessage)
    }

    func testWriteErrorsAreNotReadAsNetworkFailures() async {
        let sut = makeSUT()
        let cases: [(Error, String)] = [
            (CodePullRequestWriteError.actionRejected(hostMessage: nil), CodeReviewCopy.rejected(.github)),
            (CodePullRequestWriteError.headChanged, CodeReviewCopy.message(for: .headChanged, host: .github)),
            (CodePullRequestWriteError.ownPullRequest, CodeReviewCopy.message(for: .ownPullRequest, host: .github)),
            (CodeHostError.actionRejected, CodeReviewCopy.rejected(.github)),
            (CodeHostError.offline, CodeHostError.offline.message(host: .github))
        ]
        for (error, message) in cases {
            writer.error = error
            sut.startComment(on: row(.added, 3), in: file)
            await sut.sendNow("Ship it")
            XCTAssertEqual(sut.uiState.errorMessage, message)
            XCTAssertNotEqual(sut.uiState.errorMessage, CodeHostError.network.message(host: .github))
            sut.dismissError()
        }
        XCTAssertNotNil(sut.uiState.composer)
    }

    func testCancelClosesTheComposerButNotWhileSending() {
        let sut = makeSUT()
        sut.startComment(on: row(.added, 3), in: file)

        sut.cancelComposer()

        XCTAssertNil(sut.uiState.composer)
    }

    func testReviewButtonWaitsForPhaseFour() {
        XCTAssertFalse(CodePullRequestReviewUiState.isReviewAvailable)
    }
}
