import Foundation

// Code navigation (plan `code-navigation.md`, phase 1): what the browsing
// screens show — branches, a commit's detail and changed files, one file's
// diff, the CI runs list — and what the CI write actions need (runnable
// workflows, write access). Normalized across GitHub, GitLab and Azure
// DevOps by `CodeHostBrowsing` / `CodeHostCIWriting`. Loaded on demand,
// never part of the sync.

// MARK: - Paging

/// One page of a listing the screens load as the user scrolls.
struct CodePage<Item: Hashable & Sendable>: Hashable, Sendable {
    var items: [Item]
    /// Hands the next page to the same call; `nil` on the last page. Opaque:
    /// a page number (GitHub, GitLab), a skip count (Azure DevOps commits) or
    /// a continuation token (Azure DevOps builds).
    var nextCursor: String?

    var hasMore: Bool { nextCursor != nil }

    static var empty: CodePage { CodePage(items: [], nextCursor: nil) }
}

enum CodeBrowsingPaging {
    /// Items asked per page (commits, runs).
    static let pageSize = 30
}

// MARK: - Ref

/// What a ref names: a branch or a tag.
enum CodeRefKind: String, Codable, Hashable, Sendable {
    case branch
    case tag
}

/// A branch or a tag, by its short name ("main", "v2.6.0"). What the
/// repository home shows and the screens it opens read: GitHub and GitLab
/// take a tag name wherever they take a branch name; Azure DevOps needs to
/// know (`refs/tags/`, `versionType=tag`).
struct CodeRef: Hashable, Sendable, Codable {
    /// Without `refs/heads/` / `refs/tags/`.
    let name: String
    let kind: CodeRefKind

    init(name: String, kind: CodeRefKind) {
        self.name = name
        self.kind = kind
    }

    static func branch(_ name: String) -> CodeRef { CodeRef(name: name, kind: .branch) }
    static func tag(_ name: String) -> CodeRef { CodeRef(name: name, kind: .tag) }

    var isTag: Bool { kind == .tag }

    /// The name when it's a branch; `nil` for a tag.
    var branchName: String? { kind == .branch ? name : nil }

    /// "refs/heads/main", "refs/tags/v2.6.0".
    var fullName: String {
        switch kind {
        case .branch: return "refs/heads/\(name)"
        case .tag:    return "refs/tags/\(name)"
        }
    }
}

// MARK: - Branch

/// A branch of a repository, with its tip commit.
struct CodeBranch: Codable, Identifiable, Hashable, Sendable {
    /// Without `refs/heads/` ("feature/projects").
    let name: String
    /// The tip commit.
    var commitSHA: String?
    /// The repository's default branch.
    var isDefault: Bool
    /// GitHub / GitLab protected branch, Azure DevOps locked branch.
    var isProtected: Bool
    /// The tip commit's author (name as the host shows it), when the host
    /// says (GitHub: only the first `branchDetailLimit` branches).
    var lastCommitAuthor: String?
    /// The tip commit's author login (GitHub) or e-mail (GitLab, Azure
    /// DevOps): tells "Yours" apart.
    var lastCommitAuthorLogin: String?
    var lastCommitDate: Date?
    var lastCommitTitle: String?
    /// Commits ahead of / behind the default branch, when the host says
    /// (Azure DevOps branch stats).
    var aheadCount: Int?
    var behindCount: Int?
    var webURL: URL?

    var id: String { name }

    /// The tip commit was authored by `user` (login, display name or, on
    /// Azure DevOps, the identity id), case-insensitively.
    func isAuthored(by user: CodeHostUser) -> Bool {
        let keys = Set([user.login, user.displayName, user.id].compactMap { $0?.lowercased() }.filter { !$0.isEmpty })
        return [lastCommitAuthor, lastCommitAuthorLogin].compactMap { $0?.lowercased() }.contains { keys.contains($0) }
    }

    /// The default branch first, then by tip commit date (newest first),
    /// then by name.
    static func sorted(_ branches: [CodeBranch]) -> [CodeBranch] {
        branches.sorted { lhs, rhs in
            if lhs.isDefault != rhs.isDefault { return lhs.isDefault }
            let lhsDate = lhs.lastCommitDate ?? .distantPast
            let rhsDate = rhs.lastCommitDate ?? .distantPast
            if lhsDate != rhsDate { return lhsDate > rhsDate }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }
}

// MARK: - Commit detail

/// One commit with its full message and the files it changed.
struct CodeCommitDetail: Codable, Identifiable, Hashable, Sendable {
    /// SHA, first line, author, date and web page.
    var commit: CodeCommit
    /// The full message (first line included).
    var message: String
    /// GitHub login of the author, when the commit is linked to an account.
    var authorLogin: String?
    var authorEmail: String?
    /// Full SHAs; two or more for a merge commit, none for a root commit.
    var parentSHAs: [String]
    var files: [CodeFileChange]
    /// The host lists more files than were read (GitHub: over 300).
    var filesTruncated: Bool = false

