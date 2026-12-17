import SwiftUI

/// The user-facing strings of the Feed (plan `code-repositories-and-feed.md`,
/// phase 6, Feed board): tabs, chips, the Activity sentences, the inbox
/// reasons, headers, footers per host, the swipe actions and toasts, the
/// bell, and the Push screen. Keyed `code.feed.*` / `code.push.*`.
enum CodeFeedCopy {

    // MARK: Screen

    static let title = String(localized: "code.feed.title", defaultValue: "Feed",
                              comment: "Code host account: title of the Feed screen (activity and notifications).")

    static let activityTab = String(localized: "code.feed.tab.activity", defaultValue: "Activity",
                                    comment: "Feed: segment of the events of people and repositories the user follows.")

    /// The inbox segment: Notifications (GitHub), To-Do (GitLab), Pending
    /// (Azure DevOps).
    static func inboxTab(_ host: CodeHostKind) -> String {
        switch host {
        case .github:
            return String(localized: "code.feed.tab.notifications", defaultValue: "Notifications",
                          comment: "Feed, GitHub: segment of the user's GitHub notifications.")
        case .gitlab:
            return String(localized: "code.feed.tab.todo", defaultValue: "To-Do",
                          comment: "Feed, GitLab: segment of the user's GitLab To-Do List (GitLab's own name).")
        case .azureDevOps:
            return String(localized: "code.feed.tab.pending", defaultValue: "Pending",
                          comment: "Feed, Azure DevOps: what waits for the user (pull requests to vote on, their pull requests, work items, failed builds).")
        }
    }

    /// "Notifications · 4"; the name alone without unread items.
    static func inboxTab(_ host: CodeHostKind, unread: Int) -> String {
        unread > 0 ? "\(inboxTab(host)) · \(unread)" : inboxTab(host)
    }

    // MARK: Activity chips

    static func activityFilter(_ filter: CodeFeedActivityFilter, host: CodeHostKind) -> String {
        switch filter {
        case .all:
            return allChip
        case .pullRequests where host == .gitlab:
            return String(localized: "code.feed.filter.mergeRequests", defaultValue: "Merge requests",
                          comment: "Feed, GitLab: Activity chip of merge request events (and pushes).")
        case .pullRequests:
            return String(localized: "code.feed.filter.pullRequests", defaultValue: "Pull requests",
                          comment: "Feed: Activity chip of pull request events (and pushes).")
        case .releases:
            return String(localized: "code.feed.filter.releases", defaultValue: "Releases",
                          comment: "Feed: Activity chip of releases and tags.")
        case .starsAndForks:
            return String(localized: "code.feed.filter.starsAndForks", defaultValue: "Stars and forks",
                          comment: "Feed: Activity chip of stars and forks of the user's repositories.")
        }
    }

    static let allChip = String(localized: "code.feed.filter.all", defaultValue: "All",
                                comment: "Feed: chip showing every item.")

    // MARK: Inbox chips

    static func inboxFilter(_ filter: CodeFeedInboxChip, host: CodeHostKind) -> String {
        switch filter {
        case .unread where host == .gitlab:
            return String(localized: "code.feed.inbox.filter.pendingTodos", defaultValue: "Pending",
                          comment: "Feed, GitLab To-Do: chip of the To-Do items not done yet.")
        case .unread:
            return String(localized: "code.feed.inbox.filter.unread", defaultValue: "Unread",
                          comment: "Feed, GitHub notifications: chip of the unread notifications.")
        case .participating:
            return String(localized: "code.feed.inbox.filter.participating", defaultValue: "Participating",
                          comment: "Feed, GitHub notifications: chip of the threads the user takes part in (review requests, mentions, their own).")
        case .all:
            return allChip
        case .review:
            return String(localized: "code.feed.inbox.filter.review", defaultValue: "Review",
                          comment: "Feed, Azure DevOps Pending: chip of the pull requests waiting for the user's vote.")
        case .myPullRequests:
            return String(localized: "code.feed.inbox.filter.myPullRequests", defaultValue: "My PRs",
                          comment: "Feed, Azure DevOps Pending: chip of the user's own active pull requests.")
        case .workItems:
            return String(localized: "code.feed.inbox.filter.workItems", defaultValue: "Work items",
                          comment: "Feed, Azure DevOps Pending: chip of the work items assigned to the user.")
        case .builds:
            return String(localized: "code.feed.inbox.filter.builds", defaultValue: "Builds",
                          comment: "Feed, Azure DevOps Pending: chip of the user's failed builds.")
        }
    }

