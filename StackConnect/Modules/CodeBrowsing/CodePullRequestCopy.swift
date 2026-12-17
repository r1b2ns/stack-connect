import SwiftUI

/// The user-facing strings of pull request reviews (plan
/// `pull-request-reviews.md`, phase 2): the pull request list's filters and
/// review states, and the pull request detail. Keyed (`code.pr.*`) so short
/// words ("Open", "Mine") never collide with the same English text elsewhere
/// in the catalog.
enum CodePullRequestCopy {

    // MARK: List filters

    static func filterTitle(_ filter: CodePullRequestFilter) -> String {
        switch filter {
        case .all:
            return String(localized: "code.pr.filter.all", defaultValue: "All",
                          comment: "Pull requests filter chip: every open pull / merge request.")
        case .toReview:
            return String(localized: "code.pr.filter.toReview", defaultValue: "To Review",
                          comment: "Pull requests filter chip: the ones the user was asked to review and hasn't reviewed yet. A count may follow (“To Review · 2”).")
        case .mine:
            return String(localized: "code.pr.filter.mine", defaultValue: "Mine",
                          comment: "Pull requests filter chip: the ones the user opened.")
        case .closed:
            return String(localized: "code.pr.filter.closed", defaultValue: "Closed",
                          comment: "Pull requests filter chip: the pull / merge requests merged or closed lately.")
        }
    }

    /// "To Review · 2"; the title alone without a count.
    static func filterTitle(_ filter: CodePullRequestFilter, count: Int?) -> String {
        guard let count else { return filterTitle(filter) }
        return "\(filterTitle(filter)) · \(count)"
    }

    /// What the list shows when nothing matches `filter`.
    static func empty(_ filter: CodePullRequestFilter) -> String {
        switch filter {
        case .all:
            return CodeBrowsingCopy.nothingOpen
        case .toReview:
            return String(localized: "code.pr.empty.toReview", defaultValue: "Nothing is waiting for your review.",
                          comment: "Pull requests, To Review filter: no open pull / merge request asks for the user's review.")
        case .mine:
            return String(localized: "code.pr.empty.mine", defaultValue: "You have nothing open here.",
                          comment: "Pull requests, Mine filter: the user has no open pull / merge request in this repository.")
        case .closed:
            return String(localized: "code.pr.empty.closed", defaultValue: "Nothing merged or closed recently.",
                          comment: "Pull requests, Closed filter: no pull / merge request was merged or closed lately.")
        }
    }

    static let toReviewFooter = String(localized: "code.pr.footer.toReview",
                                       defaultValue: "To Review lists the ones you were asked to review and haven't reviewed yet.",
                                       comment: "Pull requests: footer under the list while the To Review filter is selected.")

    // MARK: Review state (list rows)

    /// The badge of a row's review state, with its colour.
    static func reviewState(_ state: CodePullRequestReviewSummary.State) -> (title: String, color: Color) {
        switch state {
        case .reviewPending:
            return (String(localized: "code.pr.review.pending", defaultValue: "Your Review Pending",
                           comment: "Pull requests row badge: the user is asked to review it and hasn't yet."), .blue)
        case .changesRequested:
            return (String(localized: "code.pr.review.changesRequested", defaultValue: "Changes Requested",
                           comment: "Pull requests row badge: a reviewer asked for changes."), .red)
        case .approved(let count):
            return (String(localized: "code.pr.review.approvedCount", defaultValue: "Approved · \(count)",
                           comment: "Pull requests row badge: approved; the placeholder is how many reviewers approved it, e.g. 2."), .green)
        case .conflicts:
            return (String(localized: "code.pr.review.conflicts", defaultValue: "Conflicts",
                           comment: "Pull requests row badge: the branch conflicts with its target."), .orange)
        case .waiting:
            return (String(localized: "code.pr.review.waiting", defaultValue: "Waiting for Review",
                           comment: "Pull requests row badge: nobody reviewed it yet."), Color(.systemGray))
        }
    }

    // MARK: Detail

    static func state(_ state: CodePullRequestState) -> (title: String, color: Color) {
        switch state {
        case .open:
            return (String(localized: "code.pr.state.open", defaultValue: "Open",
                           comment: "Pull request detail badge: the pull / merge request is open."), .green)
        case .draft:
            return (String(localized: "code.pr.state.draft", defaultValue: "Draft",
                           comment: "Pull request detail badge: the pull / merge request is a draft."), Color(.systemGray))
        case .merged:
            return (String(localized: "code.pr.state.merged", defaultValue: "Merged",
                           comment: "Pull request detail badge: the pull / merge request was merged."), .purple)
        case .closed:
            return (String(localized: "code.pr.state.closed", defaultValue: "Closed",
                           comment: "Pull request detail badge: the pull / merge request was closed without merging."), .red)
        }
    }