    var id: String { commit.sha }
    var sha: String { commit.sha }

    /// The message after its first line, trimmed; `nil` when there's none.
    var body: String? {
        let lines = message.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        guard lines.count == 2 else { return nil }
        let rest = lines[1].trimmingCharacters(in: .whitespacesAndNewlines)
        return rest.isEmpty ? nil : rest
    }

    /// Lines added over every file that says (Azure DevOps doesn't).
    var additions: Int { files.compactMap(\.additions).reduce(0, +) }
    var deletions: Int { files.compactMap(\.deletions).reduce(0, +) }
    /// Every file has its line counts.
    var hasLineCounts: Bool { files.allSatisfy { $0.additions != nil && $0.deletions != nil } }
}

/// How a commit changed a file.
enum CodeFileChangeKind: String, Codable, Hashable, Sendable {
    case added, modified, deleted, renamed

    /// The letter the file list shows ("A", "M", "D", "R"), the same in
    /// every language (git's own).
    var letter: String {
        switch self {
        case .added:    return "A"
        case .modified: return "M"
        case .deleted:  return "D"
        case .renamed:  return "R"
        }
    }
}

/// One file a commit changed.
struct CodeFileChange: Codable, Identifiable, Hashable, Sendable {
    /// The path after the commit ("StackConnect/App/App.swift"), no leading
    /// slash. The path before it for a deleted file.
    let path: String
    /// The path before a rename.
    var previousPath: String?
    var kind: CodeFileChangeKind
    /// Lines added / removed; `nil` when the host doesn't say (Azure DevOps).
    var additions: Int?
    var deletions: Int?
    /// The unified diff of the file (hunks, GitHub `patch` / GitLab
    /// `diff`); `nil` when the host left it out (binary, too large) or never
    /// sends it (Azure DevOps: computed on device from the contents).
    var patch: String?
    var isBinary: Bool = false
    /// The host (or the app's cap) left the diff out for its size.
    var isTooLarge: Bool = false
    /// Azure DevOps: the blob after / before the commit, to read the
    /// contents the diff is computed from.
    var objectId: String?
    var previousObjectId: String?
    /// Azure DevOps pull request files only: the change's
    /// `changeTrackingId` in the pull request's iterations, what a line
    /// comment's thread context refers to (`CodePullRequestReading`).
    var changeTrackingId: Int? = nil

    var id: String { path }

    /// "App.swift".
    var fileName: String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    /// "StackConnect/App", empty at the root.
    var directory: String {
        let components = path.split(separator: "/")
        return components.dropLast().joined(separator: "/")
    }
}

// MARK: - Diff

/// One file's diff, as hunks of lines with their old / new line numbers.
struct CodeDiff: Hashable, Sendable {
    var hunks: [CodeDiffHunk]
    var isBinary: Bool = false
    /// Over the size cap (`CodeLineDiff.maxBytes` / `maxLines`) or left out
    /// by the host: no hunks.
    var isTooLarge: Bool = false

    var additions: Int { hunks.reduce(0) { $0 + $1.lines.filter { $0.kind == .added }.count } }
    var deletions: Int { hunks.reduce(0) { $0 + $1.lines.filter { $0.kind == .removed }.count } }
    /// Nothing to show: no hunks (an empty file, a rename only).
    var isEmpty: Bool { hunks.isEmpty }

    static let binary = CodeDiff(hunks: [], isBinary: true)
    static let tooLarge = CodeDiff(hunks: [], isTooLarge: true)
}

/// A hunk: "@@ -41,12 +41,20 @@ struct ProjectDashboardLayout" and its lines.
struct CodeDiffHunk: Hashable, Sendable, Identifiable {
    var oldStart: Int
    var oldCount: Int
    var newStart: Int
    var newCount: Int
    /// The text after the second "@@" (the enclosing function or type),
    /// when there is one.
    var section: String?
    var lines: [CodeDiffLine]

    var id: String { "\(oldStart),\(oldCount)+\(newStart),\(newCount)" }

