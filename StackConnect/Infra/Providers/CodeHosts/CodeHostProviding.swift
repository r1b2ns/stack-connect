import Foundation

/// One code host account, read-only (plan `projects.md` §9, phase 5): the
/// repositories the token reaches and, per repository, its CI, open pull /
/// merge requests, tags and commits, normalized across hosts. One adapter per
/// host: `GitHubCodeHostProvider` (REST v3, Actions), `GitLabCodeHostProvider`
/// (REST v4, pipelines, merge requests), `AzureDevOpsCodeHostProvider` (REST
/// 7.1, Git repositories, builds). Nothing is ever written to a host.
///
/// Every method throws `CodeHostError`.
protocol CodeHostProviding: Sendable {
    var host: CodeHostKind { get }

    /// Validates the token: who it belongs to. Fails with `.invalidToken`,
    /// `.missingScope`, `.organizationNotFound` (Azure DevOps),
    /// `.instanceNotFound` (GitLab) or a network error.
    func currentUser() async throws -> CodeHostUser

    /// Every repository the token reaches (all pages), most recently active
    /// first.
    func repositories() async throws -> [CodeRepository]

    /// The latest CI run of `branch` (the default branch when `nil`), or
    /// `nil` when there is none.
    func latestPipelineRun(in repository: CodeRepository, branch: String?) async throws -> CodePipelineRun?

    /// The latest CI run of `ref`, a branch or a tag (the default branch
    /// when `nil`). The default passes the ref's name as the branch (GitHub
    /// and GitLab filter a tag's runs by its name); Azure DevOps reads
    /// `refs/tags/` for a tag.
    func latestPipelineRun(in repository: CodeRepository, ref: CodeRef?) async throws -> CodePipelineRun?

    /// The open pull / merge requests, newest first.
    func openPullRequests(in repository: CodeRepository) async throws -> [CodePullRequest]

    /// How many pull / merge requests are open, from one request (rows and
    /// widgets only show the number): exact when the host says or the page
    /// isn't full, else a lower bound ("100+").
    func openPullRequestCount(in repository: CodeRepository) async throws -> CodePullRequestCount

    /// The tags (first pages), as the host orders them.
    func tags(in repository: CodeRepository) async throws -> [CodeTag]

    /// The commits after `sinceTag` up to `untilTag` (newest first). Without
    /// `sinceTag`, the latest commits up to `untilTag`; without `untilTag`,
    /// up to the default branch.
    func commits(in repository: CodeRepository, since sinceTag: String?, until untilTag: String?) async throws -> [CodeCommit]

    // MARK: Today (plan `today.md` §6.3)

    /// The CI runs of every branch started (GitHub, Azure DevOps) or updated
    /// (GitLab) since `since`, newest first, one page. GitLab's list lacks
    /// times and users: the adapter reads the details of the runs Today can
    /// show (the latest per branch and the live ones), capped.
    func recentPipelineRuns(in repository: CodeRepository, since: Date) async throws -> [CodePipelineRun]

    /// One run by id (polling a live run: GitHub lists runs by creation date
    /// only). `nil` when the host no longer has it.
    func pipelineRun(id: String, in repository: CodeRepository) async throws -> CodePipelineRun?

    /// The jobs of `run` (latest attempt), in the host's order, with their
    /// steps (GitHub, Azure DevOps) or stage (GitLab, Azure DevOps).
    func pipelineJobs(of run: CodePipelineRun, in repository: CodeRepository) async throws -> [CodePipelineJob]

    /// The last lines (`CodeHostLogExcerpt.lineCount`) of `job`'s failing
    /// step (or of the job's log when the host has no steps), cleaned of
    /// timestamps, colours and markers; `nil` when there is no log. Never
    /// stored.
    func failingLogExcerpt(of job: CodePipelineJob, in repository: CodeRepository) async throws -> String?

    // MARK: Today, activity (plan `today.md` §10 phase 3)

    /// The comments on pull / merge requests created since `since`, newest
    /// first. GitHub: conversation and review comments of the repository
    /// (conversation ones on issues left out). GitLab: the notes of the
    /// merge requests updated since `since` (capped; system notes left
    /// out). Azure DevOps has no "updated since": the threads of the active
    /// `pullRequests` (the stored list, capped; system comments left out).
    func pullRequestComments(in repository: CodeRepository, since: Date, pullRequests: [CodePullRequest]) async throws -> [CodeComment]

    /// What happened on the repository since `since` (pushes, merges, opened
    /// pull requests, tags, releases), newest first. GitHub: the repository's
    /// events (trimmed payloads: pushes without a commit count, pull request
    /// titles often missing). GitLab: the project's events (`after` takes a
    /// date only; filtered by time here). Azure DevOps: the pushes and the
    /// pull requests completed since `since`.
    func activity(in repository: CodeRepository, since: Date) async throws -> [CodeActivityEvent]
}

// MARK: - Errors

