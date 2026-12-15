import Foundation

// Pull request reviews, phase 4 (plan `pull-request-reviews.md`, Review
// board): the review sheet's state and the conversation's general comment,
// both parts of `CodePullRequestReviewUiState`.

/// Which write a read-only token sheet belongs to: each has its own "This
/// token only reads" flow, presented by its own screen (the composer sheet,
/// the review sheet, the pull request detail), so two screens of the same
/// navigation stack never present the same sheet.
enum CodeReviewWrite: Equatable, Sendable {
    /// A line comment or a reply sent at once (the composer sheet).
    case comment
    /// The review: verdict, summary and pending comments (the review sheet).
    case review
    /// A comment on the pull request itself (the conversation's composer).
    case generalComment
}

/// The review sheet (Review board): who presents it, the verdict picked,
/// the call in flight, its failure or its result.
struct CodeReviewSubmitState: Equatable {
    /// The screen presenting the sheet: the detail, the files and the diffs
    /// sit in one navigation stack, so only the screen that opened it
    /// presents it. `nil`: closed.
    var presenterId: UUID?
    var verdict: CodeReviewSubmissionVerdict = .comment
    var isSubmitting = false
    /// A refusal or a failure, in the sheet's alert (the sheet stays open,
    /// nothing is lost).
    var errorMessage: String?
    /// The head moved since the pull request was read: the alert offers
    /// Reload.
    var offersReload = false
    /// "This token only reads", over the review sheet.
    var tokenFlow = CodeReadOnlyTokenFlow()
    /// The review was sent: the sheet shows it.
    var result: CodeReviewSubmitResult?

    var isPresented: Bool { presenterId != nil }
}

/// A review the host took: what the sheet's success state says ("You
/// approved the pull request with 2 comments.").
struct CodeReviewSubmitResult: Equatable {
    let verdict: CodeReviewSubmissionVerdict
    let commentCount: Int
    let host: CodeHostKind
}

/// The conversation's composer ("Comment on the pull request"): the text
/// stays in the field until the comment is sent.
struct CodeGeneralCommentState: Equatable {
    var isSending = false
    /// A refusal or a failure, in the detail's alert.
    var errorMessage: String?
    /// "This token only reads", over the detail.
    var tokenFlow = CodeReadOnlyTokenFlow()
}

extension CodeReviewSubmissionVerdict {

    /// The verdicts in the sheet's order (GitHub, GitLab).
    static let sheetOrder: [CodeReviewSubmissionVerdict] = [.comment, .approve, .requestChanges]

    /// The verdicts `host` takes, in the sheet's order: Azure DevOps adds
    /// its other votes (prototype `PullRequestDetail.dc.html`: Approve,
    /// Approve with Suggestions, Wait for Author, Reject), Comment kept to
    /// send line comments without a vote.
    static func sheetOrder(for host: CodeHostKind) -> [CodeReviewSubmissionVerdict] {
        host == .azureDevOps ? [.comment, .approve, .approveWithSuggestions, .waitForAuthor, .requestChanges] : sheetOrder
    }

    /// The Azure DevOps vote (`nil`: no vote, Comment).
    var azureVote: Int? {
        switch self {
        case .comment:                return nil
        case .approve:                return 10
        case .approveWithSuggestions: return 5
        case .waitForAuthor:          return -5
        case .requestChanges:         return -10
        }
    }

    /// The reviewer state it leaves.
    var resultingVerdict: CodeReviewVerdict {
        switch self {
        case .comment:                return .commented
        case .approve:                return .approved
        case .approveWithSuggestions: return .approvedWithSuggestions
        case .waitForAuthor:          return .waitingForAuthor
        case .requestChanges:         return .changesRequested
        }
    }

    /// The analytics `verdict` value (`comment`, `approve`,
    /// `request_changes`).
    var analyticsValue: String {
        switch self {
        case .comment:        return "comment"
        case .approve:        return "approve"
        case .requestChanges: return "request_changes"
        case .approveWithSuggestions: return "approve_with_suggestions"
        case .waitForAuthor:  return "wait_for_author"
        }
    }
}
