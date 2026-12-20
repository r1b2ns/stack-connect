import Foundation

// Pull request reviews (plan `pull-request-reviews.md`, phase 1): what the
// pull request detail shows — state, mergeability, reviewers and their
// verdicts, conversation threads — and what a review or a merge sends.
// Normalized across GitHub, GitLab and Azure DevOps by
// `CodePullRequestReading` / `CodePullRequestWriting`. Loaded on demand,
// never part of the sync; only the pending review (`CodeReviewDraft`) is kept
// on the device. The enums that may be stored decode tolerantly: an unknown
// raw value (written by a newer version) reads as a safe default.

// MARK: - Pull request detail

/// Where a pull / merge request is. Tolerant decoding: an unknown raw value
/// reads as `.closed` (nothing to review or merge).
enum CodePullRequestState: String, Codable, Hashable, Sendable {
    case open
    /// Open, marked draft (GitHub `draft`, GitLab `draft`, Azure DevOps
    /// `isDraft`).
    case draft
    case merged
    /// Closed without merging (GitLab `closed` / `locked`, Azure DevOps
    /// `abandoned`).
    case closed

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CodePullRequestState(rawValue: raw) ?? .closed
    }

    /// Open or draft: reviews and comments are still taken.
    var isOpen: Bool { self == .open || self == .draft }
}

/// How a pull request can be merged. Each host names its own set; the merge
/// sheet only offers the ones the repository allows. Tolerant decoding: an
/// unknown raw value reads as `.merge`.
enum CodeMergeMethod: String, Codable, Hashable, Sendable, CaseIterable {
    /// A merge commit: GitHub `merge`, GitLab `merge` (project merge method
    /// "Merge commit"), Azure DevOps `noFastForward`.
    case merge
    /// One squashed commit: GitHub `squash`, GitLab `squash: true` (on top
    /// of the project's merge method), Azure DevOps `squash`.
    case squash
    /// The commits rebased onto the target, no merge commit: GitHub
    /// `rebase`, Azure DevOps `rebase` (rebase and fast-forward).
    case rebase
    /// Rebased, then a merge commit (semi-linear history): GitLab
    /// `rebase_merge` ("Merge commit with semi-linear history"), Azure
    /// DevOps `rebaseMerge`.
    case rebaseMerge
    /// GitLab `ff`: fast-forward only, no merge commit.
    case fastForward

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CodeMergeMethod(rawValue: raw) ?? .merge
    }

    /// The host takes a commit title / message for this method (a merge or
    /// a squash commit); a rebase or a fast-forward writes none.
    var takesCommitMessage: Bool {
        switch self {
        case .merge, .squash, .rebaseMerge: return true
        case .rebase, .fastForward:         return false
        }
    }
}

/// Why a pull request can't be merged right now, as the merge sheet explains
/// it. Persisted with the detail when it is cached: decoded tolerantly (an
/// unknown kind reads as `.other(nil)`).
enum CodePullRequestMergeBlock: Hashable, Sendable, Codable {
    /// Merged or closed already.
    case notOpen
    case draft
    case conflicts
    /// A (required) check failed.
    case checksFailing
    /// A (required) check is still queued or running.
    case checksPending
    /// More approvals are needed; how many when the host says (GitLab
    /// `approvals_left`, Azure DevOps minimum reviewers).
    case approvalsMissing(Int?)
    /// A reviewer asked for changes and the host holds the merge for it
    /// (GitHub branch protection, GitLab `requested_changes`, Azure DevOps a
    /// required reviewer's "Rejected" / "Waiting for author").
    case changesRequested
    /// The source branch must be updated with the target first (GitHub
    /// `behind`, GitLab `need_rebase`).
    case behindTarget
    /// Threads must be resolved first (GitLab `discussions_not_resolved`,
    /// Azure DevOps comment requirements).
    case unresolvedThreads
    /// An Azure DevOps branch policy, by its display name.
    case policy(String)
    /// Any other reason; the host's own word when it gave one (not shown as
    /// is: the sheet explains it generically).
    case other(String?)

    private enum CodingKeys: String, CodingKey {
        case kind, count, name
    }