/// What can go wrong talking to a code host, with a message for people.
enum CodeHostError: Error, Equatable, Sendable {
    /// 401: the token is wrong, expired or revoked.
    case invalidToken
    /// 403: the token works but lacks a permission / scope.
    case missingScope
    /// Azure DevOps: the organization doesn't exist (or the token can't see it).
    case organizationNotFound
    /// GitLab: nothing answers as GitLab at the instance URL.
    case instanceNotFound
    /// 404 on a repository call.
    case notFound
    /// 429, or GitHub's 403 with no requests left. `retryAfter` in seconds
    /// when the host said.
    case rateLimited(retryAfter: TimeInterval?)
    case offline
    /// Any other HTTP failure.
    case server(statusCode: Int)
    /// The answer wasn't what the host documents.
    case invalidResponse
    /// A transport failure other than offline.
    case network
    /// A CI write the host refused for the run's state (409 / 422, Azure
    /// DevOps 400): a run that can't be restarted or cancelled right now, a
    /// workflow input it didn't accept.
    case actionRejected

    func message(host: CodeHostKind) -> String {
        let name = host.displayName
        switch self {
        case .invalidToken:
            return String(localized: "\(name) didn't accept this token. Check that it's copied in full and hasn't expired or been revoked.",
                          comment: "Code host error: 401. The placeholder is GitHub, GitLab or Azure DevOps.")
        case .missingScope:
            if host == .azureDevOps {
                return String(localized: "This token is missing a permission. Give it read access to repositories, pull requests, work items and CI, then try again.",
                              comment: "Code host error, Azure DevOps: 401 / 403, the token lacks a scope.")
            }
            return String(localized: "This token is missing a permission. Give it read access to repositories, pull requests, issues and CI, then try again.",
                          comment: "Code host error: 403, the token lacks a scope.")
        case .organizationNotFound:
            return String(localized: "No Azure DevOps organization with this name is reachable with this token. Check the name in your dev.azure.com address.",
                          comment: "Code host error: the Azure DevOps organization was not found.")
        case .instanceNotFound:
            return String(localized: "No GitLab instance answered at this address. Check the URL of your GitLab.",
                          comment: "Code host error: the GitLab instance URL does not answer as GitLab.")
        case .notFound:
            return String(localized: "This repository isn't reachable anymore with this token.",
                          comment: "Code host error: 404 on a repository.")
        case .rateLimited(let retryAfter):
            if let retryAfter, retryAfter > 0 {
                let minutes = max(1, Int((retryAfter / 60).rounded(.up)))
                return String(localized: "\(name) asked to slow down. Try again in \(minutes) min.",
                              comment: "Code host error: rate limit. Arguments: GitHub, GitLab or Azure DevOps; minutes to wait.")
            }
            return String(localized: "\(name) asked to slow down. Try again in a few minutes.",
                          comment: "Code host error: rate limit without a known wait. The placeholder is GitHub, GitLab or Azure DevOps.")
        case .offline:
            return String(localized: "You're offline. Connect to the internet and try again.",
                          comment: "Code host error: no internet connection.")
        case .server(let statusCode):
            return String(localized: "\(name) answered with an error (\(statusCode)). Try again later.",
                          comment: "Code host error: other HTTP failure. Arguments: GitHub, GitLab or Azure DevOps; the HTTP status code.")
        case .invalidResponse:
            return String(localized: "\(name) sent an answer StackConnect couldn't read.",
                          comment: "Code host error: undecodable response. The placeholder is GitHub, GitLab or Azure DevOps.")
        case .network:
            return String(localized: "Couldn't reach \(name). Try again.",
                          comment: "Code host error: a network failure. The placeholder is GitHub, GitLab or Azure DevOps.")
        case .actionRejected:
            return String(localized: "code.write.error.rejected", defaultValue: "\(name) can't do this on this run right now. Reload it and try again.",
                          comment: "Code host error: the host refused a restart, cancel or run (the run's state changed, or an input was not accepted). The placeholder is GitHub, GitLab or Azure DevOps.")
        }
    }

    /// Fixed, non-identifying value for analytics and logs.
    var category: String {
        switch self {
        case .invalidToken:         return "invalid_token"
        case .missingScope:         return "missing_scope"
        case .organizationNotFound: return "organization_not_found"
        case .instanceNotFound:     return "instance_not_found"
        case .notFound:             return "not_found"
        case .rateLimited:          return "rate_limited"
        case .offline:              return "offline"
        case .server:               return "server"
        case .invalidResponse:      return "invalid_response"
        case .network:              return "network"
        case .actionRejected:       return "action_rejected"
        }
    }

    /// Maps any error a provider call threw.
    static func from(_ error: Error) -> CodeHostError {
        if let error = error as? CodeHostError { return error }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
                return .offline
            default:
                return .network
            }
        }
        if error is DecodingError { return .invalidResponse }
        return .network
    }
}

extension CodeHostProviding {

    func latestPipelineRun(in repository: CodeRepository, ref: CodeRef?) async throws -> CodePipelineRun? {
        try await latestPipelineRun(in: repository, branch: ref?.name)
    }
}

/// A host whose account lives in a named organization the person types
/// (Azure DevOps): the name as the host spells it.
protocol CodeHostOrganizationNaming: Sendable {
    /// `nil` when unreadable (the typed name is used then).
    func canonicalOrganization() async -> String?
}
