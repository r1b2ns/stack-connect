import Foundation

// MARK: - Repository

/// A source repository of a code host account, normalized across GitHub,
/// GitLab and Azure DevOps (plan `projects.md` §9, phase 5). Persisted in the
/// account's repository cache (`CodeRepositoryListCache`), never with a token.
struct CodeRepository: Codable, Identifiable, Hashable, Sendable {
    let host: CodeHostKind
    /// The host's own identifier: GitHub's numeric id, GitLab's project id,
    /// Azure DevOps' repository GUID. GitLab and Azure DevOps API calls use it.
    let externalId: String
    /// The full path as the host names it: "owner/name" (GitHub),
    /// "group/subgroup/name" (GitLab), "organization/project/repository"
    /// (Azure DevOps).
    let fullPath: String
    let name: String
    /// The branch name without `refs/heads/` ("main"). `nil` for an empty
    /// repository.
    var defaultBranch: String?
    var webURL: URL?
    var visibility: CodeRepositoryVisibility
    var lastActivityAt: Date?
    var summary: String?

    /// Stable across hosts and accounts of the same host.
    var id: String { "\(host.rawValue):\(fullPath)" }

    /// `id` folded for comparisons. Azure DevOps names (organization,
    /// project, repository) ignore case, and the organization is what the
    /// person typed in accounts added before it was canonicalized
    /// (`CodeHostInput.canonicalOrganization`): "azureDevOps:CONTOSO/…" and
    /// "azureDevOps:contoso/…" are one repository. Other hosts' ids come
    /// from their APIs and are compared as they are.
    static func comparableId(_ id: String) -> String {
        id.hasPrefix("\(CodeHostKind.azureDevOps.rawValue):") ? id.lowercased() : id
    }

    /// Whether two `id`s name the same repository (`comparableId`).
    static func isSameId(_ lhs: String, _ rhs: String) -> Bool {
        lhs == rhs || comparableId(lhs) == comparableId(rhs)
    }

    /// The `RecordAnnotation.storageKey` of a repository's favorite and
    /// archived flags (`CodeRepositoryAnnotationStore`). A repository isn't a
    /// `NormalizedRecord` (it lives in its account's `CodeRepositoryListCache`),
    /// but its annotations share the annotation store, apart from the cache,
    /// so a sync or a cache purge never wipes them. Must never change once
    /// shipped.
    static let storageKey = "code.repository"

    /// The annotation's record id: `id` scoped by the account ("<accountId>.
    /// github:owner/name"), since two accounts of the same host see the same
    /// `id` and each keeps its own flags.
    func annotationRecordId(accountId: String) -> String {
        "\(accountId).\(id)"
    }

    /// "owner" / "group/subgroup" / "organization/project": everything before
    /// the name.
    var namespace: String {
        let components = fullPath.split(separator: "/")
        return components.dropLast().joined(separator: "/")
    }
}

enum CodeRepositoryVisibility: String, Codable, Hashable, Sendable {
    case `public`
    case `private`
    /// GitLab and GitHub Enterprise: visible to every signed-in user.
    case `internal`
}

// MARK: - Pipeline run

/// Where a pipeline run is.
///
/// Persisted in caches (Today snapshot, repository list cache): decoding is
/// tolerant, an unknown raw value (written by a newer version) reads as
/// `.queued` instead of failing the whole cache.
enum CodePipelineState: String, Codable, Hashable, Sendable {
    case queued
    case running
    case completed

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CodePipelineState(rawValue: raw) ?? .queued
    }
}

/// How a completed run ended. Tolerant decoding like `CodePipelineState`:
/// an unknown raw value reads as `.neutral`.
enum CodePipelineConclusion: String, Codable, Hashable, Sendable {
    case succeeded
    case failed
    case cancelled
    case skipped
    /// Neither green nor red: GitHub `neutral` / `action_required`, GitLab
    /// `manual`, Azure DevOps `partiallySucceeded`.
    case neutral

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CodePipelineConclusion(rawValue: raw) ?? .neutral
    }
}

