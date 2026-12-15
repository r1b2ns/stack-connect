import Foundation

// MARK: - Tap targets

/// A push as the feed names it: enough to read its commits
/// (`CodePushReading.pushDetail`). GitHub and GitLab compare `beforeSHA`
/// with `headSHA`; Azure DevOps reads the push by `pushId`.
struct CodePushReference: Hashable, Sendable {
    var branch: String
    var beforeSHA: String?
    var headSHA: String?
    /// Azure DevOps push id.
    var pushId: String?
    var actor: String?
    var date: Date?
    /// Commits pushed, when the event says.
    var commitCount: Int?
}

/// Where a feed event or an inbox item opens (plan
/// `code-repositories-and-feed.md`, tap map). The repository is the item's
/// `repositoryPath`.
enum CodeFeedTarget: Hashable, Sendable {
    /// The pull request detail; `commentId` scrolls to a comment,
    /// `opensReview` opens the review composer (review requested).
    case pullRequest(number: Int, commentId: String? = nil, opensReview: Bool = false)
    case issue(number: Int, commentId: String? = nil)
    /// The Release screen. GitHub notifications name a release by id only.
    case release(tag: String?, id: String? = nil)
    /// The commits of a push and the head commit's CI.
    case push(CodePushReference)
    /// Run detail with the failing job open; `runId` `nil` when the host
    /// doesn't say which (the Runs list, failed filter).
    case run(runId: String?, jobId: String? = nil)
    case commit(sha: String)
    /// The repository home (a star on your repository, a fork's home).
    case repository(path: String)
    /// Nothing in the app shows it: the host's page.
    case web(URL)
}

// MARK: - Activity

/// What a feed event is about (plan `code-repositories-and-feed.md`, Feed
/// › Activity).
enum CodeFeedEventKind: String, CaseIterable, Hashable, Sendable {
    case pullRequestOpened
    case pullRequestMerged
    case pullRequestClosed
    case pullRequestComment
    case pullRequestReview
    case issueOpened
    case issueClosed
    case issueComment
    case releasePublished
    case push
    case branchCreated
    case tagCreated
    case star
    case fork

    /// The chip it falls under.
    var category: CodeFeedCategory {
        switch self {
        case .pullRequestOpened, .pullRequestMerged, .pullRequestClosed, .pullRequestComment, .pullRequestReview:
            return .pullRequests
        case .releasePublished, .tagCreated:
            return .releases
        case .star, .fork:
            return .starsAndForks
        case .issueOpened, .issueClosed, .issueComment, .push, .branchCreated:
            return .other
        }
    }
}

/// The Activity chips: All plus these.
enum CodeFeedCategory: String, CaseIterable, Hashable, Sendable {
    case pullRequests
    case releases
    case starsAndForks
    /// Only under All.
    case other
}

/// One event of the Activity feed: GitHub received events, GitLab project
/// events. The row's sentence is built from its parts: `actor`, `kind`
/// (the verb) and `subject` ("#953", "2.3.1", "main", the fork's path);
/// `excerpt` is the line under it (a pull request title, a comment's start).
struct CodeFeedEvent: Identifiable, Hashable, Sendable {
    let id: String
    let kind: CodeFeedEventKind
    var actor: String?
    var actorAvatarURL: URL?
    /// "owner/name" of the repository it happened in.
    let repositoryPath: String
    /// The object of the sentence: "#953" / "!12", a tag, a branch, a
    /// fork's full path; `nil` for a star.
    var subject: String?
    /// A pull request or issue title, a release name, a comment's start, the
    /// head commit's title.
    var excerpt: String?
    let date: Date
    var target: CodeFeedTarget
    var webURL: URL?

    var category: CodeFeedCategory { kind.category }
}

/// Activity grouped by day, newest first.
enum CodeFeedGrouping {

    struct Day: Hashable, Sendable {
        let start: Date
        let events: [CodeFeedEvent]
    }

    static func byDay(_ events: [CodeFeedEvent], calendar: Calendar = .current) -> [Day] {
        let sorted = events.sorted { $0.date > $1.date }
        var days: [Day] = []
        for event in sorted {
            let start = calendar.startOfDay(for: event.date)
            if let last = days.last, last.start == start {
                days[days.count - 1] = Day(start: start, events: last.events + [event])
            } else {
                days.append(Day(start: start, events: [event]))
            }
        }
        return days
    }
}

// MARK: - Inbox

/// Why an inbox item is there: GitHub notification `reason`, GitLab To-Do
/// `action_name`, Azure DevOps Pending (no reason from the host: the app
/// tells it by what it read).
enum CodeInboxReason: String, CaseIterable, Hashable, Sendable {
    case reviewRequested
    case ciFailed
    case mention
    case author
    case watching
    case assigned
    case comment
    case stateChange
    case approvalRequired
    case other

    /// Reasons that mean the viewer takes part (the Participating chip).
    var isParticipating: Bool {
        switch self {
        case .reviewRequested, .mention, .author, .assigned, .comment, .approvalRequired: return true
        case .ciFailed, .watching, .stateChange, .other: return false
        }
    }
}

/// What an inbox item is about.
enum CodeInboxSubjectKind: String, Hashable, Sendable {
    case pullRequest
    case issue
    case release
    case commit
    case run
    case discussion
    case other
}

/// One thread of the inbox: a GitHub notification, a GitLab To-Do, an Azure
/// DevOps pending item. Azure DevOps has no read state: every pending item
/// is unread until the viewer acts.
struct CodeInboxItem: Identifiable, Hashable, Sendable {
    /// GitHub thread id, GitLab To-Do id, Azure DevOps "pr.<id>",
    /// "workitem.<id>", "build.<id>".
    let id: String
    let repositoryPath: String
    var title: String
    var reason: CodeInboxReason
    var subjectKind: CodeInboxSubjectKind
    var isUnread: Bool
    var updatedAt: Date?
    var target: CodeFeedTarget
    var webURL: URL?

    /// Whether the host lets the app mark it read (GitHub, GitLab).
    var canMarkRead: Bool = true
}

/// The inbox chips.
enum CodeInboxFilter: String, CaseIterable, Hashable, Sendable {
    case unread
    case participating
    case all

    func matches(_ item: CodeInboxItem) -> Bool {
        switch self {
        case .unread:        return item.isUnread
        case .participating: return item.reason.isParticipating
        case .all:           return true
        }
    }
}

// MARK: - Push

/// The commits of one push (the Push screen): the branch, who pushed, the
/// commits newest first, the compare range and its size.
struct CodePushDetail: Hashable, Sendable {
    var reference: CodePushReference
    var commits: [CodeCommit]
    /// The pushed commits count, from the host (may exceed `commits`).
    var totalCommits: Int
    var changedFiles: Int?
    var additions: Int?
    var deletions: Int?
    var compareURL: URL?

    /// The newest pushed commit (its CI is shown).
    var headCommit: CodeCommit? { commits.first }
}