    static func tabTitle(_ tab: CodePullRequestDetailTab, count: Int? = nil) -> String {
        let title: String
        switch tab {
        case .overview:
            title = String(localized: "code.pr.tab.overview", defaultValue: "Overview",
                           comment: "Pull request detail segment: files, checks, reviewers and description.")
        case .conversation:
            title = String(localized: "code.pr.tab.conversation", defaultValue: "Conversation",
                           comment: "Pull request detail segment: the comments and reviews. A count may follow (“Conversation · 3”).")
        }
        guard let count else { return title }
        return "\(title) · \(count)"
    }

    /// VoiceOver for the `source → target` chips.
    static func branches(source: String, target: String) -> String {
        String(localized: "code.pr.branches.accessibility", defaultValue: "From \(source) into \(target)",
               comment: "Pull request detail, VoiceOver: the source and target branches. Arguments: branch names, e.g. feature/tags and main.")
    }

    static let filesChanged = String(localized: "code.pr.filesChanged", defaultValue: "Files Changed",
                                     comment: "Pull request detail: row with the changed files (a count may follow: “Files Changed · 4”).")

    /// "Files Changed · 4"; the title alone when the host doesn't say.
    static func filesChanged(count: Int?) -> String {
        guard let count else { return filesChanged }
        return "\(filesChanged) · \(count)"
    }

    // MARK: Checks

    /// "Checks: 1 of 3 failed", "Checks: 2 of 3 running", "All checks
    /// passed", else "Checks: <status>".
    static func checksTitle(_ checks: CodeCommitChecks) -> String {
        let runs = checks.runs
        guard !runs.isEmpty else { return "\(CodeBrowsingCopy.checks): \(checks.status.title)" }
        let total = runs.count
        let failed = runs.filter { $0.status == .failed }.count
        if failed > 0 {
            return String(localized: "code.pr.checks.failed", defaultValue: "Checks: \(failed) of \(total) failed",
                          comment: "Pull request detail, checks card title: how many CI runs failed. Arguments: failed count, total count, e.g. 1 and 3.")
        }
        let live = runs.filter(\.isLive).count
        if live > 0 {
            return String(localized: "code.pr.checks.running", defaultValue: "Checks: \(live) of \(total) running",
                          comment: "Pull request detail, checks card title: how many CI runs are still queued or running. Arguments: running count, total count, e.g. 2 and 3.")
        }
        if runs.allSatisfy({ $0.status == .succeeded }) {
            return String(localized: "code.pr.checks.passed", defaultValue: "All checks passed",
                          comment: "Pull request detail, checks card title: every CI run succeeded.")
        }
        return "\(CodeBrowsingCopy.checks): \(checks.status.title)"
    }

    // MARK: Reviewers

    static let reviewers = String(localized: "code.pr.reviewers", defaultValue: "Reviewers",
                                  comment: "Pull request detail: section with who reviews the pull request and their verdicts.")
    static let noReviewers = String(localized: "code.pr.reviewers.none", defaultValue: "No reviewers yet.",
                                    comment: "Pull request detail: nobody is asked to review the pull request.")
    static let you = String(localized: "code.pr.reviewer.you", defaultValue: "You",
                            comment: "Pull request detail: the user in the reviewers list.")
    static let required = String(localized: "code.pr.reviewer.required", defaultValue: "Required",
                                 comment: "Pull request detail: under a reviewer whose approval is required (Azure DevOps).")
    static let team = String(localized: "code.pr.reviewer.team", defaultValue: "Team",
                             comment: "Pull request detail: under a reviewer that is a team or a group.")

