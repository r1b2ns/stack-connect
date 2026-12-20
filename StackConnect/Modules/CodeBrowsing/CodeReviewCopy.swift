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

    // MARK: Review sheet

    /// "Review · #48".
    static func sheetTitle(_ reference: String) -> String {
        String(localized: "code.review.sheet.title", defaultValue: "Review · \(reference)",
               comment: "Pull request review sheet: title. The placeholder is the pull request's reference, e.g. #48 or !48.")
    }

    /// "Pending Comments · 2".
    static func pendingHeader(_ count: Int) -> String {
        String(localized: "code.review.sheet.pendingHeader", defaultValue: "Pending Comments · \(count)",
               comment: "Pull request review sheet: header of the comments kept on this device, sent with the review. The placeholder is their count.")
    }

    static let noPending = String(localized: "code.review.sheet.noPending",
                                  defaultValue: "No pending comments. Tap a line in Files Changed to add one.",
                                  comment: "Pull request review sheet: no line comment is pending. Files Changed is the pull request's changed files screen.")
    static let summaryHeader = String(localized: "code.review.sheet.summary", defaultValue: "Summary (Optional)",
                                      comment: "Pull request review sheet: header of the review's general comment.")
    /// The summary's placeholder, in the host's term (GitLab: merge
    /// request).
    static func summaryPlaceholder(_ host: CodeHostKind) -> String {
        if host == .gitlab {
            return String(localized: "code.review.sheet.summaryPlaceholder.gitlab", defaultValue: "Leave a general comment on the merge request",
                          comment: "Pull request review sheet, GitLab: placeholder of the review's general comment.")
        }
        return String(localized: "code.review.sheet.summaryPlaceholder", defaultValue: "Leave a general comment on the pull request",
                      comment: "Pull request review sheet: placeholder of the review's general comment.")
    }
    static let verdictHeader = String(localized: "code.review.sheet.verdict", defaultValue: "Verdict",
                                      comment: "Pull request review sheet: header of the choice Comment / Approve / Request Changes.")

    /// "CodeTagsView.swift · Line 40".
    static func pendingLocation(_ position: CodeReviewLinePosition) -> String {
        let file = (position.path as NSString).lastPathComponent
        guard let line = position.line else { return file }
        return String(localized: "code.review.sheet.location", defaultValue: "\(file) · Line \(line)",
                      comment: "Pull request review sheet: where a pending comment sits. Arguments: a file name, a line number.")
    }

    /// The verdict's name: Comment, Approve, Request Changes (Azure DevOps:
    /// Reject, its vote −10).
    static func verdictTitle(_ verdict: CodeReviewSubmissionVerdict, host: CodeHostKind) -> String {
        switch verdict {
        case .comment:
            return String(localized: "code.review.verdict.comment", defaultValue: "Comment",
                          comment: "Pull request review sheet: verdict sending the comments without approving or asking for changes.")
        case .approve:
            return String(localized: "code.review.verdict.approve", defaultValue: "Approve",
                          comment: "Pull request review sheet: verdict approving the pull request.")
        case .requestChanges:
            if host == .azureDevOps {
                return String(localized: "code.review.verdict.reject", defaultValue: "Reject",
                              comment: "Pull request review sheet, Azure DevOps: verdict voting Reject (−10). The pull request stays open; it is not closed.")
            }
            return String(localized: "code.review.verdict.requestChanges", defaultValue: "Request Changes",
                          comment: "Pull request review sheet: verdict asking the author for changes. The pull request stays open.")
        case .approveWithSuggestions:
            return String(localized: "code.review.verdict.approveWithSuggestions", defaultValue: "Approve with Suggestions",
                          comment: "Pull request review sheet, Azure DevOps: verdict voting Approve with suggestions (5).")
        case .waitForAuthor:
            return String(localized: "code.review.verdict.waitForAuthor", defaultValue: "Wait for Author",
                          comment: "Pull request review sheet, Azure DevOps: verdict voting Wait for author (−5). The pull request stays open.")
        }
    }

    /// The help line under a verdict; on your own pull request, why it's
    /// off.
    static func verdictHelp(_ verdict: CodeReviewSubmissionVerdict, host: CodeHostKind, isAvailable: Bool) -> String {
        switch verdict {
        case .comment:
            return String(localized: "code.review.verdict.comment.help", defaultValue: "Sends your comments without a verdict.",
                          comment: "Pull request review sheet: help under the Comment verdict.")
        case .approve:
            if !isAvailable {
                if host == .gitlab {
                    return String(localized: "code.review.verdict.approve.own.gitlab", defaultValue: "You can't approve your own merge request.",
                                  comment: "Pull request review sheet, GitLab: why Approve is off on a merge request the user opened.")
                }
                return String(localized: "code.review.verdict.approve.own", defaultValue: "You can't approve your own pull request.",
                              comment: "Pull request review sheet: why Approve is off on a pull request the user opened.")
            }
            return String(localized: "code.review.verdict.approve.help", defaultValue: "Your comments are sent with the approval.",
                          comment: "Pull request review sheet: help under the Approve verdict.")
        case .requestChanges:
            if !isAvailable {
                if host == .azureDevOps {
                    return String(localized: "code.review.verdict.reject.own", defaultValue: "You can't reject your own pull request.",
                                  comment: "Pull request review sheet, Azure DevOps: why Reject is off on a pull request the user opened.")
                }
                if host == .gitlab {
                    return String(localized: "code.review.verdict.requestChanges.own.gitlab", defaultValue: "You can't request changes on your own merge request.",
                                  comment: "Pull request review sheet, GitLab: why Request Changes is off on a merge request the user opened.")
                }
                return String(localized: "code.review.verdict.requestChanges.own", defaultValue: "You can't request changes on your own pull request.",
                              comment: "Pull request review sheet: why Request Changes is off on a pull request the user opened.")
            }
            if host == .gitlab {
                return String(localized: "code.review.verdict.requestChanges.help.gitlab", defaultValue: "The merge request stays open until the author responds.",
                              comment: "Pull request review sheet, GitLab: help under the Request Changes verdict.")
            }
            return String(localized: "code.review.verdict.requestChanges.help", defaultValue: "The pull request stays open until the author responds.",
                          comment: "Pull request review sheet: help under the Request Changes (Azure DevOps: Reject) verdict.")
        case .approveWithSuggestions:
            if !isAvailable {
                return String(localized: "code.review.verdict.approve.own", defaultValue: "You can't approve your own pull request.",
                              comment: "Pull request review sheet: why Approve is off on a pull request the user opened.")
            }
            return String(localized: "code.review.verdict.approveWithSuggestions.help", defaultValue: "Approves, and your comments ask for small changes.",
                          comment: "Pull request review sheet, Azure DevOps: help under the Approve with Suggestions verdict.")
        case .waitForAuthor:
            if !isAvailable {
                return String(localized: "code.review.verdict.waitForAuthor.own", defaultValue: "You can't vote Wait for Author on your own pull request.",
                              comment: "Pull request review sheet, Azure DevOps: why Wait for Author is off on a pull request the user opened.")
            }
            return String(localized: "code.review.verdict.waitForAuthor.help", defaultValue: "Holds the completion until the author responds.",
                          comment: "Pull request review sheet, Azure DevOps: help under the Wait for Author verdict. Completion is Azure DevOps' merge.")
        }
    }

    /// What the host does with the verdict, under the choice: GitLab can't
    /// set Request changes through its API; Azure DevOps turns it into a
    /// vote. `nil`: nothing to say.
    static func hostNote(_ host: CodeHostKind, verdict: CodeReviewSubmissionVerdict) -> String? {
        switch host {
        case .github:
            return nil
        case .gitlab:
            guard verdict == .requestChanges else { return nil }
            return String(localized: "code.review.note.gitlab",
                          defaultValue: "GitLab can't mark Request Changes through its API: the app removes your approval, if any, and sends the summary saying you requested changes.",
                          comment: "Pull request review sheet, GitLab: what Request Changes does there. Request Changes is the verdict's name in the app.")
        case .azureDevOps:
            return String(localized: "code.review.note.azure.votes",
                          defaultValue: "On Azure DevOps your verdict becomes your vote on the pull request: Approve (10), Approve with Suggestions (5), Wait for Author (−5), Reject (−10). Comment doesn't change your vote.",
                          comment: "Pull request review sheet, Azure DevOps: how the verdict maps to the vote. Approve, Approve with Suggestions, Wait for Author, Reject and Comment are the verdicts' names in the app; 10, 5, −5 and −10 are Azure DevOps vote values.")
        }
    }

    /// Submit's title: "Send Comments", "Approve", "Request Changes" /
    /// "Reject".
    static func submitTitle(_ verdict: CodeReviewSubmissionVerdict, host: CodeHostKind) -> String {
        guard verdict == .comment else { return verdictTitle(verdict, host: host) }
        return String(localized: "code.review.submit.comment", defaultValue: "Send Comments",
                      comment: "Pull request review sheet: Submit with the Comment verdict.")
    }

    static let sentTitle = String(localized: "code.review.sent.title", defaultValue: "Review Sent",
                                  comment: "Pull request review sheet: title once the review was sent.")

    /// "You approved the pull request with 2 comments."
    static func sentMessage(_ result: CodeReviewSubmitResult) -> String {
        let count = result.commentCount
        switch result.verdict {
        case .comment:
            if count == 0 {
                return String(localized: "code.review.sent.comment.none", defaultValue: "Your comment was sent.",
                              comment: "Pull request review sheet: the review with only a summary (no verdict) was sent.")
            }
            return String(localized: "code.review.sent.comment", defaultValue: "\(count) comments sent.",
                          comment: "Pull request review sheet: the review's line comments were sent without a verdict. The placeholder is their count.")
        case .approve:
            if result.host == .gitlab {
                if count == 0 {
                    return String(localized: "code.review.sent.approve.none.gitlab", defaultValue: "You approved the merge request.",
                                  comment: "Pull request review sheet, GitLab: the approval was sent.")
                }
                return String(localized: "code.review.sent.approve.gitlab", defaultValue: "You approved the merge request with \(count) comments.",
                              comment: "Pull request review sheet, GitLab: the approval was sent with line comments. The placeholder is their count.")
            }
            if count == 0 {
                return String(localized: "code.review.sent.approve.none", defaultValue: "You approved the pull request.",
                              comment: "Pull request review sheet: the approval was sent.")
            }
            return String(localized: "code.review.sent.approve", defaultValue: "You approved the pull request with \(count) comments.",
                          comment: "Pull request review sheet: the approval was sent with line comments. The placeholder is their count.")
        case .requestChanges:
            if result.host == .azureDevOps {
                if count == 0 {
                    return String(localized: "code.review.sent.reject.none", defaultValue: "You rejected the pull request.",
                                  comment: "Pull request review sheet, Azure DevOps: the Reject vote was sent. The pull request stays open.")
                }
                return String(localized: "code.review.sent.reject", defaultValue: "You rejected the pull request with \(count) comments.",
                              comment: "Pull request review sheet, Azure DevOps: the Reject vote was sent with line comments. The placeholder is their count.")
            }
            if count == 0 {
                return String(localized: "code.review.sent.requestChanges.none", defaultValue: "You requested changes.",
                              comment: "Pull request review sheet: the change request was sent.")
            }
            return String(localized: "code.review.sent.requestChanges", defaultValue: "You requested changes with \(count) comments.",
                          comment: "Pull request review sheet: the change request was sent with line comments. The placeholder is their count.")
        case .approveWithSuggestions:
            return String(localized: "code.review.sent.approveWithSuggestions", defaultValue: "You approved the pull request with suggestions.",
                          comment: "Pull request review sheet, Azure DevOps: the Approve with Suggestions vote was sent.")
        case .waitForAuthor:
            return String(localized: "code.review.sent.waitForAuthor", defaultValue: "You voted Wait for Author.",
                          comment: "Pull request review sheet, Azure DevOps: the Wait for Author vote was sent. The pull request stays open.")
        }
    }

    static let done = String(localized: "Done")
    static let reload = String(localized: "code.review.reload", defaultValue: "Reload",
                               comment: "Pull request reviews: alert button reading the pull request again after new commits were pushed.")
    static let reviewNotSent = String(localized: "code.review.readOnly.notSent",
                                      defaultValue: "Your review wasn't sent; pending comments are kept.",
                                      comment: "Pull request review sheet, read-only token sheet: nothing was lost.")

    // MARK: General comment

    /// The conversation composer's placeholder, in the host's term.
    static func generalCommentPlaceholder(_ host: CodeHostKind) -> String {
        if host == .gitlab {
            return String(localized: "code.review.general.placeholder.gitlab", defaultValue: "Comment on the merge request",
                          comment: "Merge request detail (GitLab), Conversation: placeholder of the field sending a comment on the merge request itself.")
        }
        return String(localized: "code.review.general.placeholder", defaultValue: "Comment on the pull request",
                      comment: "Pull request detail, Conversation: placeholder of the field sending a comment on the pull request itself.")
    }
    static let send = String(localized: "Send")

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
        case .bypassUnsupported, .mergeStillProcessing, .mergeQueued:
            // Merges only: `CodeMergeCopy.message(for:host:)` explains them.
            return rejected(host)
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
