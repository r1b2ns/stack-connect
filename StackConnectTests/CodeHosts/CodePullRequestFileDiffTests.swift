import XCTest
import StackProtocols
@testable import StackConnect

/// Pull request reviews, phase 3: the diff viewer with a pull request
/// source (read through the pull request reader, tracked on its own screen,
/// files growing page by page while the shown file stays), the detail's
/// review state handed to the files route, and the analytics names.
@MainActor
final class CodePullRequestFileDiffTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var browser: MockCodeHostBrowser!
    private var reader: MockCodePullRequestReader!
    private var factory: MockCodePullRequestProviderFactory!

    private let repository = CodeHostFixtures.repository(path: "octo/hello", id: "1", branch: "main")
    private let account = CodeHostFixtures.account(.github, id: "gh-1")
    private let detail = CodePullRequestFixtures.detail()
    private let parsed = CodeUnifiedDiffParser.parse(CodeBrowsingFixtures.patch)
    private let files = [CodeBrowsingFixtures.file("A.swift"), CodeBrowsingFixtures.file("B.swift")]

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        browser = MockCodeHostBrowser()
        reader = MockCodePullRequestReader()
        factory = MockCodePullRequestProviderFactory(provider: MockCodeHostProvider(host: .github), browser: browser, reader: reader)
        CodeHostCredentials(host: .github, token: "t").save(accountId: account.id, keychain: keychain)
    }

    override func tearDown() async throws {
        storage = nil
        keychain = nil
        analytics = nil
        browser = nil
        reader = nil
        factory = nil
        try await super.tearDown()
    }

    private func makeSUT(path: String = "B.swift") -> CodeFileDiffViewModel {
        CodeFileDiffViewModel(pullRequest: detail, files: files, path: path, repository: repository, account: account,
                              keychain: keychain, analytics: analytics, providers: factory)
    }

    // MARK: - Diff source

    func testReadsThePullRequestsDiffThroughTheReader() async {
        reader.diffResults["B.swift"] = .success(parsed)
        let sut = makeSUT()

        await sut.load()

        XCTAssertEqual(reader.diffCalls, ["B.swift"])
        XCTAssertTrue(browser.diffCalls.isEmpty, "Never the commit browser")
        XCTAssertEqual(sut.uiState.position, 2)
        XCTAssertEqual(sut.uiState.rows.count, 7)
        XCTAssertEqual(sut.uiState.subjectName, "#48")
        XCTAssertEqual(sut.uiState.webURL, detail.webURL)
        XCTAssertNil(sut.uiState.commit)
        XCTAssertEqual(sut.uiState.pullRequest?.number, 48)
    }

    func testFailureAndButtonsOnThePullRequestScreen() async {
        reader.diffResults["B.swift"] = .failure(.offline)
        let sut = makeSUT()

        await sut.load()
        sut.showNextFile()
        sut.setWrapsLines(true)

        XCTAssertEqual(sut.uiState.errors["B.swift"], CodeHostError.offline.message(host: .github))
        XCTAssertEqual(sut.uiState.position, 1, "Wraps around")
        let screens = analytics.trackedEvents.map { $0.parameters[AnalyticsParameterKey.screenName] }
        XCTAssertEqual(screens.count, 2)
        XCTAssertTrue(screens.allSatisfy { $0 == .string(AnalyticsScreen.codePullRequestFileDiff.rawValue) })
    }

    func testMoreFilesKeepTheShownOne() {
        let sut = makeSUT(path: "B.swift")

        sut.setFiles([CodeBrowsingFixtures.file("0.swift")] + files + [CodeBrowsingFixtures.file("C.swift")])

        XCTAssertEqual(sut.uiState.file?.path, "B.swift")
        XCTAssertEqual(sut.uiState.position, 3)
        XCTAssertEqual(sut.uiState.files.count, 4)
        sut.setFiles([])
        XCTAssertEqual(sut.uiState.files.count, 4, "Never emptied")
    }

    func testACommitsFilesNeverChange() {
        let commit = CodeBrowsingFixtures.detail()
        let sut = CodeFileDiffViewModel(commit: commit, path: commit.files[1].path, repository: repository, account: account,
                                        keychain: keychain, analytics: analytics, providers: factory)

        sut.setFiles(files)

        XCTAssertEqual(sut.uiState.files, commit.files)
        XCTAssertEqual(sut.uiState.commit?.sha, commit.sha)
        XCTAssertEqual(sut.uiState.subjectName, CodeCommitRow.shortSHA(commit.sha))
        sut.showNextFile()
        XCTAssertEqual(analytics.taps(of: .nextFile).first?.parameters[AnalyticsParameterKey.screenName],
                       .string(AnalyticsScreen.codeFileDiff.rawValue), "A commit's diff stays on code_file_diff")
    }

    // MARK: - Detail hand-off

    func testTheDetailHandsItsReviewStateToTheFilesRoute() async throws {
        let thread = CodePullRequestFixtures.thread("t1", kind: .line,
                                                    position: CodeReviewLinePosition(path: "A.swift", oldLine: nil, newLine: 3, side: .new),
                                                    comments: [CodePullRequestFixtures.comment("c1", at: nil)])
        reader.detailResult = .success(detail)
        reader.conversationResult = .success([thread])
        let sut = CodePullRequestDetailViewModel(pull: CodePullRequestFixtures.pull(48), repository: repository, account: account,
                                                 storage: storage, keychain: keychain, analytics: analytics, providers: factory)
        XCTAssertNil(sut.review)

        await sut.load()

        let review = try XCTUnwrap(sut.review)
        XCTAssertEqual(review.uiState.detail.number, 48)
        XCTAssertEqual(review.uiState.threads?.map(\.id), ["t1"])

        // A thread sent from the diff shows in the detail's conversation.
        review.onThreadsChange?([thread, CodePullRequestFixtures.thread("t2", comments: [CodePullRequestFixtures.comment("c2", at: nil)])])
        XCTAssertEqual(sut.uiState.threads?.map(\.id), ["t1", "t2"])

        await sut.refresh()
        XCTAssertTrue(sut.review === review, "One review state per detail")

        var routes: [HomeRoute] = []
        let coordinator = HomeCoordinator(routeHandler: { routes.append($0) })
        coordinator.navigateToCodePullRequestFiles(review: review)
        coordinator.navigateToCodePullRequestFileDiff(review: review, path: "A.swift")
        XCTAssertEqual(routes, [.codePullRequestFiles(review: CodeLoadedPullRequest(review)),
                                .codePullRequestFileDiff(review: CodeLoadedPullRequest(review), path: "A.swift")])
        let other = CodePullRequestReviewViewModel(detail: detail, repository: repository, account: account,
                                                   draftStore: CodeReviewDraftStore(storage: storage), providers: factory)
        XCTAssertNotEqual(CodeLoadedPullRequest(review), CodeLoadedPullRequest(other), "By identity")
    }

    // MARK: - Analytics names

    func testAnalyticsNames() {
        XCTAssertEqual([AnalyticsScreen.codePullRequestFiles, .codePullRequestFileDiff].map(\.rawValue),
                       ["code_pull_request_files", "code_pull_request_file_diff"])
        let buttons: [AnalyticsButton] = [.pullRequestFiles, .reviewLineComment, .sendCommentNow, .addToReview, .replyThread,
                                          .editPendingComment, .deletePendingComment, .fileViewed]
        XCTAssertEqual(buttons.map(\.rawValue), ["pull_request_files", "review_line_comment", "send_comment_now", "add_to_review",
                                                 "reply_thread", "edit_pending_comment", "delete_pending_comment", "file_viewed"])
        XCTAssertEqual([AnalyticsAction.sendReviewComment, .replyReviewThread].map(\.rawValue), ["send_review_comment", "reply_review_thread"])
        XCTAssertEqual(AnalyticsParameterKey.viewed, "viewed")
        for raw in buttons.map(\.rawValue) + ["code_pull_request_file_diff", "send_review_comment", "reply_review_thread"] {
            XCTAssertLessThanOrEqual(raw.count, FirebaseAnalyticsPayload.maxStringValueLength, raw)
        }
    }

    // MARK: - Read-only flow

    func testReadOnlyFlowIgnoresTheLateBindingWrite() {
        var flow = CodeReadOnlyTokenFlow()
        flow.closeSheet(updateToken: true)
        XCTAssertFalse(flow.wantsTokenUpdate, "Nothing on screen: nothing to close")

        flow.showSheet()
        flow.closeSheet(updateToken: true)
        flow.closeSheet(updateToken: false)
        flow.sheetDidDismiss()

        XCTAssertTrue(flow.isShowingTokenUpdate)
        flow.tokenUpdateDidFinish()
        XCTAssertEqual(flow, CodeReadOnlyTokenFlow())
    }
}