/// The latest CI run of a branch: a GitHub Actions workflow run, a GitLab
/// pipeline or an Azure DevOps build.
struct CodePipelineRun: Codable, Identifiable, Hashable, Sendable {
    let id: String
    /// The workflow / definition name, when the host gives one.
    var name: String?
    var branch: String?
    var commitSHA: String?
    var state: CodePipelineState
    /// `nil` until `state` is `.completed`.
    var conclusion: CodePipelineConclusion?
    /// The host's own words, kept for the detail ("in_progress", "manual").
    var rawStatus: String
    var startedAt: Date?
    var finishedAt: Date?
    var webURL: URL?
    /// The workflow / definition the run belongs to, stable across runs
    /// (GitHub `workflow_id`, Azure DevOps definition id; GitLab has none):
    /// groups runs to tell a failure from one fixed by a later run.
    var workflowId: String? = nil
    /// What triggered it, in people's words: the commit's first line (GitHub
    /// `display_title`, Azure DevOps `triggerInfo.ci.message`), when the
    /// host gives it.
    var title: String? = nil
    /// Who triggered it (GitHub `actor.login`, GitLab `user.username`, Azure
    /// DevOps `requestedFor.displayName`), when the host gives it.
    var author: String? = nil
    /// The number people see ("#812"): GitHub `run_number`, GitLab `iid`,
    /// Azure DevOps `buildNumber`, when the host gives it (code navigation;
    /// caches written before it existed decode without it).
    var runNumber: String? = nil
    /// What started it (push, pull request, by hand, schedule), when the
    /// host says.
    var trigger: CodePipelineTrigger? = nil
    /// The pull / merge request it ran for ("PR #121"): GitHub
    /// `pull_requests[0].number`, GitLab's `refs/merge-requests/<iid>/…`
    /// ref, Azure DevOps `triggerInfo["pr.number"]`, when the host says.
    var pullRequestNumber: Int? = nil
    /// GitHub: the workflow file the run ran (`path`,
    /// ".github/workflows/ci.yml"), read at the run's commit to list the jobs
    /// not created yet. `nil` elsewhere and in older caches.
    var workflowPath: String? = nil

    /// The one status a pill shows.
    var status: CodePipelineStatus {
        CodePipelineStatus(state: state, conclusion: conclusion)
    }

    /// Queued or running: polled while Today is on screen.
    var isLive: Bool { state != .completed }

    /// The key runs of the same workflow on the same branch share
    /// ("<workflow>.<branch>"): the workflow id, else its name.
    var workflowBranchKey: String {
        "\(workflowId ?? name ?? "pipeline").\(branch ?? "-")"
    }
}

/// `CodePipelineRun.status`: state and conclusion folded into one value.
/// Tolerant decoding: an unknown raw value reads as `.neutral`.
enum CodePipelineStatus: String, Codable, Hashable, Sendable {
    case queued, running, succeeded, failed, cancelled, skipped, neutral

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CodePipelineStatus(rawValue: raw) ?? .neutral
    }

    init(state: CodePipelineState, conclusion: CodePipelineConclusion?) {
        switch state {
        case .queued:  self = .queued
        case .running: self = .running
        case .completed:
            switch conclusion {
            case .succeeded?: self = .succeeded
            case .failed?:    self = .failed
            case .cancelled?: self = .cancelled
            case .skipped?:   self = .skipped
            case .neutral?, nil: self = .neutral
            }
        }
    }
}

// MARK: - Pipeline job

/// Why a job that hasn't started (`state == .queued`) isn't queued yet
/// (plan `code-navigation.md`: every stage and job of a run is shown,
/// including the ones not started yet). `nil` on a job just queued.
///
/// Tolerant decoding: an unknown raw value reads as `.previousStage`.
enum CodePipelineJobHold: String, Codable, Hashable, Sendable {
    /// Waits for an earlier stage, or for the jobs it needs: GitLab
    /// `created`, an Azure DevOps job of a stage not started, a GitHub job
    /// of the workflow file not created yet.
    case previousStage
    /// Waits for someone to start or approve it: GitLab `manual`, an Azure
    /// DevOps stage behind an approval check.
    case manualApproval

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CodePipelineJobHold(rawValue: raw) ?? .previousStage
    }
}

/// One job of a pipeline run: a GitHub Actions job (with its steps), a
/// GitLab job or bridge (with its stage) or an Azure DevOps timeline `Job`
/// record (with its `Task` records as steps and its stage). Jobs not started
/// yet are listed too, `queued` with a `hold` (GitHub: from the workflow
/// file). Loaded on demand by the run detail; never part of the sync.
struct CodePipelineJob: Codable, Identifiable, Hashable, Sendable {
    /// The host's job id (GitHub, GitLab) or timeline record id (Azure DevOps).
    let id: String
    /// The run it belongs to (Azure DevOps reads logs through the build).
    let runId: String
    var name: String
    /// The GitLab stage or Azure DevOps stage it runs in; `nil` on GitHub.
    var stage: String?
    var state: CodePipelineState
    var conclusion: CodePipelineConclusion?
    var rawStatus: String
    var startedAt: Date?
    var finishedAt: Date?
    var webURL: URL?
    /// In order; empty on GitLab (a job has no steps there).
    var steps: [CodePipelineStep] = []
    /// GitLab `allow_failure`: its failure doesn't fail the run.
    var allowsFailure: Bool = false
    /// Why a queued job isn't running yet; `nil` when it's just queued (or
    /// it started).
    var hold: CodePipelineJobHold? = nil
    /// GitHub: the names of the jobs it needs (`needs:` of the workflow
    /// file), for "runs after …". `nil` on hosts with stages.
    var waitsFor: [String]? = nil
    /// The host has no such job yet: listed from the workflow file (GitHub)
    /// or the timeline's phase / stage (Azure DevOps). It has no log.
    var isPlaceholder: Bool? = nil
    /// GitHub: the run attempt the job belongs to (`run_attempt`). `nil`
    /// elsewhere and in older caches.
    var attempt: Int? = nil

