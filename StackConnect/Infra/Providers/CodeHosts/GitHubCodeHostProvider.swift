import Foundation

/// GitHub REST v3 with a fine-grained personal access token (Bearer). Read
/// only: repository metadata, Actions workflow runs, pull requests, tags and
/// commits. GitHub Enterprise Server works with its `/api/v3` base URL.
struct GitHubCodeHostProvider: CodeHostProviding {

    static let defaultBaseURL = URL(string: "https://api.github.com")!

    let host: CodeHostKind = .github
    private let baseURL: URL
    private let client: CodeHostHTTPClient

    init(token: String, baseURL: URL = GitHubCodeHostProvider.defaultBaseURL, transport: CodeHostHTTPTransport = URLSessionCodeHostTransport()) {
        self.baseURL = baseURL
        self.client = CodeHostHTTPClient(
            host: .github,
            transport: transport,
            headers: [
                "Authorization": "Bearer \(token)",
                "Accept": "application/vnd.github+json",
                "X-GitHub-Api-Version": "2022-11-28"
            ]
        )
    }

    init(baseURL: URL, client: CodeHostHTTPClient) {
        self.baseURL = baseURL
        self.client = client
    }

    // MARK: - CodeHostProviding

    func currentUser() async throws -> CodeHostUser {
        let (user, _) = try await client.get(GitHubUser.self, from: try url("/user"))
        return CodeHostUser(login: user.login, displayName: user.name)
    }

    func repositories() async throws -> [CodeRepository] {
        let url = try url("/user/repos", query: [
            ("per_page", "100"),
            ("sort", "pushed"),
            ("affiliation", "owner,collaborator,organization_member")
        ])
        return try await client.getAllPages([GitHubRepository].self, from: url)
            .filter { $0.archived != true }
            .map(Self.map)
    }

    func latestPipelineRun(in repository: CodeRepository, branch: String?) async throws -> CodePipelineRun? {
        var query = [("per_page", "1")]
        if let branch = branch ?? repository.defaultBranch {
            query.append(("branch", branch))
        }
        let (runs, _) = try await client.get(GitHubWorkflowRuns.self, from: try url("/repos/\(repository.fullPath)/actions/runs", query: query))
        return runs.workflowRuns.first.map(Self.map)
    }

    func openPullRequests(in repository: CodeRepository) async throws -> [CodePullRequest] {
        let url = try url("/repos/\(repository.fullPath)/pulls", query: [("state", "open"), ("per_page", "100")])
        return try await client.getAllPages([GitHubPullRequest].self, from: url).map(Self.map)
    }

    /// One page of `per_page=100`: a `Link: rel="next"` (or a full page)
    /// makes it "100+".
    func openPullRequestCount(in repository: CodeRepository) async throws -> CodePullRequestCount {
        let url = try url("/repos/\(repository.fullPath)/pulls", query: [
            ("state", "open"),
            ("per_page", String(CodePullRequestCount.pageSize))
        ])
        let (page, response) = try await client.get([GitHubPullRequest].self, from: url)
        return .page(count: page.count, hasNextPage: CodeHostHTTPClient.nextPageURL(response) != nil)
    }

    func tags(in repository: CodeRepository) async throws -> [CodeTag] {
        let url = try url("/repos/\(repository.fullPath)/tags", query: [("per_page", "100")])
        var limited = client
        limited.maxPages = 3
        return try await limited.getAllPages([GitHubTag].self, from: url)
            .map { CodeTag(name: $0.name, commitSHA: $0.commit?.sha, date: nil) }
    }

    func commits(in repository: CodeRepository, since sinceTag: String?, until untilTag: String?) async throws -> [CodeCommit] {
        let head = untilTag ?? repository.defaultBranch ?? "HEAD"
        if let sinceTag {
            let path = "/repos/\(repository.fullPath)/compare/\(CodeHostHTTPClient.segment(sinceTag))...\(CodeHostHTTPClient.segment(head))"
            let (comparison, _) = try await client.get(GitHubComparison.self, from: try url(path, query: [("per_page", "100")]))
            // Compare lists oldest first.
            return comparison.commits.map(Self.map).reversed()
        }
        let (commits, _) = try await client.get([GitHubCommit].self, from: try url("/repos/\(repository.fullPath)/commits", query: [("sha", head), ("per_page", "30")]))
        return commits.map(Self.map)
    }