    private var kind: String {
        switch self {
        case .notOpen:           return "notOpen"
        case .draft:             return "draft"
        case .conflicts:         return "conflicts"
        case .checksFailing:     return "checksFailing"
        case .checksPending:     return "checksPending"
        case .approvalsMissing:  return "approvalsMissing"
        case .changesRequested:  return "changesRequested"
        case .behindTarget:      return "behindTarget"
        case .unresolvedThreads: return "unresolvedThreads"
        case .policy:            return "policy"
        case .other:             return "other"
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = (try? container.decode(String.self, forKey: .kind)) ?? ""
        let name = try? container.decodeIfPresent(String.self, forKey: .name)
        switch kind {
        case "notOpen":           self = .notOpen
        case "draft":             self = .draft
        case "conflicts":         self = .conflicts
        case "checksFailing":     self = .checksFailing
        case "checksPending":     self = .checksPending
        case "approvalsMissing":  self = .approvalsMissing(try? container.decodeIfPresent(Int.self, forKey: .count))
        case "changesRequested":  self = .changesRequested
        case "behindTarget":      self = .behindTarget
        case "unresolvedThreads": self = .unresolvedThreads
        case "policy":            self = .policy(name ?? "")
        default:                  self = .other(name)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .kind)
        switch self {
        case .approvalsMissing(let count):
            try container.encodeIfPresent(count, forKey: .count)
        case .policy(let name):
            try container.encode(name, forKey: .name)
        case .other(let name):
            try container.encodeIfPresent(name, forKey: .name)
        default:
            break
        }
    }
}

/// Whether the pull request can be merged, as far as the host said before
/// the tap. A known block disables nothing by itself: the Merge button stays
/// and explains why (plan, Decisions).
struct CodePullRequestMergeability: Codable, Hashable, Sendable {
    /// Every reason the host gave, in the order the sheet lists them.
    var blocks: [CodePullRequestMergeBlock]
    /// The host hasn't worked it out yet (GitHub `mergeable: null`, GitLab
    /// `checking` / `unchecked`, Azure DevOps `queued`) or can't tell: the
    /// merge call decides and its answer is shown.
    var isUnknown: Bool

    static let mergeable = CodePullRequestMergeability(blocks: [], isUnknown: false)
    static let unknown = CodePullRequestMergeability(blocks: [], isUnknown: true)

    static func blocked(_ blocks: [CodePullRequestMergeBlock]) -> CodePullRequestMergeability {
        CodePullRequestMergeability(blocks: blocks, isUnknown: false)
    }

    var isBlocked: Bool { !blocks.isEmpty }
    /// Known to be mergeable.
    var canMerge: Bool { !isUnknown && blocks.isEmpty }

    /// Blocked, and every block is one a bypass of the branch rules skips
    /// on `host` (`CodePullRequestMergeBlock.isBypassable(on:)`).
    func isBypassable(on host: CodeHostKind) -> Bool {
        isBlocked && blocks.allSatisfy { $0.isBypassable(on: host) }
    }
}

extension CodePullRequestMergeBlock {