    // MARK: Inbox headers and footers

    /// "Unread · 4", "Threads", "To-Do · 3", "To-Do", "Pending · 4".
    static func inboxHeader(_ host: CodeHostKind, chip: CodeFeedInboxChip, unread: Int, shown: Int) -> String {
        switch host {
        case .github:
            if chip == .unread { return "\(inboxFilter(.unread, host: host)) · \(unread)" }
            return String(localized: "code.feed.inbox.header.threads", defaultValue: "Threads",
                          comment: "Feed, GitHub notifications: header of the notifications (participating or all).")
        case .gitlab:
            return chip == .unread ? "\(inboxTab(host)) · \(unread)" : inboxTab(host)
        case .azureDevOps:
            return "\(inboxTab(host)) · \(shown)"
        }
    }

    static func inboxFooter(_ host: CodeHostKind) -> String {
        switch host {
        case .github:
            return String(localized: "code.feed.inbox.footer.github",
                          defaultValue: "Tapping opens the pull request, issue, release or run and marks the thread read on GitHub. Swipe to mark it read or mute the thread.",
                          comment: "Feed, GitHub notifications: footer of the list.")
        case .gitlab:
            return String(localized: "code.feed.inbox.footer.gitlab",
                          defaultValue: "Your GitLab To-Do List. Tapping opens the item and marks it done; marking done needs a token with the api scope.",
                          comment: "Feed, GitLab To-Do: footer of the list. api is GitLab's scope name.")
        case .azureDevOps:
            return String(localized: "code.feed.inbox.footer.azure",
                          defaultValue: "Azure DevOps has no notification inbox: this list gathers pull requests waiting for your vote, your pull requests, work items assigned to you and your failed builds. An item leaves when you act on it.",
                          comment: "Feed, Azure DevOps Pending: footer of the list.")
        }
    }

    static func activityFooter(_ host: CodeHostKind) -> String {
        switch host {
        case .gitlab:
            return String(localized: "code.feed.activity.footer.gitlab",
                          defaultValue: "GitLab has no feed of people you follow: activity comes from the events of your pinned and starred projects.",
                          comment: "Feed, GitLab: footer of the Activity.")
        case .github, .azureDevOps:
            return String(localized: "code.feed.activity.footer.github",
                          defaultValue: "Activity of people you follow and repositories you watch, from the last 90 days. It may lag a few minutes behind GitHub.",
                          comment: "Feed, GitHub: footer of the Activity.")
        }
    }

    static let allCaughtUp = String(localized: "code.feed.inbox.empty", defaultValue: "All caught up.",
                                    comment: "Feed: the inbox has nothing under the selected chip.")

    static let noActivity = String(localized: "code.feed.activity.empty", defaultValue: "No recent activity.",
                                   comment: "Feed: the Activity has no event under the selected chip.")

    static let gitLabNoProjects = String(localized: "code.feed.activity.noProjects.gitlab",
                                         defaultValue: "Pin projects in StackConnect or star them on GitLab to see their activity here.",
                                         comment: "Feed, GitLab: the Activity has no project to read events from.")

    // MARK: Fine-grained token

    static let notificationsUnavailableTitle = String(localized: "code.feed.notificationsUnavailable.title",
                                                      defaultValue: "Notifications unavailable with this token",
                                                      comment: "Feed, GitHub: title of the card shown when the token can't read notifications (fine-grained token).")