    // MARK: - Today

    /// `GET /actions/runs?created=>=<since>` (every branch). GitHub filters
    /// runs by creation only: a run started earlier and still running is
    /// polled by id (`pipelineRun(id:in:)`).
    func recentPipelineRuns(in repository: CodeRepository, since: Date) async throws -> [CodePipelineRun] {
        let base = try url("/repos/\(repository.fullPath)/actions/runs")
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else { throw CodeHostError.invalidResponse }
        // `>=` encoded in full: `=` inside a value is legal but ambiguous.
        components.percentEncodedQuery = "created=%3E%3D\(Self.isoDate(since))&per_page=100"
        guard let url = components.url else { throw CodeHostError.invalidResponse }
        let (runs, _) = try await client.get(GitHubWorkflowRuns.self, from: url)
        return runs.workflowRuns.map(Self.map)
    }

    func pipelineRun(id: String, in repository: CodeRepository) async throws -> CodePipelineRun? {
        do {
            let (run, _) = try await client.get(GitHubWorkflowRun.self, from: try url("/repos/\(repository.fullPath)/actions/runs/\(CodeHostHTTPClient.segment(id))"))
            return Self.map(run)
        } catch CodeHostError.notFound {
            return nil
        }
    }

    /// The latest attempt's jobs, with their steps.
    func pipelineJobs(of run: CodePipelineRun, in repository: CodeRepository) async throws -> [CodePipelineJob] {
        let url = try url("/repos/\(repository.fullPath)/actions/runs/\(CodeHostHTTPClient.segment(run.id))/jobs", query: [
            ("filter", "latest"),
            ("per_page", "100")
        ])
        let (list, _) = try await client.get(GitHubJobs.self, from: url)
        return list.jobs.map { Self.map($0, runId: run.id) }
    }

    /// The failing step's own log (`/actions/jobs/{id}/steps/{n}/logs`),
    /// else, on a host without that endpoint (404) or a job without a failed
    /// step, the job's log. Both answer 302 to a pre-signed URL on another
    /// host, fetched without the token (`CodeHostHTTPClient.getLog`).
    func failingLogExcerpt(of job: CodePipelineJob, in repository: CodeRepository) async throws -> String? {
        let jobPath = "/repos/\(repository.fullPath)/actions/jobs/\(CodeHostHTTPClient.segment(job.id))"
        if let step = job.failingStep {
            do {
                let data = try await client.getLog(try url("\(jobPath)/steps/\(step.number)/logs"))
                return CodeHostLogExcerpt.tail(of: CodeHostLogExcerpt.text(from: data))
            } catch CodeHostError.notFound, CodeHostError.server(statusCode: 410) {
                // Older GitHub Enterprise Server (or the step's log is
                // gone): the job log instead.
            }
        }
        do {
            let data = try await client.getLog(try url("\(jobPath)/logs"))
            return CodeHostLogExcerpt.tail(of: CodeHostLogExcerpt.text(from: data))
        } catch CodeHostError.notFound, CodeHostError.server(statusCode: 410) {
            // Expired with the repository's log retention.
            return nil
        }
    }