    /// A requirement the branch rules set, which a viewer allowed to bypass
    /// them can merge without: checks, approvals, change requests, an
    /// out-of-date branch (GitHub rulesets / branch protection), policies
    /// and comment requirements (Azure DevOps). Conflicts, a draft and a
    /// closed pull request never are; GitLab has no bypass.
    func isBypassable(on host: CodeHostKind) -> Bool {
        switch (self, host) {
        case (.notOpen, _), (.draft, _), (.conflicts, _), (_, .gitlab):
            return false
        case (.checksFailing, _), (.checksPending, _), (.approvalsMissing, _), (.changesRequested, _):
            return true
        case (.behindTarget, .github):
            return true
        case (.unresolvedThreads, .azureDevOps), (.policy, .azureDevOps):
            return true
        case (.other(let code), .github):
            return code == "blocked"
        case (.other(let code), .azureDevOps):
            return code == "rejectedByPolicy"
        default:
            return false
        }
    }
}

/// One pull / merge request in full: what the detail screen's header,
/// description and merge sheet show, and what the review and merge calls
/// need (head / base SHAs, GitLab's start SHA, Azure DevOps' iteration).
struct CodePullRequestDetail: Codable, Identifiable, Hashable, Sendable {
    /// GitHub `number`, GitLab `iid`, Azure DevOps `pullRequestId`.
    let number: Int
    var title: String
    /// The description as the host stores it (Markdown); empty when none.
    var body: String
    /// GitHub / GitLab login, Azure DevOps display name.
    var author: String?
    /// The author's display name when the host sends one apart from the
    /// login (GitLab `name`), else `nil`.
    var authorDisplayName: String?
    var state: CodePullRequestState
    /// Without `refs/heads/`.
    var sourceBranch: String
    var targetBranch: String
    /// The source branch's head commit (GitHub `head.sha`, GitLab
    /// `diff_refs.head_sha`, Azure DevOps `lastMergeSourceCommit`): the
    /// commit a review is made on and a merge expects.
    var headSHA: String?
    /// The diff's base (GitHub `base.sha`, GitLab `diff_refs.base_sha`,
    /// Azure DevOps the last iteration's common commit).
    var baseSHA: String?
    /// GitLab only: `diff_refs.start_sha`, part of a line comment's position.
    var startSHA: String? = nil
    /// Azure DevOps only: the latest iteration (a push), what a line
    /// comment's thread context and the changed files refer to.
    var latestIterationId: Int? = nil
    var createdAt: Date?
    var webURL: URL?
    /// The token's user opened it: Approve and Request changes are not
    /// offered (GitHub and GitLab refuse them; Azure DevOps keeps the same
    /// rule in the app), Comment stays.
    var isOwnedByTokenUser: Bool
    var mergeability: CodePullRequestMergeability
    /// The methods the repository allows, in the order the sheet lists them
    /// (never empty for an open pull request).
    var allowedMergeMethods: [CodeMergeMethod]
    /// The method preselected in the sheet, one of `allowedMergeMethods`.
    var defaultMergeMethod: CodeMergeMethod?
    /// "Delete source branch" starts checked (GitHub
    /// `delete_branch_on_merge`, GitLab `force_remove_source_branch` /
    /// project setting, Azure DevOps the pull request's completion option).
    var deletesSourceBranchByDefault: Bool
    /// Changed files and lines, when the host says up front (GitHub; GitLab
    /// files only, "1000+" read as a lower bound; Azure DevOps doesn't).
    var changedFilesCount: Int?
    var additions: Int?
    var deletions: Int?
    /// GitHub: the source branch lives in a fork (its branch is never
    /// deleted by the app).
    var isFromFork: Bool = false
    /// GitHub: the viewer may merge without waiting for the branch rules
    /// (`viewerCanMergeAsAdmin`, or a ruleset they can bypass). Worked out
    /// only for a blocked pull request, best effort. Optional so a detail
    /// cached before it existed still decodes; read
    /// `viewerCanBypassMergeRules`.
    var bypassesMergeRules: Bool? = nil

    var id: Int { number }

    /// The viewer may bypass the branch rules (GitHub; `false` when unknown).
    var viewerCanBypassMergeRules: Bool { bypassesMergeRules == true }

    /// The merge sheet may offer "merge without waiting for requirements":
    /// open, blocked only by requirements a bypass skips (never conflicts or
    /// a draft) and the host lets the viewer try. GitHub: when the viewer
    /// may bypass; Azure DevOps: always (the "Bypass policies" permission
    /// can't be read up front, the host refuses without it); GitLab: never.
    func offersMergeBypass(on host: CodeHostKind) -> Bool {
        guard state == .open, mergeability.isBypassable(on: host) else { return false }
        switch host {
        case .github:      return viewerCanBypassMergeRules
        case .azureDevOps: return true
        case .gitlab:      return false
        }
    }

    var isDraft: Bool { state == .draft }

    /// What the list rows and Today show of it.
    var summary: CodePullRequest {
        CodePullRequest(number: number, title: title, author: author, createdAt: createdAt, webURL: webURL,
                        isDraft: state == .draft, sourceBranch: sourceBranch, targetBranch: targetBranch,
                        requestedReviewers: nil, headSHA: headSHA)
    }