    var status: CodePipelineStatus {
        CodePipelineStatus(state: state, conclusion: conclusion)
    }

    /// The first failed step, the one whose log the run detail shows.
    var failingStep: CodePipelineStep? {
        steps.first { $0.conclusion == .failed }
    }
}

/// One step of a job: a GitHub Actions step or an Azure DevOps `Task`.
struct CodePipelineStep: Codable, Hashable, Sendable {
    /// GitHub's step `number` (1-based, what the step log endpoint takes);
    /// the record's `order` on Azure DevOps.
    let number: Int
    var name: String
    var state: CodePipelineState
    var conclusion: CodePipelineConclusion?
    /// Azure DevOps: the step's log id (`log.id`), when it has one.
    var logId: String? = nil
    /// Azure DevOps: the step's error messages (`issues[type == error]`),
    /// which usually already say why it failed.
    var errorMessages: [String] = []

    var status: CodePipelineStatus {
        CodePipelineStatus(state: state, conclusion: conclusion)
    }
}

// MARK: - Pull / merge request

/// An open GitHub pull request, GitLab merge request or Azure DevOps pull
/// request.
struct CodePullRequest: Codable, Identifiable, Hashable, Sendable {
    /// The number people see: GitHub `number`, GitLab `iid`, Azure DevOps
    /// `pullRequestId`.
    let number: Int
    var title: String
    var author: String?
    var createdAt: Date?
    var webURL: URL?
    var isDraft: Bool
    var sourceBranch: String?
    var targetBranch: String?
    /// Who is asked to review and hasn't yet: GitHub `requested_reviewers`
    /// logins, GitLab `reviewers` usernames, Azure DevOps reviewers' identity
    /// ids without a vote (teams left out). `nil` when the host wasn't asked
    /// (caches written before it existed).
    var requestedReviewers: [String]? = nil
    /// The source branch's head commit (GitHub `head.sha`, GitLab `sha`,
    /// Azure DevOps `lastMergeSourceCommit`), for the list's CI dot. `nil`
    /// when unknown (caches written before it existed).
    var headSHA: String? = nil
    /// How it left the open list (the list's Closed chip); `nil` while open.
    var closure: CodePullRequestClosure? = nil
    /// When it was merged or closed.
    var closedAt: Date? = nil

    var id: Int { number }

    /// `user` is asked to review it (by login, or by identity id on Azure
    /// DevOps).
    func awaitsReview(from user: CodeHostUser) -> Bool {
        guard let reviewers = requestedReviewers else { return false }
        let keys = Set([user.login.lowercased()] + [user.id?.lowercased()].compactMap { $0 })
        return reviewers.contains { keys.contains($0.lowercased()) }
    }
}

/// How a pull / merge request left the open list.
enum CodePullRequestClosure: String, Codable, Hashable, Sendable {
    case merged
    /// Closed (GitHub, GitLab) or abandoned (Azure DevOps) without merging.
    case closed
}

/// How many pull / merge requests are open, read from a single page.
struct CodePullRequestCount: Codable, Hashable, Sendable {
    /// The size of the one page read.
    static let pageSize = 100

    let count: Int
    /// The page was full (or the host said there's another): at least
    /// `count`, shown as "100+".
    var isLowerBound: Bool

    /// The count of one page of `pageSize`: a lower bound when the page is
    /// full or the host names a next page.
    static func page(count: Int, hasNextPage: Bool = false) -> CodePullRequestCount {
        CodePullRequestCount(count: count, isLowerBound: hasNextPage || count >= pageSize)
    }

    /// "12", or "100+" for a lower bound.
    var text: String {
        Self.text(count, isLowerBound: isLowerBound)
    }

    static func text(_ count: Int, isLowerBound: Bool) -> String {
        isLowerBound ? "\(count)+" : "\(count)"
    }
}

