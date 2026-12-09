import XCTest
@testable import StackConnect

/// Pull request reviews, phase 1 (plan `pull-request-reviews.md`): the
/// availability (no flag of its own: the same as code browsing), the models
/// (tolerant decoding, line positions, verdicts, summaries, drafts, merge
/// options) and the HTTP client's pull request write mapping.
final class CodePullRequestReviewModelTests: XCTestCase {

    // MARK: - Availability

    func testReviewsShipWithCodeBrowsingAndIgnoreTheCIWritesFlag() {
        XCTAssertFalse(FeatureFlags.testing([:]).allowsCodePullRequestReviews)
        XCTAssertTrue(FeatureFlags.testing([.codeBrowsing: true]).allowsCodePullRequestReviews)
        XCTAssertTrue(FeatureFlags.testing([.codeBrowsing: true, .codeHostCIWrites: false]).allowsCodePullRequestReviews,
                      "review and merge writes don't depend on the CI writes flag")
        XCTAssertFalse(FeatureFlags.testing([.codeBrowsing: false, .codeHostCIWrites: true]).allowsCodePullRequestReviews)
        XCTAssertFalse(FeatureFlag.allCases.map(\.rawValue).contains { $0.lowercased().contains("pullrequestreview") },
                       "no flag of its own")
    }