    /// "@@ -41,12 +41,20 @@ struct ProjectDashboardLayout".
    var header: String {
        let range = "@@ -\(oldStart),\(oldCount) +\(newStart),\(newCount) @@"
        guard let section, !section.isEmpty else { return range }
        return "\(range) \(section)"
    }
}

struct CodeDiffLine: Hashable, Sendable {
    enum Kind: String, Hashable, Sendable {
        case context, added, removed
    }

    var kind: Kind
    /// The line's number before the commit; `nil` for an added line.
    var oldNumber: Int?
    /// The line's number after the commit; `nil` for a removed line.
    var newNumber: Int?
    /// Without the leading " ", "+" or "-" and without the line break.
    var text: String
}

// MARK: - Runs list

/// The runs list's filters (Runs board: All / Failed / Running / Mine, and
/// a branch).
struct CodeRunFilter: Hashable, Sendable {
    /// Without `refs/heads/` / `refs/tags/`; `nil` for every branch. A tag
    /// name when `refKind` is `.tag`.
    var branch: String?
    /// What `branch` names: Azure DevOps filters builds on
    /// `refs/heads/<branch>` or `refs/tags/<tag>`; GitHub (`branch`) and
    /// GitLab (`ref`) take either name as is.
    var refKind: CodeRefKind = .branch
    var status: CodeRunStatusFilter?
    /// "Mine": only the runs this user triggered — GitHub `actor` (login),
    /// GitLab `username`, Azure DevOps `requestedFor` (the identity id; by
    /// display name when there is none).
    var requestedBy: CodeHostUser?
    /// Only the runs of this commit (full SHA): GitHub `head_sha`, GitLab
    /// `sha`, Azure DevOps on device (`sourceVersion`, the builds API has no
    /// such filter).
    var commitSHA: String?

    init(branch: String? = nil, refKind: CodeRefKind = .branch, status: CodeRunStatusFilter? = nil,
         requestedBy: CodeHostUser? = nil, commitSHA: String? = nil) {
        self.branch = branch
        self.refKind = refKind
        self.status = status
        self.requestedBy = requestedBy
        self.commitSHA = commitSHA
    }

    static let all = CodeRunFilter()

    /// The runs of `ref` (a branch or a tag).
    init(ref: CodeRef?, status: CodeRunStatusFilter? = nil, requestedBy: CodeHostUser? = nil, commitSHA: String? = nil) {
        self.init(branch: ref?.name, refKind: ref?.kind ?? .branch, status: status, requestedBy: requestedBy, commitSHA: commitSHA)
    }

    /// The branch or tag the runs are of; `nil` for every ref.
    var ref: CodeRef? {
        branch.map { CodeRef(name: $0, kind: refKind) }
    }

    /// `run` passes every filter (the fake data mode and the hosts' filters
    /// the API can't apply).
    func matches(_ run: CodePipelineRun) -> Bool {
        if let branch, run.branch != branch { return false }
        if let status, !status.matches(run.status) { return false }
        if let requestedBy, !Self.isTriggered(run, by: requestedBy) { return false }
        if let commitSHA, !Self.isRun(run, of: commitSHA) { return false }
        return true
    }

    static func isTriggered(_ run: CodePipelineRun, by user: CodeHostUser) -> Bool {
        guard let author = run.author?.lowercased() else { return false }
        return [user.login, user.displayName].compactMap { $0?.lowercased() }.contains(author)
    }

    /// `run` built `sha` (case-insensitive; a short SHA matches its prefix).
    static func isRun(_ run: CodePipelineRun, of sha: String) -> Bool {
        guard let runSHA = run.commitSHA?.lowercased(), !sha.isEmpty else { return false }
        return runSHA.hasPrefix(sha.lowercased())
    }
}

enum CodeRunStatusFilter: String, Hashable, Sendable, CaseIterable {
    case failed
    /// Running or queued (GitHub `in_progress` + `queued`, GitLab `running`
    /// + `pending`, Azure DevOps `inProgress,notStarted`). GitHub and GitLab
    /// filter on one status: both are read (one page of 100 each, live runs
    /// are few) and merged, without a next page.
    case inProgress

    func matches(_ status: CodePipelineStatus) -> Bool {
        switch self {
        case .failed:     return status == .failed
        case .inProgress: return status == .running || status == .queued
        }
    }
}

/// What started a run. Tolerant decoding (it's cached with the run): an
/// unknown raw value reads as `.other`.
enum CodePipelineTrigger: String, Codable, Hashable, Sendable {
    case push
    case pullRequest
    /// Run by hand: GitHub `workflow_dispatch`, GitLab `web`, Azure DevOps
    /// `manual`.
    case manual
    case schedule
    case other

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CodePipelineTrigger(rawValue: raw) ?? .other
    }
}

