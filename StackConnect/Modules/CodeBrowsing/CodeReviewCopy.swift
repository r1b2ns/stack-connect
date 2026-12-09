import SwiftUI

/// Pull request reviews' strings for the changed files, the diff's line
/// comments, the composer and the writes (keys `code.review.*`). Phase 4
/// (review sheet) reuses the write errors and the read-only sheet's copy.
enum CodeReviewCopy {

    // MARK: Files

    /// "1 of 4 viewed".
    static func viewedCount(_ viewed: Int, of total: Int) -> String {
        String(localized: "code.review.files.viewedCount", defaultValue: "\(viewed) of \(total) viewed",
               comment: "Pull request files: how many changed files were marked viewed. Arguments: viewed count, total count, e.g. 1 and 4.")
    }

    static let noFiles = String(localized: "code.review.files.empty", defaultValue: "No changed files.",
                                comment: "Pull request files: the pull request changes no file.")
    static let viewed = String(localized: "code.review.viewed", defaultValue: "Viewed",
                               comment: "Pull request files and diff: toggle (and its state) marking a changed file as reviewed, kept on this device.")
    static let markViewed = String(localized: "code.review.markViewed", defaultValue: "Mark as Viewed",
                                   comment: "Pull request files: swipe action marking a changed file as reviewed.")
    static let markNotViewed = String(localized: "code.review.markNotViewed", defaultValue: "Mark as Not Viewed",
                                      comment: "Pull request files: swipe action removing a changed file's viewed mark.")

    /// "3 comments" (VoiceOver and the file row's count).
    static func comments(_ count: Int) -> String {
        String(localized: "code.review.files.comments", defaultValue: "\(count) comments",
               comment: "Pull request files, VoiceOver: how many comment threads sit on a changed file. The placeholder is the count.")
    }

    // MARK: Diff

    static let tapLineHint = String(localized: "code.review.tapLineHint", defaultValue: "Tap a line to comment.",
                                    comment: "Pull request diff: hint under the toggles, every code line takes a comment.")
    static let outsideDiff = String(localized: "code.review.outsideDiff", defaultValue: "Comments Outside the Diff",
                                    comment: "Pull request diff: header of the comments whose line isn't shown (outdated, or outside the changed lines).")
    static let pending = String(localized: "code.review.pending", defaultValue: "Pending",
                                comment: "Pull request diff: badge of a comment kept on this device until the review is sent.")
    static let reply = String(localized: "code.review.reply", defaultValue: "Reply",
                              comment: "Pull request diff: button answering a comment thread (sent at once).")
    static let edit = String(localized: "Edit")
    static let delete = String(localized: "Delete")
    static let moreActions = String(localized: "code.review.pending.actions", defaultValue: "Pending Comment Actions",
                                    comment: "Pull request diff, VoiceOver: menu with Edit and Delete for a pending comment.")

    /// "Added, line 43: …. Comment": a code line as a button.
    static func lineButton(_ line: String) -> String {
        String(localized: "code.review.line.comment", defaultValue: "\(line). Comment",
               comment: "Pull request diff, VoiceOver: a code line is a button that opens the comment composer. The placeholder is the line as read by VoiceOver, e.g. “Added, line 43: let selection”.")
    }

    // MARK: Pending bar

    /// "2 pending comments".
    static func pendingComments(_ count: Int) -> String {
        String(localized: "code.review.pendingCount", defaultValue: "\(count) pending comments",
               comment: "Pull request files and diff: bottom bar, comments kept on this device until the review is sent. The placeholder is the count.")
    }

    static let reviewButton = String(localized: "code.review.reviewButton", defaultValue: "Review",
                                     comment: "Pull request: button opening the review (summary, verdict and pending comments).")

    // MARK: Composer

    static let commentTitle = String(localized: "code.review.composer.title", defaultValue: "Comment",
                                     comment: "Pull request comment composer: title when commenting on a diff line.")
    static let editTitle = String(localized: "code.review.composer.editTitle", defaultValue: "Edit Comment",
                                  comment: "Pull request comment composer: title when editing a pending comment.")
    static let replyTitle = String(localized: "code.review.composer.replyTitle", defaultValue: "Reply",
                                   comment: "Pull request comment composer: title when replying to a comment thread.")
    static let field = String(localized: "code.review.composer.field", defaultValue: "Comment",
                              comment: "Pull request comment composer: header of the text editor.")

    /// "Line 42".
    static func line(_ number: Int) -> String {
        String(localized: "code.review.composer.line", defaultValue: "Line \(number)",
               comment: "Pull request comment composer: the commented line. The placeholder is its number.")
    }

    /// "Reply to marina-k".
    static func replyTo(_ author: String) -> String {
        String(localized: "code.review.composer.replyTo", defaultValue: "Reply to \(author)",
               comment: "Pull request comment composer: whose thread is answered. The placeholder is a user name.")
    }