    // MARK: - Tolerant decoding

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    func testUnknownEnumValuesDecodeToSafeDefaults() throws {
        XCTAssertEqual(try decode([CodePullRequestState].self, #"["open","draft","merged","closed","locked"]"#),
                       [.open, .draft, .merged, .closed, .closed])
        XCTAssertEqual(try decode([CodeMergeMethod].self, #"["squash","rebaseMerge","fastForward","octopus"]"#),
                       [.squash, .rebaseMerge, .fastForward, .merge])
        XCTAssertEqual(try decode([CodeReviewVerdict].self, #"["approved","waitingForAuthor","dismissed"]"#),
                       [.approved, .waitingForAuthor, .pending])
        XCTAssertEqual(try decode([CodeReviewLineSide].self, #"["old","middle"]"#), [.old, .new])
        XCTAssertEqual(try decode([CodeReviewThreadKind].self, #"["line","suggestion"]"#), [.line, .general])
    }

    func testMergeBlocksRoundTripAndAnUnknownKindIsOther() throws {
        let blocks: [CodePullRequestMergeBlock] = [.notOpen, .draft, .conflicts, .checksFailing, .checksPending, .approvalsMissing(2),
                                                   .approvalsMissing(nil), .changesRequested, .behindTarget, .unresolvedThreads,
                                                   .policy("Build validation"), .other("blocked"), .other(nil)]
        let data = try JSONEncoder().encode(blocks)
        XCTAssertEqual(try JSONDecoder().decode([CodePullRequestMergeBlock].self, from: data), blocks)
        XCTAssertEqual(try decode([CodePullRequestMergeBlock].self, #"[{"kind":"frozen","name":"x"},{}]"#), [.other("x"), .other(nil)])
    }

    func testADetailRoundTripsThroughJSON() throws {
        let detail = Self.detail()
        let decoded = try JSONDecoder().decode(CodePullRequestDetail.self, from: JSONEncoder().encode(detail))
        XCTAssertEqual(decoded, detail)
    }

    func testAPullRequestCachedBeforeTheHeadSHADecodesWithoutIt() throws {
        let json = #"{"number":7,"title":"T","isDraft":false}"#
        let pull = try decode(CodePullRequest.self, json)
        XCTAssertNil(pull.headSHA)
        XCTAssertNil(pull.requestedReviewers)
    }

    func testAChangedFileCachedBeforeTheTrackingIdDecodesWithoutIt() throws {
        let file = try decode(CodeFileChange.self, #"{"path":"a.swift","kind":"modified","isBinary":false,"isTooLarge":false}"#)
        XCTAssertNil(file.changeTrackingId)
    }

    // MARK: - Detail

    static func detail(state: CodePullRequestState = .open, methods: [CodeMergeMethod] = [.merge, .squash],
                       preferred: CodeMergeMethod? = .squash) -> CodePullRequestDetail {
        CodePullRequestDetail(number: 128, title: "feat(code): select tags like branches", body: "Body", author: "ana-lima",
                              authorDisplayName: nil, state: state, sourceBranch: "feature/tags", targetBranch: "main",
                              headSHA: "head", baseSHA: "base", createdAt: Date(timeIntervalSince1970: 100),
                              webURL: URL(string: "https://github.com/o/r/pull/128"), isOwnedByTokenUser: false,
                              mergeability: .blocked([.checksFailing]), allowedMergeMethods: methods, defaultMergeMethod: preferred,
                              deletesSourceBranchByDefault: true, changedFilesCount: 4, additions: 38, deletions: 6)
    }

    func testDetailHelpers() {
        let detail = Self.detail()
        XCTAssertEqual(detail.preferredMergeMethod, .squash)
        XCTAssertEqual(Self.detail(preferred: .rebase).preferredMergeMethod, .merge, "a default the repository doesn't allow falls back")
        XCTAssertEqual(detail.summary.number, 128)
        XCTAssertEqual(detail.summary.headSHA, "head")
        XCTAssertFalse(detail.summary.isDraft)
        XCTAssertTrue(Self.detail(state: .draft).summary.isDraft)
        XCTAssertTrue(CodePullRequestState.draft.isOpen)
        XCTAssertFalse(CodePullRequestState.merged.isOpen)
    }

    func testMergeability() {
        XCTAssertTrue(CodePullRequestMergeability.mergeable.canMerge)
        XCTAssertFalse(CodePullRequestMergeability.unknown.canMerge)
        XCTAssertFalse(CodePullRequestMergeability.unknown.isBlocked)
        XCTAssertTrue(CodePullRequestMergeability.blocked([.draft]).isBlocked)
        XCTAssertTrue(CodeMergeMethod.squash.takesCommitMessage)
        XCTAssertFalse(CodeMergeMethod.rebase.takesCommitMessage)
        XCTAssertFalse(CodeMergeMethod.fastForward.takesCommitMessage)
    }

    // MARK: - Verdicts

    func testAzureVotesMapBothWays() {
        XCTAssertEqual([10, 5, 0, -5, -10, nil].map(CodeReviewVerdict.azure(vote:)),
                       [.approved, .approvedWithSuggestions, .pending, .waitingForAuthor, .changesRequested, .pending])
        XCTAssertEqual(CodeReviewVerdict.approved.azureVote, 10)
        XCTAssertEqual(CodeReviewVerdict.changesRequested.azureVote, -10)
        XCTAssertNil(CodeReviewVerdict.commented.azureVote)
        XCTAssertTrue(CodeReviewVerdict.approvedWithSuggestions.isApproval)
        XCTAssertTrue(CodeReviewVerdict.waitingForAuthor.isBlocking)
    }

    func testReviewSummaryState() {
        func reviewer(_ id: String, _ verdict: CodeReviewVerdict, viewer: Bool = false) -> CodePullRequestReviewer {
            CodePullRequestReviewer(id: id, login: id, verdict: verdict, isViewer: viewer)
        }
        let pending = CodePullRequestReviewSummary.from([reviewer("me", .pending, viewer: true), reviewer("a", .approved)])
        XCTAssertEqual(pending.state, .reviewPending)
        XCTAssertEqual(pending.approvals, 1)
        XCTAssertEqual(CodePullRequestReviewSummary.from([reviewer("a", .approved), reviewer("b", .changesRequested)]).state, .changesRequested)
        XCTAssertEqual(CodePullRequestReviewSummary.from([reviewer("a", .approved), reviewer("b", .approvedWithSuggestions)]).state, .approved(2))
        XCTAssertEqual(CodePullRequestReviewSummary.from([reviewer("a", .approved)], hasConflicts: true).state, .conflicts)
        XCTAssertEqual(CodePullRequestReviewSummary.from([]).state, .waiting)
    }

    func testReviewerName() {
        XCTAssertEqual(CodePullRequestReviewer(id: "id", login: "ana", displayName: "Ana Lima", verdict: .pending).name, "Ana Lima")
        XCTAssertEqual(CodePullRequestReviewer(id: "id", login: "ana", displayName: "", verdict: .pending).name, "ana")
        XCTAssertEqual(CodePullRequestReviewer(id: "id", login: nil, displayName: nil, verdict: .pending).name, "id")
    }

    // MARK: - Line positions

    private let file = CodeFileChange(path: "Sources/New.swift", previousPath: "Sources/Old.swift", kind: .renamed)

    func testALinePositionFollowsTheDiffRowsSide() throws {
        let added = try XCTUnwrap(CodeReviewLinePosition(line: CodeDiffLine(kind: .added, oldNumber: nil, newNumber: 42, text: "x"), file: file))
        XCTAssertEqual(added, CodeReviewLinePosition(path: "Sources/New.swift", oldPath: "Sources/Old.swift", oldLine: nil, newLine: 42, side: .new))
        XCTAssertEqual(added.line, 42)
        XCTAssertEqual(added.githubSide, "RIGHT")
        XCTAssertEqual(added.previousPath, "Sources/Old.swift")

        let removed = try XCTUnwrap(CodeReviewLinePosition(line: CodeDiffLine(kind: .removed, oldNumber: 43, newNumber: nil, text: "y"), file: file))
        XCTAssertEqual(removed.side, .old)
        XCTAssertEqual(removed.line, 43)
        XCTAssertNil(removed.newLine)
        XCTAssertEqual(removed.githubSide, "LEFT")

        let context = try XCTUnwrap(CodeReviewLinePosition(line: CodeDiffLine(kind: .context, oldNumber: 44, newNumber: 46, text: "z"), file: file))
        XCTAssertEqual(context.side, .new)
        XCTAssertEqual(context.oldLine, 44, "GitLab wants both numbers for an unchanged line")
        XCTAssertEqual(context.newLine, 46)

        XCTAssertNil(CodeReviewLinePosition(line: CodeDiffLine(kind: .added, oldNumber: nil, newNumber: nil, text: ""), file: file))
        let plain = CodeFileChange(path: "a.swift", previousPath: "a.swift", kind: .modified)
        XCTAssertNil(CodeReviewLinePosition(line: CodeDiffLine(kind: .added, oldNumber: nil, newNumber: 1, text: ""), file: plain)?.oldPath,
                     "the same path isn't a rename")
    }

    func testALinePositionMatchesItsRowOnly() {
        let position = CodeReviewLinePosition(path: "a.swift", oldLine: nil, newLine: 42, side: .new)
        XCTAssertTrue(position.matches(CodeDiffLine(kind: .added, oldNumber: nil, newNumber: 42, text: ""), path: "a.swift"))
        XCTAssertTrue(position.matches(CodeDiffLine(kind: .context, oldNumber: 40, newNumber: 42, text: ""), path: "a.swift"))
        XCTAssertFalse(position.matches(CodeDiffLine(kind: .removed, oldNumber: 42, newNumber: nil, text: ""), path: "a.swift"))
        XCTAssertFalse(position.matches(CodeDiffLine(kind: .added, oldNumber: nil, newNumber: 42, text: ""), path: "b.swift"))
        let old = CodeReviewLinePosition(path: "a.swift", oldLine: 7, newLine: nil, side: .old)
        XCTAssertTrue(old.matches(CodeDiffLine(kind: .removed, oldNumber: 7, newNumber: nil, text: ""), path: "a.swift"))
        XCTAssertFalse(old.matches(CodeDiffLine(kind: .context, oldNumber: 7, newNumber: 7, text: ""), path: "a.swift"))
    }

    // MARK: - Pending review and submission

    func testDraftAndSubmission() {
        let position = CodeReviewLinePosition(path: "a.swift", oldLine: nil, newLine: 9, side: .new)
        let early = CodeReviewDraftComment(id: "2", position: CodeReviewLinePosition(path: "a.swift", oldLine: nil, newLine: 3, side: .new),
                                           body: "b", createdAt: Date(timeIntervalSince1970: 2))
        let late = CodeReviewDraftComment(id: "1", position: position, body: "a", createdAt: Date(timeIntervalSince1970: 1))
        let draft = CodeReviewDraft(comments: [late, early], summary: "  ")
        XCTAssertFalse(draft.isEmpty)
        XCTAssertTrue(CodeReviewDraft(summary: " \n").isEmpty)
        XCTAssertEqual(draft.comments(on: "a.swift").map(\.id), ["2", "1"], "line order")

        let submission = CodeReviewSubmission(verdict: .approve, draft: draft)
        XCTAssertNil(submission.trimmedSummary)
        XCTAssertEqual(submission.comments.count, 2)
        XCTAssertTrue(CodeReviewSubmission(verdict: .comment).isEmpty)
        XCTAssertFalse(CodeReviewSubmission(verdict: .approve).isEmpty)
        XCTAssertTrue(CodeReviewSubmissionVerdict.requestChanges.needsAnotherAuthor)
        XCTAssertFalse(CodeReviewSubmissionVerdict.comment.needsAnotherAuthor)
    }

    func testMergeOptionsTrim() {
        let options = CodeMergeOptions(method: .squash, title: "  ", message: " Done \n", deleteSourceBranch: true, expectedHeadSHA: "h")
        XCTAssertNil(options.trimmedTitle)
        XCTAssertEqual(options.trimmedMessage, "Done")
    }

    func testPullRequestKey() {
        let repository = CodeHostFixtures.repository(path: "o/r")
        XCTAssertEqual(CodePullRequestKey(accountId: "acc", repository: repository, number: 5).storageKey, "acc|github:o/r|5")
    }

    // MARK: - HTTP write mapping

    private func response(_ status: Int) -> HTTPURLResponse {
        HTTPURLResponse(url: URL(string: "https://api.github.com/x")!, statusCode: status, httpVersion: nil, headerFields: [:])!
    }

    func testPullRequestWriteErrorMapping() {
        let now = Date()
        let message = Data(#"{"message":"Pull Request is not mergeable"}"#.utf8)
        func error(_ status: Int, _ data: Data = Data(), rules: CodeHostHTTPClient.RejectionRules = .standard) -> Error? {
            CodeHostHTTPClient.pullRequestWriteError(for: response(status), data: data, rules: rules, now: now)
        }
        XCTAssertNil(error(200))
        XCTAssertNil(error(204))
        for status in [400, 405, 406, 409, 422] {
            XCTAssertEqual(error(status, message) as? CodePullRequestWriteError, .actionRejected(hostMessage: "Pull Request is not mergeable"), "\(status)")
        }
        XCTAssertEqual(error(422) as? CodePullRequestWriteError, .actionRejected(hostMessage: nil))
        XCTAssertEqual(error(409, rules: .init(conflictIsHeadChange: true)) as? CodePullRequestWriteError, .headChanged)
        XCTAssertEqual(error(401) as? CodeHostError, .invalidToken)
        XCTAssertEqual(error(401, message, rules: .init(unauthorizedIsRejection: true)) as? CodePullRequestWriteError,
                       .actionRejected(hostMessage: "Pull Request is not mergeable"))
        XCTAssertEqual(error(403) as? CodeHostError, .missingScope)
        XCTAssertEqual(error(404) as? CodeHostError, .notFound)
        XCTAssertEqual(error(500) as? CodeHostError, .server(statusCode: 500))
        XCTAssertEqual(CodePullRequestWriteError.headChanged.category, "head_changed")
    }

    func testHostMessagesAreReadFromEachHostsShape() {
        func message(_ json: String) -> String? { CodeHostHTTPClient.hostMessage(in: Data(json.utf8)) }
        XCTAssertEqual(message(#"{"message":"Validation Failed","errors":[{"message":"Can not approve your own pull request"}]}"#),
                       "Validation Failed Can not approve your own pull request")
        XCTAssertEqual(message(#"{"message":["Branch cannot be merged"]}"#), "Branch cannot be merged")
        XCTAssertEqual(message(#"{"message":{"note":["can't be blank"]}}"#), "note can't be blank")
        XCTAssertEqual(message(#"{"error":"insufficient_scope"}"#), "insufficient_scope")
        XCTAssertEqual(message(#"{"$id":"1","message":"TF401192: The source branch was updated.\nReload.","typeKey":"X"}"#),
                       "TF401192: The source branch was updated. Reload.")
        XCTAssertNil(message("not json"))
        XCTAssertNil(message(#"{"other":1}"#))
        XCTAssertEqual(message("{\"message\":\"\(String(repeating: "a", count: 500))\"}")?.count, CodePullRequestReviewLimits.hostMessageLength)
    }
}