    static let notificationsUnavailableMessage = String(localized: "code.feed.notificationsUnavailable.message",
                                                        defaultValue: "GitHub only delivers notifications to classic tokens with the notifications scope.",
                                                        comment: "Feed, GitHub: why notifications are unavailable. notifications is GitHub's scope name.")

    // MARK: Toolbar and swipe

    /// "Read All" (GitHub), "Mark All Done" (GitLab).
    static func readAll(_ host: CodeHostKind) -> String {
        if host == .gitlab {
            return String(localized: "code.feed.markAllDone", defaultValue: "Mark All Done",
                          comment: "Feed, GitLab To-Do: toolbar button marking every pending To-Do item done.")
        }
        return String(localized: "code.feed.readAll", defaultValue: "Read All",
                      comment: "Feed, GitHub notifications: toolbar button marking every notification read.")
    }

    /// "Mark as Read" (GitHub), "Done" (GitLab).
    static func markRead(_ host: CodeHostKind) -> String {
        if host == .gitlab {
            return String(localized: "code.feed.markDone", defaultValue: "Done",
                          comment: "Feed, GitLab To-Do: swipe action marking a To-Do item done.")
        }
        return String(localized: "code.feed.markRead", defaultValue: "Mark as Read",
                      comment: "Feed, GitHub notifications: swipe action marking a notification read.")
    }

    static let mute = String(localized: "code.feed.mute", defaultValue: "Mute",
                             comment: "Feed, GitHub notifications: swipe action muting the thread (no more notifications for it).")

    static let markedRead = String(localized: "code.feed.toast.markedRead", defaultValue: "Marked as read",
                                   comment: "Feed: toast after marking a notification read or a To-Do done.")

    static let allRead = String(localized: "code.feed.toast.allRead", defaultValue: "All caught up",
                                comment: "Feed: toast after Read All / Mark All Done.")

    static let muted = String(localized: "code.feed.toast.muted", defaultValue: "Thread muted",
                              comment: "Feed, GitHub: toast after muting a notification thread.")

    static let openFailed = String(localized: "code.feed.openFailed", defaultValue: "Couldn't open this item.",
                                   comment: "Feed: toast when a tapped item's repository or target can't be read.")

    static let writeFailed = String(localized: "code.feed.writeFailed", defaultValue: "Couldn't update the inbox. Try again.",
                                    comment: "Feed: toast when marking read, reading all or muting failed.")

    // MARK: Bell

    static let bellLabel = String(localized: "code.feed.bell", defaultValue: "Feed and notifications",
                                  comment: "Code host account, repository list: VoiceOver label of the toolbar bell opening the Feed.")

    static func bellValue(unread: Int) -> String {
        String(localized: "code.feed.bell.unread", defaultValue: "\(unread) unread",
               comment: "Code host account, repository list: VoiceOver value of the bell, the number of unread inbox items.")
    }

    /// "99+" past 99.
    static func badge(_ count: Int) -> String {
        count > 99 ? "99+" : String(count)
    }

    // MARK: Reasons