    static let addToReview = String(localized: "code.review.addToReview", defaultValue: "Add to Review",
                                    comment: "Pull request comment composer: keeps the comment pending on this device, sent with the review.")
    static let sendNow = String(localized: "code.review.sendNow", defaultValue: "Send Now, Without a Review",
                                comment: "Pull request comment composer: sends this one comment at once, outside a review.")
    static let sendReply = String(localized: "code.review.sendReply", defaultValue: "Send Reply",
                                  comment: "Pull request comment composer: sends the reply to a thread at once.")
    static let save = String(localized: "Save")
    static let cancel = String(localized: "Cancel")
    static let pendingNote = String(localized: "code.review.composer.note",
                                    defaultValue: "Comments added to the review are only sent when you choose Approve, Comment or Request Changes.",
                                    comment: "Pull request comment composer: note under the buttons. Approve, Comment and Request Changes are the review's verdicts.")
    static let replyNote = String(localized: "code.review.composer.replyNote", defaultValue: "Replies are sent at once.",
                                  comment: "Pull request comment composer: note under the Send Reply button.")

    // MARK: Toasts

    static let commentSent = String(localized: "code.review.toast.sent", defaultValue: "Comment sent",
                                    comment: "Pull request diff: toast after a single comment was sent.")
    static let replySent = String(localized: "code.review.toast.replied", defaultValue: "Reply sent",
                                  comment: "Pull request diff: toast after a reply to a thread was sent.")

    // MARK: Errors

    static let errorTitle = String(localized: "code.review.error.title", defaultValue: "Couldn't Send",
                                   comment: "Pull request reviews: title of the alert when a comment, reply or review couldn't be sent.")

    /// What a refused pull request write says (comments, replies; phase 4:
    /// reviews; phase 5: merges).
    static func message(for error: CodePullRequestWriteError, host: CodeHostKind) -> String {
        let name = host.displayName
        switch error {
        case .ownPullRequest:
            return String(localized: "code.review.error.ownPullRequest",
                          defaultValue: "You can't approve or request changes on your own pull request. You can still comment.",
                          comment: "Pull request reviews: Approve or Request Changes on a pull request the user opened.")
        case .actionRejected(let hostMessage):
            if let hostMessage, !hostMessage.isEmpty {
                return String(localized: "code.review.error.rejectedWithMessage", defaultValue: "\(name) didn't accept this: \(hostMessage)",
                              comment: "Pull request reviews: the host refused a write and said why. Arguments: GitHub, GitLab or Azure DevOps; the host's own message (English).")
            }
            return rejected(host)
        case .headChanged:
            return String(localized: "code.review.error.headChanged",
                          defaultValue: "New commits were pushed since you opened this pull request. Reload it and try again.",
                          comment: "Pull request reviews: the source branch moved since the pull request was read.")
        }
    }

    /// The host refused without saying why.
    static func rejected(_ host: CodeHostKind) -> String {
        String(localized: "code.review.error.rejected", defaultValue: "\(host.displayName) didn't accept this. Reload the pull request and try again.",
               comment: "Pull request reviews: the host refused a write without a reason. The placeholder is GitHub, GitLab or Azure DevOps.")
    }

    // MARK: Read-only sheet

    static func readOnlyMessage(_ host: CodeHostKind) -> String {
        switch host {
        case .github:
            return String(localized: "code.review.readOnly.github", defaultValue: "To comment on, review or merge pull requests, the token needs the Pull requests permission with read and write access (classic tokens: the repo scope). Reading pull requests keeps working without it.",
                          comment: "Pull request reviews, GitHub: why a comment or review needs a new token. Pull requests and repo are GitHub's permission and scope names.")
        case .gitlab:
            return String(localized: "code.review.readOnly.gitlab", defaultValue: "To comment on, review or merge merge requests, the token needs the api scope and the Developer role in this project. Reading merge requests keeps working without it.",
                          comment: "Pull request reviews, GitLab: why a comment or review needs a new token. api is GitLab's scope name; Developer is GitLab's role name.")
        case .azureDevOps:
            return String(localized: "code.review.readOnly.azure", defaultValue: "To comment on, review or complete pull requests, the token needs the Code scope with Read & write. Reading pull requests keeps working without it.",
                          comment: "Pull request reviews, Azure DevOps: why a comment or review needs a new token. Code and Read & write are Azure DevOps' scope names.")
        }
    }

    /// The permission's own name, as the host writes it (not translated).
    static func writePermission(_ host: CodeHostKind) -> String {
        switch host {
        case .github:      return "Pull requests: Read and write"
        case .gitlab:      return "api"
        case .azureDevOps: return "Code: Read & write"
        }
    }
}
