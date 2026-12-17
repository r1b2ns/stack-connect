import XCTest
import StackProtocols
@testable import StackConnect

/// Pull request reviews, phase 4 (Review board): the review sheet (who
/// presents it, the verdicts on your own pull request, the host's labels and
/// notes, Submit's rules), a review sent (drafts dropped only then, the pull
/// request read again), every failure keeping the drafts and the sheet, the
/// read-only sheet, the conversation's composer, the account deletion and
/// the wizard's copy.
@MainActor
final class CodePullRequestReviewSubmitTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var reader: MockCodePullRequestReader!
    private var writer: MockCodePullRequestWriter!
    private var factory: MockCodePullRequestProviderFactory!
    private var draftStore: CodeReviewDraftStore!
    private var accessCache: CodeHostWriteAccessCache!

    private let account = CodeHostFixtures.account(.github, id: "gh-1")
    private let presenter = UUID()
    private let path = "Sources/App.swift"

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

    private func repository(_ host: CodeHostKind = .github) -> CodeRepository {
        CodeHostFixtures.repository(host, path: "octo/hello", id: "1", branch: "main")
    }

    private func detail(own: Bool = false, state: CodePullRequestState = .open) -> CodePullRequestDetail {
        var detail = CodePullRequestFixtures.detail(state: state)
        detail.isOwnedByTokenUser = own
        return detail
    }

    private func makeSUT(_ detail: CodePullRequestDetail? = nil, host: CodeHostKind = .github) -> CodePullRequestReviewViewModel {
        CodePullRequestReviewViewModel(detail: detail ?? self.detail(), repository: repository(host), account: account, threads: [],
                                       draftStore: draftStore, keychain: keychain, analytics: analytics, providers: factory,
                                       accessCache: accessCache)
    }

    private func key(_ host: CodeHostKind = .github) -> CodePullRequestKey {
        CodePullRequestKey(accountId: account.id, repository: repository(host), number: 48)
    }

    private func pendingComment(_ id: String = "p1", line: Int = 12) -> CodeReviewDraftComment {
        CodeReviewDraftComment(id: id, position: CodeReviewLinePosition(path: path, oldLine: nil, newLine: line, side: .new),
                               body: "Use lineLimit(1)?", createdAt: Date(timeIntervalSince1970: 1))
    }

    /// A pull request with one pending comment, the sheet open.
    private func sutWithPendingComment(_ detail: CodePullRequestDetail? = nil, host: CodeHostKind = .github) async -> CodePullRequestReviewViewModel {
        await draftStore.addComment(pendingComment(), to: key(host))
        let sut = makeSUT(detail, host: host)
        await sut.loadPendingReview()
        sut.presentReview(from: presenter, on: .codePullRequestDetail)
        return sut
    }

    // MARK: - Presenting

    func testTheSheetOpensForTheScreenThatAskedOnlyWhileTheRequestIsOpen() {
        let sut = makeSUT()

        sut.presentReview(from: presenter, on: .codePullRequestFiles)
        sut.presentReview(from: UUID(), on: .codePullRequestFileDiff)

        XCTAssertEqual(sut.uiState.submit.presenterId, presenter, "One presenter at a time")
        XCTAssertEqual(analytics.taps(of: .review).count, 1)
        XCTAssertEqual(analytics.taps(of: .review).first?.parameters[AnalyticsParameterKey.screenName], .string("code_pull_request_files"))

        sut.dismissReview()
        XCTAssertFalse(sut.uiState.submit.isPresented)

        for state in [CodePullRequestState.merged, .closed] {
            let closed = makeSUT(detail(state: state))
            XCTAssertFalse(closed.uiState.canReview)
            closed.presentReview(from: presenter, on: .codePullRequestDetail)
            XCTAssertFalse(closed.uiState.submit.isPresented, "\(state)")
        }
        XCTAssertTrue(makeSUT(detail(state: .draft)).uiState.canReview)
    }

    func testTheDetailCountsThePendingCommentsBeforeTheFilesAreRead() async {
        await draftStore.addComment(pendingComment(), to: key())
        let sut = makeSUT()
        XCTAssertEqual(sut.uiState.pendingCount, 0)

        await sut.loadPendingReview()

        XCTAssertEqual(sut.uiState.pendingCount, 1)
        XCTAssertEqual(reader.filesCalls, [], "No file read for the count")
    }

    // MARK: - Verdicts

    func testOwnPullRequestOnlyComments() {
        let sut = makeSUT(detail(own: true))
        sut.presentReview(from: presenter, on: .codePullRequestDetail)

        XCTAssertTrue(sut.uiState.isAvailable(.comment))
        XCTAssertFalse(sut.uiState.isAvailable(.approve))
        XCTAssertFalse(sut.uiState.isAvailable(.requestChanges))

        sut.selectVerdict(.approve)
        sut.selectVerdict(.requestChanges)

        XCTAssertEqual(sut.uiState.selectedVerdict, .comment)
        XCTAssertTrue(analytics.taps(of: .reviewVerdict).isEmpty)
        XCTAssertEqual(CodeReviewCopy.verdictHelp(.approve, host: .github, isAvailable: false),
                       "You can\u{2019}t approve your own pull request.")
        XCTAssertEqual(CodeReviewCopy.verdictHelp(.requestChanges, host: .azureDevOps, isAvailable: false),
                       "You can\u{2019}t reject your own pull request.")
    }

    func testPickingAVerdictIsTracked() {
        let sut = makeSUT()
        sut.presentReview(from: presenter, on: .codePullRequestDetail)

        sut.selectVerdict(.requestChanges)
        sut.selectVerdict(.requestChanges)

        XCTAssertEqual(sut.uiState.selectedVerdict, .requestChanges)
        let taps = analytics.taps(of: .reviewVerdict)
        XCTAssertEqual(taps.count, 1)
        XCTAssertEqual(taps.first?.parameters[AnalyticsParameterKey.verdict], .string("request_changes"))
        XCTAssertEqual(taps.first?.parameters[AnalyticsParameterKey.screenName], .string("code_pull_request_review"))
    }

    func testHostLabelsAndNotes() {
        XCTAssertEqual(CodeReviewCopy.verdictTitle(.requestChanges, host: .github), "Request Changes")
        XCTAssertEqual(CodeReviewCopy.verdictTitle(.requestChanges, host: .gitlab), "Request Changes")
        XCTAssertEqual(CodeReviewCopy.verdictTitle(.requestChanges, host: .azureDevOps), "Reject")
        XCTAssertEqual(CodeReviewCopy.submitTitle(.comment, host: .github), "Send Comments")
        XCTAssertEqual(CodeReviewCopy.submitTitle(.approve, host: .gitlab), "Approve")
        XCTAssertEqual(CodeReviewCopy.submitTitle(.requestChanges, host: .azureDevOps), "Reject")

        XCTAssertNil(CodeReviewCopy.hostNote(.github, verdict: .requestChanges))
        XCTAssertNil(CodeReviewCopy.hostNote(.gitlab, verdict: .approve), "GitLab explains only its fallback")
        XCTAssertTrue(CodeReviewCopy.hostNote(.gitlab, verdict: .requestChanges)?.contains("removes your approval") == true)
        for verdict in CodeReviewSubmissionVerdict.sheetOrder {
            XCTAssertTrue(CodeReviewCopy.hostNote(.azureDevOps, verdict: verdict)?.contains("vote") == true, "\(verdict)")
        }
    }

    /// Prototype `PullRequestDetail.dc.html`: Azure DevOps votes Approve,
    /// Approve with Suggestions, Wait for Author and Reject (Comment kept);
    /// GitHub and GitLab keep Comment / Approve / Request Changes; the
    /// detail's Merge reads Complete on Azure DevOps.
    func testAzureDevOpsOffersItsFourVotesAndComplete() {
        XCTAssertEqual(CodeReviewSubmissionVerdict.sheetOrder(for: .azureDevOps),
                       [.comment, .approve, .approveWithSuggestions, .waitForAuthor, .requestChanges])
        XCTAssertEqual(CodeReviewSubmissionVerdict.sheetOrder(for: .github), [.comment, .approve, .requestChanges])
        XCTAssertEqual(CodeReviewSubmissionVerdict.sheetOrder(for: .gitlab), [.comment, .approve, .requestChanges])
        XCTAssertEqual(CodeReviewSubmissionVerdict.sheetOrder(for: .azureDevOps).map(\.azureVote), [nil, 10, 5, -5, -10])
        XCTAssertEqual(CodeReviewCopy.verdictTitle(.approveWithSuggestions, host: .azureDevOps), "Approve with Suggestions")
        XCTAssertEqual(CodeReviewCopy.verdictTitle(.waitForAuthor, host: .azureDevOps), "Wait for Author")
        XCTAssertEqual(CodeReviewSubmissionVerdict.waitForAuthor.resultingVerdict, .waitingForAuthor)
        XCTAssertEqual(CodeReviewSubmissionVerdict.approveWithSuggestions.resultingVerdict, .approvedWithSuggestions)
        XCTAssertTrue(CodeReviewSubmissionVerdict.waitForAuthor.needsAnotherAuthor, "Not on your own pull request")
        XCTAssertEqual(CodeReviewCopy.sentMessage(CodeReviewSubmitResult(verdict: .waitForAuthor, commentCount: 0, host: .azureDevOps)),
                       "You voted Wait for Author.")
        XCTAssertTrue(CodeReviewCopy.hostNote(.azureDevOps, verdict: .approve)?.contains("Wait for Author (\u{2212}5)") == true)
        XCTAssertEqual(CodeMergeCopy.mergeButton(.azureDevOps), "Complete")
        XCTAssertEqual(CodeMergeCopy.mergeButton(.github), "Merge")
        XCTAssertEqual(CodeMergeCopy.sheetTitle("!48", host: .azureDevOps), "Complete · !48")
        XCTAssertEqual(CodeMergeCopy.confirmTitle(.squash, host: .azureDevOps), "Complete")
        XCTAssertEqual(CodeMergeCopy.confirmTitle(.squash, host: .github), "Squash and Merge")
        XCTAssertEqual([CodeReviewSubmissionVerdict.approveWithSuggestions, .waitForAuthor].map(\.analyticsValue),
                       ["approve_with_suggestions", "wait_for_author"])
    }

    func testCommentNeedsASummaryOrAPendingComment() async {
        let sut = makeSUT()
        sut.presentReview(from: presenter, on: .codePullRequestDetail)
        XCTAssertFalse(sut.uiState.canSubmit)

        await sut.submitReview()
        XCTAssertTrue(writer.calls.isEmpty)

        sut.setSummary("   ")
        XCTAssertFalse(sut.uiState.canSubmit, "Blank")
        sut.setSummary("Looks good")
        XCTAssertTrue(sut.uiState.canSubmit)

        sut.setSummary("")
        sut.selectVerdict(.approve)
        XCTAssertTrue(sut.uiState.canSubmit, "A verdict alone is a review")
    }

    // MARK: - Submit

    func testASentReviewDropsTheDraftsAndReadsThePullRequestAgain() async throws {
        let sut = await sutWithPendingComment()
        var reloads = 0
        sut.onReviewSubmitted = { reloads += 1 }
        sut.setSummary("Nice work")
        sut.selectVerdict(.approve)

        await sut.submitReview()

        XCTAssertEqual(writer.calls, [.submitReview(CodeReviewSubmission(verdict: .approve, summary: "Nice work", comments: [pendingComment()]))])
        XCTAssertEqual(sut.uiState.draft, .empty)
        let stored = await draftStore.draft(for: key())
        XCTAssertTrue(stored.isEmpty, "Dropped on the device too")
        XCTAssertEqual(sut.uiState.submit.result, CodeReviewSubmitResult(verdict: .approve, commentCount: 1, host: .github))
        XCTAssertFalse(sut.uiState.submit.isSubmitting)
        XCTAssertTrue(sut.uiState.submit.isPresented, "The sheet says it was sent")
        await sut.reviewRefresh?.value
        XCTAssertEqual(reloads, 1)

        XCTAssertEqual(analytics.taps(of: .submitReview).first?.parameters[AnalyticsParameterKey.verdict], .string("approve"))
        let action = try XCTUnwrap(analytics.actions(of: .submitReview).first)
        XCTAssertEqual(action.parameters[AnalyticsParameterKey.result], .string("success"))
        XCTAssertEqual(action.parameters[AnalyticsParameterKey.verdict], .string("approve"))
        XCTAssertEqual(action.parameters[AnalyticsParameterKey.count], .int(1))
        XCTAssertEqual(action.parameters[AnalyticsParameterKey.kind], .string("github"))

        sut.dismissReview()
        XCTAssertFalse(sut.uiState.submit.isPresented)
        XCTAssertEqual(sut.uiState.submit.verdict, .comment, "The next review starts from Comment")
    }

    func testWithoutTheDetailOnlyTheThreadsAreReadAgain() async {
        let sut = await sutWithPendingComment()

        await sut.submitReview()
        await sut.reviewRefresh?.value

        XCTAssertEqual(reader.conversationCalls, 1)
    }

    func testEveryFailureKeepsTheDraftsAndTheSheet() async {
        let cases: [(Error, String, Bool)] = [
            (CodeHostError.offline, CodeHostError.offline.message(host: .github), false),
            (CodePullRequestWriteError.actionRejected(hostMessage: "Review cannot be empty"),
             "GitHub didn\u{2019}t accept this: Review cannot be empty", false),
            (CodePullRequestWriteError.ownPullRequest, CodeReviewCopy.message(for: .ownPullRequest, host: .github), false),
            (CodePullRequestWriteError.headChanged, CodeReviewCopy.message(for: .headChanged, host: .github), true),
            (CodeHostError.actionRejected, CodeReviewCopy.rejected(.github), false)
        ]
        let sut = await sutWithPendingComment()
        sut.setSummary("Please page")
        for (error, message, offersReload) in cases {
            writer.error = error
            await sut.submitReview()

            XCTAssertEqual(sut.uiState.submit.errorMessage, message)
            XCTAssertNotEqual(sut.uiState.submit.errorMessage, CodeHostError.network.message(host: .github))
            XCTAssertEqual(sut.uiState.submit.offersReload, offersReload)
            XCTAssertFalse(sut.uiState.submit.isSubmitting)
            XCTAssertTrue(sut.uiState.submit.isPresented)
            XCTAssertNil(sut.uiState.submit.result)
            XCTAssertEqual(sut.uiState.draft.comments.map(\.id), ["p1"])
            XCTAssertEqual(sut.uiState.draft.summary, "Please page")
            XCTAssertNil(sut.uiState.errorMessage, "Not the composer's alert")
            sut.dismissReviewError()
            XCTAssertNil(sut.uiState.submit.errorMessage)
        }
        let stored = await draftStore.draft(for: key())
        XCTAssertEqual(stored.comments.map(\.id), ["p1"], "Kept on the device")
        XCTAssertEqual(stored.summary, "Please page")
        XCTAssertEqual(analytics.results(of: .submitReview), Array(repeating: .failure, count: cases.count))
    }

    func testTheHeadMovedOffersReload() async {
        let sut = await sutWithPendingComment()
        var reloads = 0
        sut.onReviewSubmitted = { reloads += 1 }
        writer.error = CodePullRequestWriteError.headChanged
        await sut.submitReview()
        XCTAssertTrue(sut.uiState.submit.offersReload)

        await sut.reloadAfterHeadChange()

        XCTAssertEqual(reloads, 1)
        XCTAssertNil(sut.uiState.submit.errorMessage)
        XCTAssertFalse(sut.uiState.submit.offersReload)
        XCTAssertEqual(sut.uiState.pendingCount, 1)
    }

    func testA403OpensTheReviewsReadOnlySheetAndKeepsTheDrafts() async {
        writer.error = CodeHostError.missingScope
        let sut = await sutWithPendingComment()

        await sut.submitReview()

        XCTAssertTrue(sut.uiState.submit.tokenFlow.isShowingSheet)
        XCTAssertFalse(sut.uiState.tokenFlow.isShowingSheet, "Not the composer's")
        XCTAssertFalse(sut.uiState.generalComment.tokenFlow.isShowingSheet)
        XCTAssertEqual(sut.uiState.writeAccess, .readOnly)
        XCTAssertEqual(accessCache.access(accountId: account.id, repositoryId: "1"), .readOnly)
        XCTAssertEqual(sut.uiState.pendingCount, 1)
        XCTAssertNil(sut.uiState.submit.errorMessage)
    }

    func testAKnownReadOnlyTokenGetsTheSheetBeforeAnyCallThenUpdateTokenProbesAgain() async {
        writer.access = .readOnly
        let sut = await sutWithPendingComment()
        await sut.load()

        await sut.submitReview()

        XCTAssertTrue(writer.calls.isEmpty)
        XCTAssertTrue(sut.uiState.submit.tokenFlow.isShowingSheet)
        let failure = analytics.actions(of: .submitReview).first
        XCTAssertEqual(failure?.parameters[AnalyticsParameterKey.errorCategory], .string("forbidden"))
        XCTAssertEqual(failure?.parameters[AnalyticsParameterKey.errorCode], .string("read_only"))

        sut.closeReadOnlySheet(.review, updateToken: true)
        sut.closeReadOnlySheet(.review, updateToken: false)
        sut.readOnlySheetDidDismiss(.review)
        XCTAssertTrue(sut.uiState.submit.tokenFlow.isShowingTokenUpdate)
        XCTAssertTrue(sut.uiState.submit.isPresented, "Back to the review afterwards")

        writer.access = .canWrite
        await sut.tokenUpdateDidFinish(.review)
        XCTAssertFalse(sut.uiState.submit.tokenFlow.isShowingTokenUpdate)
        XCTAssertEqual(sut.uiState.writeAccess, .canWrite)

        await sut.submitReview()
        XCTAssertEqual(writer.calls.count, 1)
        XCTAssertNotNil(sut.uiState.submit.result)
    }

    func testTheReadOnlySheetOfAReviewSaysNothingWasLost() {
        let message = CodeWritePurpose.review.readOnlyMessage(.gitlab)
        XCTAssertTrue(message.hasPrefix(CodeReviewCopy.readOnlyMessage(.gitlab)))
        XCTAssertTrue(message.hasSuffix(CodeReviewCopy.reviewNotSent))
        XCTAssertEqual(CodeWritePurpose.review.writePermission(.gitlab), "api")
        XCTAssertEqual(CodeWritePurpose.pullRequests.readOnlyMessage(.github), CodeReviewCopy.readOnlyMessage(.github))
        XCTAssertEqual(CodeWritePurpose.ci.writePermission(.github), CodeCIActionsCopy.writePermission(.github))
    }

    // MARK: - Pending comments and summary

    func testTheSummaryIsKeptOnTheDeviceAndSurvivesADeletion() async {
        let sut = await sutWithPendingComment()
        await draftStore.addComment(pendingComment("p2", line: 30), to: key())
        await sut.loadPendingReview()

        sut.setSummary("Halfway")
        await sut.deletePending(sut.uiState.draft.comments[0], on: .codePullRequestReview)

        XCTAssertEqual(sut.uiState.draft.comments.map(\.id), ["p2"])
        XCTAssertEqual(sut.uiState.draft.summary, "Halfway", "The typed summary isn't replaced by the stored one")
        XCTAssertEqual(analytics.taps(of: .deletePendingComment).first?.parameters[AnalyticsParameterKey.screenName],
                       .string("code_pull_request_review"))

        sut.setSummary("Halfway there")
        sut.dismissReview()
        await sut.summarySave?.value
        let reopened = makeSUT()
        await reopened.loadPendingReview()
        XCTAssertEqual(reopened.uiState.draft.summary, "Halfway there", "Written when the sheet closes")
    }

    func testPendingCommentsAreListedByFileAndLine() async {
        await draftStore.addComment(CodeReviewDraftComment(id: "b", position: CodeReviewLinePosition(path: "B.swift", oldLine: nil, newLine: 3, side: .new),
                                                           body: "b"), to: key())
        await draftStore.addComment(CodeReviewDraftComment(id: "a2", position: CodeReviewLinePosition(path: "A.swift", oldLine: nil, newLine: 40, side: .new),
                                                           body: "a2"), to: key())
        await draftStore.addComment(CodeReviewDraftComment(id: "a1", position: CodeReviewLinePosition(path: "A.swift", oldLine: 7, newLine: nil, side: .old),
                                                           body: "a1"), to: key())
        let sut = makeSUT()
        await sut.loadPendingReview()

        XCTAssertEqual(sut.uiState.sortedPendingComments.map(\.id), ["a1", "a2", "b"])
        XCTAssertEqual(CodeReviewCopy.pendingLocation(sut.uiState.sortedPendingComments[1].position), "A.swift · Line 40")
    }

    func testPreparingAFileReadsPagesUntilItIsThere() async {
        let first = (0..<100).map { CodeBrowsingFixtures.file("F\($0).swift") }
        reader.filesPages[nil] = .success(CodePage(items: first, nextCursor: "2"))
        reader.filesPages["2"] = .success(CodePage(items: [CodeBrowsingFixtures.file(path)], nextCursor: nil))
        let sut = makeSUT()

        let found = await sut.prepareFile(path)
        let missing = await sut.prepareFile("Nope.swift")

        XCTAssertTrue(found)
        XCTAssertFalse(missing)
        XCTAssertEqual(reader.filesCalls, [nil, "2"])
    }

    // MARK: - Results

    func testTheSentMessageNamesTheVerdictAndTheComments() {
        func message(_ verdict: CodeReviewSubmissionVerdict, _ count: Int, _ host: CodeHostKind = .github) -> String {
            CodeReviewCopy.sentMessage(CodeReviewSubmitResult(verdict: verdict, commentCount: count, host: host))
        }
        XCTAssertEqual(message(.approve, 2), "You approved the pull request with 2 comments.")
        XCTAssertEqual(message(.approve, 1), "You approved the pull request with 1 comment.")
        XCTAssertEqual(message(.approve, 0), "You approved the pull request.")
        XCTAssertEqual(message(.requestChanges, 2), "You requested changes with 2 comments.")
        XCTAssertEqual(message(.requestChanges, 0, .azureDevOps), "You rejected the pull request.")
        XCTAssertEqual(message(.comment, 3), "3 comments sent.")
        XCTAssertEqual(message(.comment, 0), "Your comment was sent.")
    }

    // MARK: - General comment

    func testAGeneralCommentIsPostedAndAddedToTheConversation() async throws {
        let sut = makeSUT()
        var changes: [[CodeReviewThread]] = []
        sut.onThreadsChange = { changes.append($0) }

        let sent = await sut.sendGeneralComment("  Thanks!  ")

        XCTAssertTrue(sent)
        XCTAssertEqual(writer.calls, [.generalComment("Thanks!")])
        let thread = try XCTUnwrap(sut.uiState.threads?.last)
        XCTAssertEqual(thread.kind, .general)
        XCTAssertFalse(thread.canReply, "GitHub general comments take no reply")
        XCTAssertEqual(changes.first?.last?.root?.body, "Thanks!")
        XCTAssertEqual(sut.uiState.toast?.text, CodeReviewCopy.commentSent)
        XCTAssertFalse(sut.uiState.generalComment.isSending)
        await sut.threadsRefresh?.value
        XCTAssertEqual(reader.conversationCalls, 1)
        XCTAssertEqual(analytics.taps(of: .sendGeneralComment).count, 1)
        XCTAssertEqual(analytics.results(of: .postGeneralComment), [.success])
    }

    func testABlankGeneralCommentIsNotSent() async {
        let sut = makeSUT()

        let sent = await sut.sendGeneralComment(" \n ")

        XCTAssertFalse(sent)
        XCTAssertTrue(writer.calls.isEmpty)
    }

    func testAFailedGeneralCommentKeepsTheTextAndExplains() async {
        let sut = makeSUT()
        writer.error = CodePullRequestWriteError.actionRejected(hostMessage: nil)

        let rejected = await sut.sendGeneralComment("Thanks!")

        XCTAssertFalse(rejected, "The field keeps its text")
        XCTAssertEqual(sut.uiState.generalComment.errorMessage, CodeReviewCopy.rejected(.github))
        XCTAssertNil(sut.uiState.errorMessage)
        XCTAssertNil(sut.uiState.submit.errorMessage)
        sut.dismissGeneralCommentError()
        XCTAssertNil(sut.uiState.generalComment.errorMessage)

        writer.error = CodeHostError.missingScope
        let readOnly = await sut.sendGeneralComment("Thanks!")
        XCTAssertFalse(readOnly)
        XCTAssertTrue(sut.uiState.generalComment.tokenFlow.isShowingSheet)
        XCTAssertFalse(sut.uiState.submit.tokenFlow.isShowingSheet)

        let again = await sut.sendGeneralComment("Thanks!")
        XCTAssertFalse(again)
        XCTAssertEqual(writer.calls.count, 2, "Known read-only now: no third call")
    }

    // MARK: - Detail

    func testTheDetailReadsThePullRequestAgainAfterAReview() async throws {
        reader.detailResult = .success(CodePullRequestFixtures.detail())
        reader.reviewersResult = .success([CodePullRequestFixtures.reviewer("me", .pending, viewer: true)])
        await draftStore.addComment(pendingComment(), to: key())
        let detail = CodePullRequestDetailViewModel(pull: CodePullRequestFixtures.pull(48), repository: repository(), account: account,
                                                    storage: storage, keychain: keychain, analytics: analytics, providers: factory,
                                                    draftStore: draftStore, accessCache: accessCache)
        await detail.load()
        let review = try XCTUnwrap(detail.review)
        XCTAssertEqual(review.uiState.pendingCount, 1, "Counted for the Review button")
        var changes = 0
        let observation = detail.objectWillChange.sink { changes += 1 }
        defer { observation.cancel() }

        reader.reviewersResult = .success([CodePullRequestFixtures.reviewer("me", .approved, viewer: true)])
        review.presentReview(from: presenter, on: .codePullRequestDetail)
        XCTAssertGreaterThan(changes, 0, "The detail sees the review state change")
        review.selectVerdict(.approve)
        await review.submitReview()
        await review.reviewRefresh?.value

        XCTAssertEqual(reader.detailCalls, [48, 48])
        XCTAssertEqual(detail.uiState.reviewers?.first?.verdict, .approved, "Your verdict updates")
        XCTAssertEqual(review.uiState.pendingCount, 0)
    }

    // MARK: - Account deletion

    func testDeletingACodeHostAccountForgetsItsPendingReviewsAndViewedFiles() async throws {
        let other = CodeHostFixtures.account(.gitlab, id: "gl-1")
        try await storage.save(account, id: account.id)
        try await storage.save(other, id: other.id)
        let otherKey = CodePullRequestKey(accountId: other.id, repository: repository(.gitlab), number: 7)
        await draftStore.addComment(pendingComment(), to: key())
        await draftStore.setViewed(path, viewed: true, for: key(), headSHA: "h")
        await draftStore.addComment(pendingComment(), to: otherKey)

        try await AccountCascadeDeleter.delete(account, storage: storage, keychain: keychain)

        let deleted = await CodeReviewDraftStore(storage: storage).draft(for: key())
        let viewed = await CodeReviewDraftStore(storage: storage).viewedFiles(for: key(), headSHA: "h")
        let kept = await CodeReviewDraftStore(storage: storage).draft(for: otherKey)
        XCTAssertTrue(deleted.isEmpty)
        XCTAssertTrue(viewed.isEmpty)
        XCTAssertEqual(kept.comments.count, 1, "Other accounts keep theirs")
    }

    // MARK: - Analytics names

    func testAnalyticsNames() {
        XCTAssertEqual(AnalyticsScreen.codePullRequestReview.rawValue, "code_pull_request_review")
        let buttons: [AnalyticsButton] = [.review, .submitReview, .reviewVerdict, .sendGeneralComment]
        XCTAssertEqual(buttons.map(\.rawValue), ["review", "submit_review", "review_verdict", "send_general_comment"])
        XCTAssertEqual([AnalyticsAction.submitReview, .postGeneralComment].map(\.rawValue), ["submit_review", "post_general_comment"])
        XCTAssertEqual(AnalyticsParameterKey.verdict, "verdict")
        XCTAssertEqual(CodeReviewSubmissionVerdict.sheetOrder.map(\.analyticsValue), ["comment", "approve", "request_changes"])
        for raw in buttons.map(\.rawValue) + ["code_pull_request_review", "post_general_comment", "request_changes"] {
            XCTAssertLessThanOrEqual(raw.count, FirebaseAnalyticsPayload.maxStringValueLength, raw)
        }
    }
}