    static func reason(_ reason: CodeInboxReason, host: CodeHostKind) -> (title: String, color: Color) {
        switch reason {
        case .reviewRequested where host == .azureDevOps:
            return (String(localized: "code.feed.reason.voteRequested", defaultValue: "Your vote pending",
                           comment: "Feed, Azure DevOps Pending: reason capsule of a pull request waiting for the user's vote."), .blue)
        case .reviewRequested:
            return (String(localized: "code.feed.reason.reviewRequested", defaultValue: "Review requested",
                           comment: "Feed: reason capsule of a pull request whose review was requested from the user."), .blue)
        case .ciFailed where host == .gitlab:
            return (String(localized: "code.feed.reason.pipelineFailed", defaultValue: "Pipeline failed",
                           comment: "Feed, GitLab: reason capsule of a failed pipeline."), .red)
        case .ciFailed where host == .azureDevOps:
            return (String(localized: "code.feed.reason.buildFailed", defaultValue: "Build failed",
                           comment: "Feed, Azure DevOps: reason capsule of the user's failed build."), .red)
        case .ciFailed:
            return (String(localized: "code.feed.reason.ciFailed", defaultValue: "CI failed",
                           comment: "Feed, GitHub: reason capsule of a failed workflow run."), .red)
        case .mention:
            return (String(localized: "code.feed.reason.mention", defaultValue: "Mention",
                           comment: "Feed: reason capsule of a thread where the user was mentioned."), .purple)
        case .author where host == .azureDevOps:
            return (String(localized: "code.feed.reason.yourPullRequest", defaultValue: "Your PR",
                           comment: "Feed, Azure DevOps Pending: reason capsule of the user's own active pull request."), .orange)
        case .author:
            return (String(localized: "code.feed.reason.author", defaultValue: "You're the author",
                           comment: "Feed: reason capsule of a thread the user opened."), .gray)
        case .watching:
            return (String(localized: "code.feed.reason.watching", defaultValue: "Watching",
                           comment: "Feed: reason capsule of a thread of a watched repository."), .green)
        case .assigned:
            return (String(localized: "code.feed.reason.assigned", defaultValue: "Assigned to you",
                           comment: "Feed: reason capsule of an issue / work item / merge request assigned to the user."), .teal)
        case .comment:
            return (String(localized: "code.feed.reason.comment", defaultValue: "Comment",
                           comment: "Feed: reason capsule of a thread with a new comment."), .gray)
        case .stateChange:
            return (String(localized: "code.feed.reason.stateChange", defaultValue: "State changed",
                           comment: "Feed: reason capsule of a thread whose state changed (closed, merged, unmergeable)."), .gray)
        case .approvalRequired:
            return (String(localized: "code.feed.reason.approvalRequired", defaultValue: "Approval requested",
                           comment: "Feed, GitLab: reason capsule of a merge request waiting for the user's approval."), .green)
        case .other:
            return (String(localized: "code.feed.reason.other", defaultValue: "Update",
                           comment: "Feed: reason capsule of a notification of any other kind."), .gray)
        }
    }

    // MARK: Activity sentences

    static let someone = String(localized: "code.feed.someone", defaultValue: "Someone",
                                comment: "Feed: the actor of an event when the host doesn't name them.")