    /// `defaultMergeMethod` when allowed, else the first allowed one.
    var preferredMergeMethod: CodeMergeMethod? {
        if let defaultMergeMethod, allowedMergeMethods.contains(defaultMergeMethod) { return defaultMergeMethod }
        return allowedMergeMethods.first
    }
}

// MARK: - Reviewers

/// A reviewer's verdict. Azure DevOps votes map one to one (10 approved, 5
/// approved with suggestions, 0 none, -5 waiting for author, -10 rejected).
/// Tolerant decoding: an unknown raw value reads as `.pending`.
enum CodeReviewVerdict: String, Codable, Hashable, Sendable {
    case approved
    case changesRequested
    /// Reviewed without a verdict (GitHub `COMMENTED`, GitLab `reviewed`).
    case commented
    /// Asked and hasn't reviewed yet.
    case pending
    /// Azure DevOps vote 5.
    case approvedWithSuggestions
    /// Azure DevOps vote -5.
    case waitingForAuthor

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CodeReviewVerdict(rawValue: raw) ?? .pending
    }

    /// Approved, with or without suggestions.
    var isApproval: Bool { self == .approved || self == .approvedWithSuggestions }

    /// Holds the merge back: changes requested, waiting for the author.
    var isBlocking: Bool { self == .changesRequested || self == .waitingForAuthor }

    /// The Azure DevOps vote of this verdict (`nil` for `.commented`).
    var azureVote: Int? {
        switch self {
        case .approved:                return 10
        case .approvedWithSuggestions: return 5
        case .pending:                 return 0
        case .waitingForAuthor:        return -5
        case .changesRequested:        return -10
        case .commented:               return nil
        }
    }

    /// An Azure DevOps vote (10, 5, 0, -5, -10) as a verdict.
    static func azure(vote: Int?) -> CodeReviewVerdict {
        switch vote ?? 0 {
        case 10:                   return .approved
        case 5:                    return .approvedWithSuggestions
        case -5:                   return .waitingForAuthor
        case let value where value <= -10: return .changesRequested
        case let value where value > 5:    return .approved
        default:                   return .pending
        }
    }
}

/// Someone asked to review a pull request, or who reviewed it.
struct CodePullRequestReviewer: Codable, Identifiable, Hashable, Sendable {
    /// GitHub / GitLab login, Azure DevOps identity id.
    let id: String
    /// GitHub / GitLab login, Azure DevOps unique name (e-mail); `nil` when
    /// unknown.
    var login: String?
    var displayName: String?
    var verdict: CodeReviewVerdict
    /// A required reviewer (Azure DevOps `isRequired`; GitHub and GitLab
    /// don't say per reviewer).
    var isRequired: Bool = false
    /// The token's user ("You").
    var isViewer: Bool = false
    /// A team or group (Azure DevOps `isContainer`, GitHub requested teams).
    var isTeam: Bool = false

    /// What the reviewers list shows: the display name, else the login, else
    /// the id.
    var name: String {
        if let displayName, !displayName.isEmpty { return displayName }
        if let login, !login.isEmpty { return login }
        return id
    }
}

// MARK: - Conversation

/// Which side of a diff a line comment sits on.
enum CodeReviewLineSide: String, Codable, Hashable, Sendable {
    /// The line before the change (a removed line): GitHub `LEFT`, GitLab
    /// `old_line`, Azure DevOps `leftFileStart`.
    case old
    /// The line after the change (added or unchanged): GitHub `RIGHT`,
    /// GitLab `new_line`, Azure DevOps `rightFileStart`.
    case new

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CodeReviewLineSide(rawValue: raw) ?? .new
    }
}

/// Where a line comment sits: a file, the line's numbers before / after the
/// change and the side it belongs to. Built from a diff row
/// (`init?(line:file:)`), mapped to each host's form by the adapters
/// (GitHub `line` + `side`, GitLab `position` with `old_line` / `new_line`,
/// Azure DevOps `rightFileStart` / `leftFileStart`).
struct CodeReviewLinePosition: Codable, Hashable, Sendable {
    /// The file's path after the change, no leading slash.
    var path: String
    /// The path before a rename, else `nil` (GitLab `old_path`).
    var oldPath: String?
    /// The line's number before the change; `nil` for an added line.
    var oldLine: Int?
    /// The line's number after the change; `nil` for a removed line.
    var newLine: Int?
    var side: CodeReviewLineSide