    static func isoDate(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    // MARK: - URLs

    private func url(_ path: String, query: [(String, String)] = []) throws -> URL {
        guard let url = CodeHostHTTPClient.url(baseURL, path: path, query: query) else { throw CodeHostError.invalidResponse }
        return url
    }

    // MARK: - Mapping

    static func map(_ repository: GitHubRepository) -> CodeRepository {
        let visibility: CodeRepositoryVisibility
        switch repository.visibility {
        case "public"?:   visibility = .public
        case "internal"?: visibility = .internal
        case "private"?:  visibility = .private
        default:          visibility = repository.isPrivate == false ? .public : .private
        }
        return CodeRepository(
            host: .github,
            externalId: String(repository.id),
            fullPath: repository.fullName,
            name: repository.name,
            defaultBranch: repository.defaultBranch,
            webURL: CodeHostWebURL.parse(repository.htmlURL),
            visibility: visibility,
            lastActivityAt: CodeHostDate.parse(repository.pushedAt) ?? CodeHostDate.parse(repository.updatedAt),
            summary: repository.description
        )
    }

    static func state(_ status: String?) -> CodePipelineState {
        switch status {
        case "completed"?:   return .completed
        case "in_progress"?: return .running
        default:             return .queued   // queued, requested, waiting, pending
        }
    }

    static func conclusion(_ raw: String?) -> CodePipelineConclusion? {
        switch raw {
        case "success"?:                                   return .succeeded
        case "failure"?, "timed_out"?, "startup_failure"?: return .failed
        case "cancelled"?:                                 return .cancelled
        case "skipped"?, "stale"?:                         return .skipped
        case nil:                                          return nil
        default:                                           return .neutral   // neutral, action_required
        }
    }

    static func map(_ run: GitHubWorkflowRun) -> CodePipelineRun {
        let state = Self.state(run.status)
        let title = run.displayTitle ?? run.headCommit?.message?.firstLine
        return CodePipelineRun(
            id: String(run.id),
            name: run.name,
            branch: run.headBranch,
            commitSHA: run.headSHA,
            state: state,
            conclusion: state == .completed ? (Self.conclusion(run.conclusion) ?? .neutral) : nil,
            rawStatus: run.conclusion ?? run.status,
            startedAt: CodeHostDate.parse(run.runStartedAt) ?? CodeHostDate.parse(run.createdAt),
            finishedAt: state == .completed ? CodeHostDate.parse(run.updatedAt) : nil,
            webURL: CodeHostWebURL.parse(run.htmlURL),
            workflowId: run.workflowId.map(String.init),
            title: title.flatMap { $0.isEmpty ? nil : $0 },
            author: run.actor?.login ?? run.triggeringActor?.login
        )
    }

    static func map(_ job: GitHubJob, runId: String) -> CodePipelineJob {
        let state = Self.state(job.status)
        return CodePipelineJob(
            id: String(job.id),
            runId: runId,
            name: job.name,
            stage: nil,
            state: state,
            conclusion: state == .completed ? (Self.conclusion(job.conclusion) ?? .neutral) : nil,
            rawStatus: job.conclusion ?? job.status ?? "",
            startedAt: CodeHostDate.parse(job.startedAt),
            finishedAt: CodeHostDate.parse(job.completedAt),
            webURL: CodeHostWebURL.parse(job.htmlURL),
            steps: (job.steps ?? []).sorted { $0.number < $1.number }.map { step in
                let stepState = Self.state(step.status)
                return CodePipelineStep(
                    number: step.number,
                    name: step.name,
                    state: stepState,
                    conclusion: stepState == .completed ? (Self.conclusion(step.conclusion) ?? .neutral) : nil
                )
            }
        )
    }

    static func map(_ pull: GitHubPullRequest) -> CodePullRequest {
        CodePullRequest(
            number: pull.number,
            title: pull.title,
            author: pull.user?.login,
            createdAt: CodeHostDate.parse(pull.createdAt),
            webURL: CodeHostWebURL.parse(pull.htmlURL),
            isDraft: pull.draft ?? false,
            sourceBranch: pull.head?.ref,
            targetBranch: pull.base?.ref,
            requestedReviewers: (pull.requestedReviewers ?? []).compactMap(\.login)
        )
    }

    static func map(_ commit: GitHubCommit) -> CodeCommit {
        CodeCommit(
            sha: commit.sha,
            title: commit.commit.message.firstLine,
            author: commit.commit.author?.name ?? commit.author?.login,
            date: CodeHostDate.parse(commit.commit.author?.date),
            webURL: CodeHostWebURL.parse(commit.htmlURL)
        )
    }
}

// MARK: - Wire types

struct GitHubUser: Decodable {
    let login: String
    let name: String?
}

struct GitHubRepository: Decodable {
    let id: Int
    let name: String
    let fullName: String
    let isPrivate: Bool?
    let visibility: String?
    let defaultBranch: String?
    let htmlURL: String?
    let pushedAt: String?
    let updatedAt: String?
    let description: String?
    let archived: Bool?