    /// A reviewer's verdict as a badge, in the host's words: Azure DevOps
    /// calls the −10 vote "Rejected" (the review sheet's Reject), the
    /// others "Changes Requested".
    static func verdict(_ verdict: CodeReviewVerdict, host: CodeHostKind) -> (title: String, color: Color) {
        switch verdict {
        case .changesRequested where host == .azureDevOps:
            return (String(localized: "code.pr.verdict.rejected", defaultValue: "Rejected",
                           comment: "Pull request reviewer / review badge, Azure DevOps: the reviewer voted Reject (−10). The pull request stays open."), .red)
        case .approved:
            return (String(localized: "code.pr.verdict.approved", defaultValue: "Approved",
                           comment: "Pull request reviewer / review badge: approved."), .green)
        case .approvedWithSuggestions:
            return (String(localized: "code.pr.verdict.approvedWithSuggestions", defaultValue: "Approved with Suggestions",
                           comment: "Pull request reviewer badge (Azure DevOps vote 5): approved with suggestions."), .green)
        case .changesRequested:
            return (String(localized: "code.pr.verdict.changesRequested", defaultValue: "Changes Requested",
                           comment: "Pull request reviewer / review badge: asked for changes."), .red)
        case .waitingForAuthor:
            return (String(localized: "code.pr.verdict.waitingForAuthor", defaultValue: "Waiting for Author",
                           comment: "Pull request reviewer badge (Azure DevOps vote -5): waits for the author."), .orange)
        case .commented:
            return (String(localized: "code.pr.verdict.commented", defaultValue: "Commented",
                           comment: "Pull request reviewer / review badge: reviewed with comments, no verdict."), Color(.systemGray))
        case .pending:
            return (String(localized: "code.pr.verdict.pending", defaultValue: "Pending",
                           comment: "Pull request reviewer badge: asked to review, hasn't yet."), .blue)
        }
    }

    /// A review without a summary, in the conversation: its verdict as a
    /// sentence with a symbol ("Requested changes"; Azure DevOps
    /// "Rejected", as its vote is named).
    static func verdictLine(_ verdict: CodeReviewVerdict, host: CodeHostKind) -> (text: String, systemImage: String, color: Color) {
        switch verdict {
        case .changesRequested where host == .azureDevOps:
            return (String(localized: "code.pr.verdictLine.rejected", defaultValue: "Rejected",
                           comment: "Pull request conversation, Azure DevOps: a Reject vote (−10) with no comment. The pull request stays open."),
                    "exclamationmark.circle.fill", .red)
        case .approved:
            return (String(localized: "code.pr.verdictLine.approved", defaultValue: "Approved these changes",
                           comment: "Pull request conversation: a review sent with Approve and no comment."), "checkmark.circle.fill", .green)
        case .approvedWithSuggestions:
            return (String(localized: "code.pr.verdictLine.approvedWithSuggestions", defaultValue: "Approved with suggestions",
                           comment: "Pull request conversation, Azure DevOps: a vote “approved with suggestions” with no comment."),
                    "checkmark.circle.fill", .green)
        case .changesRequested:
            return (String(localized: "code.pr.verdictLine.changesRequested", defaultValue: "Requested changes",
                           comment: "Pull request conversation: a review sent with Request Changes and no comment (GitHub, GitLab)."),
                    "exclamationmark.circle.fill", .red)
        case .waitingForAuthor:
            return (String(localized: "code.pr.verdictLine.waitingForAuthor", defaultValue: "Waiting for the author",
                           comment: "Pull request conversation, Azure DevOps: a vote “waiting for author” with no comment."),
                    "clock.fill", .orange)
        case .commented, .pending:
            return (String(localized: "code.pr.verdictLine.commented", defaultValue: "Reviewed",
                           comment: "Pull request conversation: a review sent without a verdict and with no comment."),
                    "text.bubble.fill", .blue)
        }
    }

    // MARK: Description and conversation

    static let description = String(localized: "code.pr.description", defaultValue: "Description",
                                    comment: "Pull request detail: section with the pull request's description.")
    static let noDescription = String(localized: "code.pr.description.empty", defaultValue: "No description.",
                                      comment: "Pull request detail: the pull request has no description.")
    static let noComments = String(localized: "code.pr.conversation.empty", defaultValue: "No comments yet.",
                                   comment: "Pull request detail, Conversation: nobody commented on the pull request.")
    static let outdated = String(localized: "code.pr.conversation.outdated", defaultValue: "Outdated",
                                 comment: "Pull request detail, Conversation: badge of a line comment whose line changed since.")
    static let resolved = String(localized: "code.pr.conversation.resolved", defaultValue: "Resolved",
                                 comment: "Pull request detail, Conversation: badge of a resolved thread.")
    static let newSinceLastVisit = String(localized: "today.prComments.newSinceLastVisit", defaultValue: "New Since Your Last Visit",
                                          comment: "PR comments screen: section of the comments written after the user last opened this screen.")
    static var someone: String { TodayCopy.someone }

    /// "CodeTagsView.swift · line 42".
    static func location(file: String, line: Int?) -> String {
        guard let line else { return file }
        return String(localized: "code.pr.conversation.line", defaultValue: "\(file) · line \(line)",
                      comment: "Pull request detail, Conversation: where a line comment sits. Arguments: a file name and a line number, e.g. CodeTagsView.swift and 42.")
    }
}