    init(path: String, oldPath: String? = nil, oldLine: Int?, newLine: Int?, side: CodeReviewLineSide) {
        self.path = path
        self.oldPath = oldPath
        self.oldLine = oldLine
        self.newLine = newLine
        self.side = side
    }

    /// The position of a diff row: an added line on the new side, a removed
    /// one on the old side, an unchanged one on the new side with both
    /// numbers (GitLab wants both for a context line). `nil` for a row
    /// without the number its side needs.
    init?(line: CodeDiffLine, file: CodeFileChange) {
        let oldPath = file.previousPath.flatMap { $0 == file.path ? nil : $0 }
        switch line.kind {
        case .added:
            guard let newNumber = line.newNumber else { return nil }
            self.init(path: file.path, oldPath: oldPath, oldLine: nil, newLine: newNumber, side: .new)
        case .removed:
            guard let oldNumber = line.oldNumber else { return nil }
            self.init(path: file.path, oldPath: oldPath, oldLine: oldNumber, newLine: nil, side: .old)
        case .context:
            guard let newNumber = line.newNumber else { return nil }
            self.init(path: file.path, oldPath: oldPath, oldLine: line.oldNumber, newLine: newNumber, side: .new)
        }
    }

    /// The line's number on its side ("line 42").
    var line: Int? {
        switch side {
        case .new: return newLine
        case .old: return oldLine
        }
    }

    /// The path before the change: `oldPath`, else `path`.
    var previousPath: String { oldPath ?? path }

    /// `line` (a diff row of the file at `path`) is where this position
    /// sits: the same side and number.
    func matches(_ line: CodeDiffLine, path: String) -> Bool {
        guard path == self.path else { return false }
        switch side {
        case .new: return newLine != nil && line.kind != .removed && line.newNumber == newLine
        case .old: return oldLine != nil && line.kind == .removed && line.oldNumber == oldLine
        }
    }

    /// GitHub's `side` of a review comment.
    var githubSide: String { side == .old ? "LEFT" : "RIGHT" }
}

/// One comment of a conversation thread.
struct CodeReviewComment: Codable, Identifiable, Hashable, Sendable {
    /// The host's comment id (GitHub review comment / issue comment id,
    /// GitLab note id, Azure DevOps "<thread>.<comment>").
    let id: String
    /// GitHub / GitLab login, Azure DevOps display name.
    var author: String?
    var body: String
    var createdAt: Date?
    /// A review's summary carries its verdict (GitHub reviews, GitLab
    /// approvals, Azure DevOps votes when the host says), shown as a badge.
    var verdict: CodeReviewVerdict? = nil
    /// The token's user wrote it.
    var isViewer: Bool = false
}

/// What a thread is about.
enum CodeReviewThreadKind: String, Codable, Hashable, Sendable {
    /// A comment on the pull request itself (GitHub issue comment, GitLab
    /// note without a position, Azure DevOps thread without a file).
    case general
    /// A comment on a diff line, with its replies.
    case line
    /// A submitted review's summary (GitHub reviews with a body).
    case review

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CodeReviewThreadKind(rawValue: raw) ?? .general
    }
}

/// A conversation thread: a general comment, a review summary or a line
/// comment, with its replies (the first comment is the root).
struct CodeReviewThread: Codable, Identifiable, Hashable, Sendable {
    /// What a reply is sent to: GitHub the root review comment id ("issue.<id>"
    /// / "review.<id>" for the general and review kinds), GitLab the
    /// discussion id, Azure DevOps the thread id.
    let id: String
    var kind: CodeReviewThreadKind
    /// Where a line thread sits; `nil` for the other kinds.
    var position: CodeReviewLinePosition?
    /// Root first, then the replies, oldest first.
    var comments: [CodeReviewComment]
    /// Resolved (GitLab `resolved`, Azure DevOps status fixed / closed /
    /// won't fix / by design); `nil` when the host doesn't say (GitHub
    /// REST).
    var isResolved: Bool?
    /// The line changed since (GitHub: a review comment without a current
    /// `line`).
    var isOutdated: Bool = false
    /// Replies are taken (GitHub only threads review comments; GitLab and
    /// Azure DevOps reply to anything).
    var canReply: Bool