// MARK: - Tag and commit

struct CodeTag: Codable, Identifiable, Hashable, Sendable {
    /// Without `refs/tags/` ("v2.6.0").
    let name: String
    /// The commit the tag points to (peeled for annotated tags).
    var commitSHA: String?
    /// When the host gives it (GitLab; the Tags screen also reads the tip
    /// commit of the first tags on GitHub and Azure DevOps); `nil` otherwise.
    var date: Date?

    // The Tags screen only (`CodeHostBrowsing.tagList(in:)`, plan
    // `code-navigation.md`); the sync's `tags(in:)` leaves them out. Optional,
    // so snapshots stored before them still decode.

    /// The first line of the tagged commit's message, when known.
    var commitTitle: String?
    /// The tagged commit's author, when known.
    var commitAuthor: String?
    /// An annotated tag's message (GitLab), trimmed; `nil` for a lightweight
    /// tag or when the host doesn't list it.
    var message: String?
    /// A release is attached to the tag (GitHub releases, GitLab `release`);
    /// `nil` when the host can't tell (Azure DevOps).
    var hasRelease: Bool?
    /// The tag's page on its host.
    var webURL: URL?

    var id: String { name }

    /// The tags with a date first, newest first; then the others by name,
    /// highest version first (`localizedStandardCompare` reads the numbers:
    /// v2.10.0 before v2.9.0).
    static func sorted(_ tags: [CodeTag]) -> [CodeTag] {
        tags.sorted { lhs, rhs in
            switch (lhs.date, rhs.date) {
            case let (left?, right?) where left != right:
                return left > right
            case (.some, nil):
                return true
            case (nil, .some):
                return false
            default:
                return isHigherVersion(lhs.name, than: rhs.name)
            }
        }
    }

    /// Name order for tags without a date: numbers read as numbers, highest
    /// first.
    static func isHigherVersion(_ lhs: String, than rhs: String) -> Bool {
        lhs.localizedStandardCompare(rhs) == .orderedDescending
    }
}

struct CodeCommit: Codable, Identifiable, Hashable, Sendable {
    let sha: String
    /// The first line of the message.
    var title: String
    var author: String?
    var date: Date?
    var webURL: URL?

    var id: String { sha }
}

// MARK: - Web pages

/// The web pages a code host's JSON names (`html_url`, `web_url`,
/// `remoteUrl`, `_links.web.href`): kept only as http(s) URLs with a host, so
/// the app never opens `tel:`, `sms:`, `javascript:` or another app's custom
/// scheme from what a host (or anything posing as one) answered.
enum CodeHostWebURL {

    /// `raw` as an http(s) URL with a host, else `nil`.
    static func parse(_ raw: String?) -> URL? {
        guard let raw else { return nil }
        return sanitized(URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)))
    }

    /// `url` when it is an http(s) URL with a host, else `nil`.
    static func sanitized(_ url: URL?) -> URL? {
        guard let url, isWebPage(url) else { return nil }
        return url
    }

    static func isWebPage(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host, !host.isEmpty else { return false }
        return true
    }
}

// MARK: - User

/// Who the token belongs to, read when the token is validated.
struct CodeHostUser: Codable, Hashable, Sendable {
    /// The login (GitHub, GitLab) or the organization (Azure DevOps).
    let login: String
    var displayName: String?
    /// Azure DevOps: the token owner's identity id (`connectionData`), what
    /// a pull request's reviewers are keyed by. GitLab: the numeric user id
    /// (`GET /user`), sent to the push relay. `nil` on GitHub.
    var id: String? = nil

    /// The account name the wizard proposes.
    var suggestedAccountName: String {
        guard let displayName, !displayName.isEmpty else { return login }
        return displayName
    }
}

// MARK: - Host

extension CodeHostKind {

    /// The account provider of this host.
    var providerType: ProviderType {
        switch self {
        case .github:      return .github
        case .gitlab:      return .gitlab
        case .azureDevOps: return .azureDevOps
        }
    }

    var displayName: String {
        switch self {
        case .github:      return "GitHub"
        case .gitlab:      return "GitLab"
        case .azureDevOps: return "Azure DevOps"
        }
    }

    /// "Pull Requests" or "Merge Requests", the host's own word.
    var pullRequestsTitle: String {
        switch self {
        case .gitlab:
            return String(localized: "Merge Requests", comment: "Code host: GitLab's name for pull requests (section title).")
        case .github, .azureDevOps:
            return String(localized: "Pull Requests", comment: "Code host: GitHub and Azure DevOps pull requests (section title).")
        }
    }
}