    /// "**reez** merged pull request **#953**": the actor and the subject in
    /// bold.
    static func sentence(_ event: CodeFeedEvent, host: CodeHostKind) -> AttributedString {
        let actor = event.actor.flatMap { $0.isEmpty ? nil : $0 } ?? someone
        let subject = event.subject ?? repositoryName(event.repositoryPath)
        let template: String
        switch event.kind {
        case .pullRequestOpened where host == .gitlab:
            template = String(localized: "code.feed.event.mergeRequestOpened", defaultValue: "{actor} opened merge request {subject}",
                              comment: "Feed, GitLab: an event. {actor} is a person, {subject} the merge request (!12).")
        case .pullRequestOpened:
            template = String(localized: "code.feed.event.pullRequestOpened", defaultValue: "{actor} opened pull request {subject}",
                              comment: "Feed: an event. {actor} is a person, {subject} the pull request (#12).")
        case .pullRequestMerged where host == .gitlab:
            template = String(localized: "code.feed.event.mergeRequestMerged", defaultValue: "{actor} merged merge request {subject}",
                              comment: "Feed, GitLab: an event. {actor} is a person, {subject} the merge request (!12).")
        case .pullRequestMerged:
            template = String(localized: "code.feed.event.pullRequestMerged", defaultValue: "{actor} merged pull request {subject}",
                              comment: "Feed: an event. {actor} is a person, {subject} the pull request (#12).")
        case .pullRequestClosed where host == .gitlab:
            template = String(localized: "code.feed.event.mergeRequestClosed", defaultValue: "{actor} closed merge request {subject}",
                              comment: "Feed, GitLab: an event. {actor} is a person, {subject} the merge request (!12).")
        case .pullRequestClosed:
            template = String(localized: "code.feed.event.pullRequestClosed", defaultValue: "{actor} closed pull request {subject}",
                              comment: "Feed: an event. {actor} is a person, {subject} the pull request (#12).")
        case .pullRequestComment where host == .gitlab:
            template = String(localized: "code.feed.event.mergeRequestComment", defaultValue: "{actor} commented on merge request {subject}",
                              comment: "Feed, GitLab: an event. {actor} is a person, {subject} the merge request (!12).")
        case .pullRequestComment:
            template = String(localized: "code.feed.event.pullRequestComment", defaultValue: "{actor} commented on pull request {subject}",
                              comment: "Feed: an event. {actor} is a person, {subject} the pull request (#12).")
        case .pullRequestReview where host == .gitlab:
            template = String(localized: "code.feed.event.mergeRequestApproved", defaultValue: "{actor} approved merge request {subject}",
                              comment: "Feed, GitLab: an event. {actor} is a person, {subject} the merge request (!12).")
        case .pullRequestReview:
            template = String(localized: "code.feed.event.pullRequestReview", defaultValue: "{actor} reviewed pull request {subject}",
                              comment: "Feed: an event. {actor} is a person, {subject} the pull request (#12).")
        case .issueOpened:
            template = String(localized: "code.feed.event.issueOpened", defaultValue: "{actor} opened issue {subject}",
                              comment: "Feed: an event. {actor} is a person, {subject} the issue (#12).")
        case .issueClosed:
            template = String(localized: "code.feed.event.issueClosed", defaultValue: "{actor} closed issue {subject}",
                              comment: "Feed: an event. {actor} is a person, {subject} the issue (#12).")
        case .issueComment:
            template = String(localized: "code.feed.event.issueComment", defaultValue: "{actor} commented on issue {subject}",
                              comment: "Feed: an event. {actor} is a person, {subject} the issue (#12).")
        case .releasePublished:
            template = String(localized: "code.feed.event.releasePublished", defaultValue: "{actor} published release {subject}",
                              comment: "Feed: an event. {actor} is a person, {subject} the release's tag (2.3.1).")
        case .push:
            return pushed(actor: actor, count: (event.target.pushReference?.commitCount), branch: subject)
        case .branchCreated:
            template = String(localized: "code.feed.event.branchCreated", defaultValue: "{actor} created branch {subject}",
                              comment: "Feed: an event. {actor} is a person, {subject} the branch.")
        case .tagCreated:
            template = String(localized: "code.feed.event.tagCreated", defaultValue: "{actor} created tag {subject}",
                              comment: "Feed: an event. {actor} is a person, {subject} the tag.")
        case .star:
            template = String(localized: "code.feed.event.star", defaultValue: "{actor} starred {subject}",
                              comment: "Feed: an event. {actor} is a person, {subject} the repository's name.")
        case .fork:
            return bolded(String(localized: "code.feed.event.fork", defaultValue: "{actor} forked {subject}",
                                 comment: "Feed: an event. {actor} is a person, {subject} the forked repository's name."),
                          [actor, repositoryName(event.repositoryPath)])
        }
        return bolded(template, [actor, subject])
    }

    /// "**r1b2ns** pushed 3 commits to **master**" (no count when unknown).
    static func pushed(actor: String, count: Int?, branch: String) -> AttributedString {
        switch count {
        case 1?:
            return bolded(String(localized: "code.feed.event.pushOne", defaultValue: "{actor} pushed 1 commit to {subject}",
                                 comment: "Feed and Push: a push of one commit. {actor} is a person, {subject} the branch."), [actor, branch])
        case let count? where count > 1:
            return bolded(String(localized: "code.feed.event.pushMany", defaultValue: "{actor} pushed {count} commits to {subject}",
                                 comment: "Feed and Push: a push of several commits. {actor} is a person, {subject} the branch, {count} the number of commits."),
                          [actor, branch, count.formatted()])
        default:
            return bolded(String(localized: "code.feed.event.push", defaultValue: "{actor} pushed to {subject}",
                                 comment: "Feed and Push: a push, commit count unknown. {actor} is a person, {subject} the branch."), [actor, branch])
        }
    }