    var root: CodeReviewComment? { comments.first }
    var replies: [CodeReviewComment] { Array(comments.dropFirst()) }
    /// The newest comment's date (orders the conversation).
    var lastActivity: Date? { comments.compactMap(\.createdAt).max() }
    /// The oldest comment's date.
    var startedAt: Date? { comments.compactMap(\.createdAt).min() }
}

// MARK: - List review state

/// A pull request's review state for its list row (Pull requests board): the
/// approvals, whether changes are requested, whether the viewer's review is
/// pending. Best effort, read in one batch (`reviewSummaries`).
struct CodePullRequestReviewSummary: Hashable, Sendable {
    var approvals: Int
    var changesRequested: Bool
    /// The viewer is asked and hasn't reviewed yet.
    var awaitsViewer: Bool
    /// The host says it conflicts (GitLab `has_conflicts`, Azure DevOps
    /// `mergeStatus: conflicts`); `nil` when unknown (GitHub's list).
    var hasConflicts: Bool?

    enum State: Hashable, Sendable {
        case reviewPending
        case changesRequested
        case approved(Int)
        case conflicts
        case waiting
    }

    /// One state for the row: your review first, then conflicts, changes
    /// requested, approvals, else waiting.
    var state: State {
        if awaitsViewer { return .reviewPending }
        if hasConflicts == true { return .conflicts }
        if changesRequested { return .changesRequested }
        if approvals > 0 { return .approved(approvals) }
        return .waiting
    }

    /// The summary of `reviewers` (latest verdict each).
    static func from(_ reviewers: [CodePullRequestReviewer], hasConflicts: Bool? = nil) -> CodePullRequestReviewSummary {
        CodePullRequestReviewSummary(
            approvals: reviewers.filter { $0.verdict.isApproval }.count,
            changesRequested: reviewers.contains { $0.verdict.isBlocking },
            awaitsViewer: reviewers.contains { $0.isViewer && $0.verdict == .pending },
            hasConflicts: hasConflicts
        )
    }
}

// MARK: - Pending review

/// A line comment kept on the device until the review is submitted.
struct CodeReviewDraftComment: Codable, Identifiable, Hashable, Sendable {
    let id: String
    var position: CodeReviewLinePosition
    var body: String
    var createdAt: Date

    init(id: String = UUID().uuidString, position: CodeReviewLinePosition, body: String, createdAt: Date = Date()) {
        self.id = id
        self.position = position
        self.body = body
        self.createdAt = createdAt
    }
}

/// The pending review of one pull request (line comments and the summary),
/// kept on the device per account / repository / pull request
/// (`CodeReviewDraftStore`) and dropped after a successful submit.
struct CodeReviewDraft: Codable, Hashable, Sendable {
    var comments: [CodeReviewDraftComment]
    var summary: String
    var updatedAt: Date?

    init(comments: [CodeReviewDraftComment] = [], summary: String = "", updatedAt: Date? = nil) {
        self.comments = comments
        self.summary = summary
        self.updatedAt = updatedAt
    }

    static let empty = CodeReviewDraft()

    /// Nothing pending: no comment, a blank summary.
    var isEmpty: Bool {
        comments.isEmpty && summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The comments on `path`, in line order.
    func comments(on path: String) -> [CodeReviewDraftComment] {
        comments.filter { $0.position.path == path }
            .sorted { ($0.position.line ?? 0, $0.createdAt) < ($1.position.line ?? 0, $1.createdAt) }
    }
}

/// The verdict a review is sent with ("Rejeitar" is Request changes; there
/// is no Close action).
enum CodeReviewSubmissionVerdict: String, Codable, Hashable, Sendable {
    /// GitHub `COMMENT`; GitLab notes only; Azure DevOps no vote.
    case comment
    /// GitHub `APPROVE`, GitLab `approve`, Azure DevOps vote 10.
    case approve
    /// GitHub `REQUEST_CHANGES`; GitLab: the approval revoked (when given)
    /// and a summary note saying changes are requested (no API sets the
    /// reviewer state); Azure DevOps vote -10.
    case requestChanges
    /// Azure DevOps only: vote 5 (Approve with suggestions).
    case approveWithSuggestions
    /// Azure DevOps only: vote -5 (Wait for author).
    case waitForAuthor