    enum CodingKeys: String, CodingKey {
        case id, name, visibility, description, archived
        case fullName = "full_name"
        case isPrivate = "private"
        case defaultBranch = "default_branch"
        case htmlURL = "html_url"
        case pushedAt = "pushed_at"
        case updatedAt = "updated_at"
    }
}

struct GitHubWorkflowRuns: Decodable {
    let workflowRuns: [GitHubWorkflowRun]

    enum CodingKeys: String, CodingKey {
        case workflowRuns = "workflow_runs"
    }
}

struct GitHubWorkflowRun: Decodable {
    struct Actor: Decodable { let login: String? }
    struct HeadCommit: Decodable { let message: String? }

    let id: Int
    let name: String?
    let headBranch: String?
    let headSHA: String?
    let status: String
    let conclusion: String?
    let runStartedAt: String?
    let createdAt: String?
    let updatedAt: String?
    let htmlURL: String?
    var workflowId: Int? = nil
    var displayTitle: String? = nil
    var actor: Actor? = nil
    var triggeringActor: Actor? = nil
    var headCommit: HeadCommit? = nil

    enum CodingKeys: String, CodingKey {
        case id, name, status, conclusion, actor
        case headBranch = "head_branch"
        case headSHA = "head_sha"
        case runStartedAt = "run_started_at"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case htmlURL = "html_url"
        case workflowId = "workflow_id"
        case displayTitle = "display_title"
        case triggeringActor = "triggering_actor"
        case headCommit = "head_commit"
    }
}

struct GitHubJobs: Decodable {
    let jobs: [GitHubJob]
}

struct GitHubJob: Decodable {
    struct Step: Decodable {
        let name: String
        let status: String?
        let conclusion: String?
        let number: Int
    }

    let id: Int
    let name: String
    let status: String?
    let conclusion: String?
    let startedAt: String?
    let completedAt: String?
    let htmlURL: String?
    let steps: [Step]?

    enum CodingKeys: String, CodingKey {
        case id, name, status, conclusion, steps
        case startedAt = "started_at"
        case completedAt = "completed_at"
        case htmlURL = "html_url"
    }
}

struct GitHubPullRequest: Decodable {
    struct Ref: Decodable { let ref: String? }
    struct User: Decodable { let login: String? }

    let number: Int
    let title: String
    let user: User?
    let createdAt: String?
    let htmlURL: String?
    let draft: Bool?
    let head: Ref?
    let base: Ref?
    /// Users asked to review who haven't yet (teams are left out).
    var requestedReviewers: [User]? = nil

    enum CodingKeys: String, CodingKey {
        case number, title, user, draft, head, base
        case createdAt = "created_at"
        case htmlURL = "html_url"
        case requestedReviewers = "requested_reviewers"
    }
}

struct GitHubTag: Decodable {
    struct Commit: Decodable { let sha: String? }
    let name: String
    let commit: Commit?
}

struct GitHubCommit: Decodable {
    struct Detail: Decodable {
        struct Person: Decodable {
            let name: String?
            let date: String?
        }
        let message: String
        let author: Person?
    }
    struct Account: Decodable { let login: String? }

    let sha: String
    let commit: Detail
    let author: Account?
    let htmlURL: String?

    enum CodingKeys: String, CodingKey {
        case sha, commit, author
        case htmlURL = "html_url"
    }
}

struct GitHubComparison: Decodable {
    let commits: [GitHubCommit]
}

// MARK: - Helpers

extension String {
    /// The first line of a commit message.
    var firstLine: String {
        split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? self
    }
}