    /// `template` with `{actor}` and `{subject}` (in bold) and `{count}`
    /// replaced by `values`, in that order.
    static func bolded(_ template: String, _ values: [String]) -> AttributedString {
        let tokens = ["{actor}", "{subject}", "{count}"]
        var result = AttributedString()
        var rest = Substring(template)
        while let match = tokens.enumerated()
            .compactMap({ index, token in rest.range(of: token).map { (index, $0) } })
            .min(by: { $0.1.lowerBound < $1.1.lowerBound }) {
            let (index, range) = match
            result += AttributedString(String(rest[rest.startIndex..<range.lowerBound]))
            var value = AttributedString(values.indices.contains(index) ? values[index] : "")
            if index < 2 { value.inlinePresentationIntent = .stronglyEmphasized }
            result += value
            rest = rest[range.upperBound...]
        }
        result += AttributedString(String(rest))
        return result
    }

    /// "trailhead-ios" of "mosaic-labs/trailhead-ios".
    static func repositoryName(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    // MARK: Push

    static let pushTitle = String(localized: "code.push.title", defaultValue: "Push",
                                  comment: "Push screen: navigation title (the commits of one push).")

    static let headCommitCI = String(localized: "code.push.headCommitCI", defaultValue: "Latest commit's CI",
                                     comment: "Push screen: caption of the CI card of the push's newest commit.")

    static let noCI = String(localized: "code.push.noCI", defaultValue: "No CI ran for this commit.",
                             comment: "Push screen: the newest commit has no CI run or status.")

    static let viewRun = String(localized: "code.push.viewRun", defaultValue: "View Run",
                                comment: "Push screen: button opening the CI run of the newest commit.")

    static let viewRuns = String(localized: "code.push.viewRuns", defaultValue: "View Runs",
                                 comment: "Push screen: button opening the CI runs of the newest commit (several).")

    static let commits = String(localized: "code.push.commits", defaultValue: "Commits",
                                comment: "Push screen: header of the pushed commits.")

    static let commitsFooter = String(localized: "code.push.commitsFooter",
                                      defaultValue: "Tapping a commit opens its message, checks and changed files.",
                                      comment: "Push screen: footer of the commits.")

    static func compare(_ range: String) -> String {
        String(localized: "code.push.compare", defaultValue: "Compare \(range)",
               comment: "Push screen: row opening the compare of the push on the host. The placeholder is a commit range (8db10b9…8992e31).")
    }

    static func filesChanged(_ count: Int) -> String {
        count == 1
            ? String(localized: "code.push.filesChanged.one", defaultValue: "1 file changed.",
                     comment: "Push screen: footer under Compare, one file.")
            : String(localized: "code.push.filesChanged.many", defaultValue: "\(count.formatted()) files changed.",
                     comment: "Push screen: footer under Compare, several files. The placeholder is the number.")
    }

    // MARK: Read-only (the `.inbox` write purpose)

    static func readOnlyMessage(_ host: CodeHostKind) -> String {
        switch host {
        case .gitlab:
            return String(localized: "code.feed.readOnly.gitlab",
                          defaultValue: "To mark To-Do items done, the token needs the api scope. Reading keeps working without it.",
                          comment: "Feed, GitLab: why marking To-Do items done needs a new token. api is GitLab's scope name.")
        case .github, .azureDevOps:
            return String(localized: "code.feed.readOnly.github",
                          defaultValue: "To mark notifications read, the token needs to be a classic token with the notifications scope.",
                          comment: "Feed, GitHub: why marking notifications read needs a new token. notifications is GitHub's scope name.")
        }
    }

    static func writePermission(_ host: CodeHostKind) -> String {
        host == .gitlab ? "api" : "notifications"
    }
}

extension CodeFeedTarget {

    /// The push a `.push` target names.
    var pushReference: CodePushReference? {
        if case .push(let reference) = self { return reference }
        return nil
    }
}