    /// Not allowed on your own pull request.
    var needsAnotherAuthor: Bool { self != .comment }
}

/// A review to send: verdict, summary and the pending line comments, sent
/// together like a review on the web.
struct CodeReviewSubmission: Hashable, Sendable {
    var verdict: CodeReviewSubmissionVerdict
    var summary: String
    var comments: [CodeReviewDraftComment]

    init(verdict: CodeReviewSubmissionVerdict, summary: String = "", comments: [CodeReviewDraftComment] = []) {
        self.verdict = verdict
        self.summary = summary
        self.comments = comments
    }

    /// The pending review `draft` sent with `verdict`.
    init(verdict: CodeReviewSubmissionVerdict, draft: CodeReviewDraft) {
        self.init(verdict: verdict, summary: draft.summary, comments: draft.comments)
    }

    /// The summary without surrounding blanks; `nil` when blank.
    var trimmedSummary: String? {
        let text = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// Nothing to send: a comment verdict without a summary or comments.
    var isEmpty: Bool { verdict == .comment && trimmedSummary == nil && comments.isEmpty }
}

// MARK: - Merge

/// What a merge sends.
struct CodeMergeOptions: Hashable, Sendable {
    var method: CodeMergeMethod
    /// The commit title (GitHub `commit_title`); `nil` for the host's.
    var title: String?
    /// The commit message (GitHub `commit_message`, GitLab
    /// `merge_commit_message` / `squash_commit_message`, Azure DevOps
    /// `mergeCommitMessage`); `nil` for the host's.
    var message: String?
    var deleteSourceBranch: Bool
    /// The head the user saw: the host refuses the merge when the branch
    /// moved since (`CodePullRequestWriteError.headChanged`).
    var expectedHeadSHA: String?
    /// Merge without waiting for the branch rules (GitHub `bypass_rules`
    /// through the asynchronous merge, Azure DevOps `bypassPolicy`). Only
    /// sent when the sheet's switch is on.
    var bypassRules: Bool
    /// Azure DevOps `bypassReason` (required there when bypassing).
    var bypassReason: String?

    init(method: CodeMergeMethod, title: String? = nil, message: String? = nil, deleteSourceBranch: Bool, expectedHeadSHA: String?,
         bypassRules: Bool = false, bypassReason: String? = nil) {
        self.method = method
        self.title = title
        self.message = message
        self.deleteSourceBranch = deleteSourceBranch
        self.expectedHeadSHA = expectedHeadSHA
        self.bypassRules = bypassRules
        self.bypassReason = bypassReason
    }

    /// `bypassReason` without surrounding blanks; `nil` when blank.
    var trimmedBypassReason: String? {
        bypassReason.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// `title` without blanks; `nil` when blank.
    var trimmedTitle: String? {
        title.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// `message` without surrounding blanks; `nil` when blank.
    var trimmedMessage: String? {
        message.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
    }
}

// MARK: - Keys

/// One pull request of one account: what the pending review and the viewed
/// files are stored by.
struct CodePullRequestKey: Codable, Hashable, Sendable {
    let accountId: String
    /// `CodeRepository.id` ("github:owner/name").
    let repositoryId: String
    let number: Int

    init(accountId: String, repositoryId: String, number: Int) {
        self.accountId = accountId
        self.repositoryId = repositoryId
        self.number = number
    }

    init(accountId: String, repository: CodeRepository, number: Int) {
        self.init(accountId: accountId, repositoryId: repository.id, number: number)
    }

    /// "<account>|<repository>|<number>". Must never change once shipped.
    var storageKey: String { "\(accountId)|\(repositoryId)|\(number)" }
}