extension CodePipelineStatus {

    /// One status for the runs of a commit (several workflows): failed
    /// wins, then live, then succeeded; `nil` when there are none.
    static func combined(_ statuses: [CodePipelineStatus]) -> CodePipelineStatus? {
        guard !statuses.isEmpty else { return nil }
        if statuses.contains(.failed) { return .failed }
        if statuses.contains(.running) { return .running }
        if statuses.contains(.queued) { return .queued }
        if statuses.contains(.cancelled) { return .cancelled }
        if statuses.contains(.succeeded) { return .succeeded }
        if statuses.contains(.neutral) { return .neutral }
        return .skipped
    }

    /// The combined status of each commit among `runs` (the latest run of
    /// each workflow per commit), keyed by full SHA, for the SHAs in `shas`.
    static func perCommit(_ runs: [CodePipelineRun], shas: [String]) -> [String: CodePipelineStatus] {
        let wanted = Set(shas.map { $0.lowercased() })
        var latest: [String: [String: CodePipelineRun]] = [:]
        for run in runs {
            guard let sha = run.commitSHA?.lowercased(), wanted.contains(sha) else { continue }
            let workflow = run.workflowId ?? run.name ?? "pipeline"
            if let current = latest[sha]?[workflow],
               (current.startedAt ?? .distantPast) >= (run.startedAt ?? .distantPast) {
                continue
            }
            latest[sha, default: [:]][workflow] = run
        }
        var result: [String: CodePipelineStatus] = [:]
        for sha in shas {
            if let runs = latest[sha.lowercased()], let status = combined(runs.values.map(\.status)) {
                result[sha] = status
            }
        }
        return result
    }
}

// MARK: - CI writes

/// Whether the account's token may restart, cancel or run pipelines.
enum CodeHostWriteAccess: String, Codable, Hashable, Sendable {
    /// The host can't tell before a write: the call decides (a 403 is
    /// `.missingScope`).
    case unknown
    /// Known to only read (GitHub classic token without `repo`, GitLab
    /// `read_api`): the "This token only reads" sheet opens before the call.
    case readOnly
    case canWrite
}

/// A workflow (GitHub), the project's pipeline (GitLab) or a pipeline
/// definition (Azure DevOps) that can be run by hand, with its inputs.
struct CodeWorkflow: Codable, Identifiable, Hashable, Sendable {
    /// GitHub workflow id, Azure DevOps pipeline id; GitLab "pipeline" (one
    /// per project).
    let id: String
    var name: String
    /// ".github/workflows/release.yml", "azure-pipelines.yml",
    /// ".gitlab-ci.yml".
    var path: String?
    var inputs: [CodeWorkflowInput]
    var webURL: URL?
    /// It takes free-form variables (GitLab pipeline variables, Azure DevOps
    /// variables settable at queue time): the run sheet adds key / value
    /// rows, sent with the inputs.
    var acceptsVariables = false
}

/// One input of a runnable workflow: GitHub `workflow_dispatch.inputs`,
/// GitLab `spec:inputs` / variables, Azure DevOps runtime `parameters`.
struct CodeWorkflowInput: Codable, Identifiable, Hashable, Sendable {
    enum Kind: String, Codable, Hashable, Sendable {
        /// Free text (environments too).
        case string
        /// One of `options`.
        case choice
        case boolean
        /// A number (GitHub `type: number`), typed as text.
        case number
    }

    let name: String
    var summary: String?
    var kind: Kind
    var defaultValue: String?
    /// The values of a `.choice`; empty otherwise.
    var options: [String] = []
    var isRequired: Bool

    var id: String { name }

    /// `value` (or the default) is acceptable: present when required, one
    /// of the options for a choice, "true" / "false" for a boolean.
    func accepts(_ value: String?) -> Bool {
        let resolved = (value?.isEmpty == false ? value : defaultValue) ?? ""
        if resolved.isEmpty { return !isRequired }
        switch kind {
        case .string:  return true
        case .choice:  return options.contains(resolved)
        case .boolean: return resolved == "true" || resolved == "false"
        case .number:  return Double(resolved.trimmingCharacters(in: .whitespaces)) != nil
        }
    }
}
