import Foundation

/// GitHub REST v3 with a fine-grained personal access token (Bearer). Reads
/// repository metadata, Actions workflow runs, pull requests, tags and
/// commits; the only writes are the CI actions (`+CIWriting`). GitHub Enterprise Server works with its `/api/v3` base URL.
struct GitHubCodeHostProvider: CodeHostProviding {

    static let defaultBaseURL = URL(string: "https://api.github.com")!

    let host: CodeHostKind = .github
    let baseURL: URL
    let client: CodeHostHTTPClient
    /// The workflow files already read (the run detail's jobs not created yet).
    let workflowCache: GitHubWorkflowJobsCache
    /// Waits before each look for a dispatched run when the host didn't
    /// return its id (`findDispatchedRun`); tests shorten them.
    var dispatchLookupDelays: [Duration] = [.seconds(1), .seconds(2), .seconds(3)]
    /// Waits before each read of an asynchronous merge (a merge bypassing
    /// the rules, `+MergeBypass`), about 30 seconds in all; tests shorten
    /// them.
    var mergeStatusPollDelays: [Duration] = [.seconds(1), .seconds(1), .seconds(2), .seconds(2), .seconds(3), .seconds(3),
                                             .seconds(3), .seconds(4), .seconds(4), .seconds(4), .seconds(4)]
    /// The feed's conditional reads (`ETag`, `X-Poll-Interval`): received
    /// events and notifications (`+Feed`); tests pass their own.
    var pollingCache: CodeHostPollingCache = .shared

    init(token: String, baseURL: URL = GitHubCodeHostProvider.defaultBaseURL, transport: CodeHostHTTPTransport = URLSessionCodeHostTransport(),
         workflowCache: GitHubWorkflowJobsCache = .shared) {
        self.baseURL = baseURL
        self.workflowCache = workflowCache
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

    init(baseURL: URL, client: CodeHostHTTPClient, workflowCache: GitHubWorkflowJobsCache = .shared) {
        self.baseURL = baseURL
        self.client = client
        self.workflowCache = workflowCache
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

    /// The latest attempt's jobs, with their steps. GitHub only lists the
    /// jobs it created: while the run is live, the jobs of its workflow file
    /// (at the run's commit) not created yet join as placeholders, in the
    /// file's order (`GitHubWorkflowJobMerger`); best effort, the listed jobs
    /// alone when the file can't be read or parsed.
    func pipelineJobs(of run: CodePipelineRun, in repository: CodeRepository) async throws -> [CodePipelineJob] {
        let url = try url("/repos/\(repository.fullPath)/actions/runs/\(CodeHostHTTPClient.segment(run.id))/jobs", query: [
            ("filter", "latest"),
            ("per_page", "100")
        ])
        let (list, _) = try await client.get(GitHubJobs.self, from: url)
        let listed = list.jobs.map { Self.map($0, runId: run.id) }
        // A finished run lists every job (skipped ones included).
        guard run.isLive, let workflow = await workflowJobs(of: run, in: repository) else { return listed }
        return GitHubWorkflowJobMerger.merge(listed: listed, workflow: workflow, run: run)
    }

    /// The jobs of `run`'s workflow file at its commit, cached; `nil` when
    /// the file can't be read (no contents permission, gone, too large) or
    /// parsed. A run cached before `workflowPath` existed is read again for
    /// it.
    func workflowJobs(of run: CodePipelineRun, in repository: CodeRepository) async -> [GitHubWorkflowJob]? {
        var path = run.workflowPath
        var sha = run.commitSHA
        if path == nil || sha == nil {
            let fresh = try? await pipelineRun(id: run.id, in: repository)
            path = path ?? fresh?.workflowPath
            sha = sha ?? fresh?.commitSHA
        }
        guard let path, !path.isEmpty, let sha, !sha.isEmpty else { return nil }
        let key = GitHubWorkflowJobsCache.key(baseURL: baseURL, repository: repository.fullPath, path: path, sha: sha)
        switch await workflowCache.entry(for: key) {
        case .jobs(let jobs)?: return jobs
        case .unavailable?:    return nil
        case nil:              break
        }
        let encodedPath = path.split(separator: "/").map { CodeHostHTTPClient.segment(String($0)) }.joined(separator: "/")
        do {
            let (file, _) = try await client.get(GitHubContentFile.self, from: try url("/repos/\(repository.fullPath)/contents/\(encodedPath)",
                                                                                     query: [("ref", sha)]))
            guard let text = file.decodedText, let jobs = GitHubWorkflowJobsParser.jobs(in: text) else {
                Log.print.notice("[GitHub] Workflow file not parsed: listed jobs only")
                await workflowCache.store(.unavailable, for: key)
                return nil
            }
            await workflowCache.store(.jobs(jobs), for: key)
            return jobs
        } catch CodeHostError.notFound {
            await workflowCache.store(.unavailable, for: key)
            return nil
        } catch {
            // Rate limit, network, a token without contents access: try again next time.
            Log.print.notice("[GitHub] Workflow file unavailable: \(CodeHostError.from(error).category, privacy: .public)")
            return nil
        }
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

    // MARK: - Today, activity

    /// Conversation comments (`/issues/comments`, pull requests only: a
    /// `/pull/` web page or a known pull request number; Issues not granted
    /// ⇒ none) and review comments (`/pulls/comments`) updated since
    /// `since`, one page each; those created since `since`, newest first.
    func pullRequestComments(in repository: CodeRepository, since: Date, pullRequests: [CodePullRequest]) async throws -> [CodeComment] {
        let query = [("since", Self.isoDate(since)), ("sort", "updated"), ("direction", "desc"), ("per_page", "100")]
        let knownNumbers = Set(pullRequests.map(\.number))
        var comments: [CodeComment] = []
        do {
            let (issueComments, _) = try await client.get([CodeHostLossy<GitHubIssueComment>].self,
                                                          from: try url("/repos/\(repository.fullPath)/issues/comments", query: query))
            comments += issueComments.compactMap(\.value).compactMap { Self.map($0, knownPullRequests: knownNumbers) }
        } catch CodeHostError.missingScope {
            // A token without Issues: read may be refused the conversation
            // comments; the review comments still come.
        }
        let (reviewComments, _) = try await client.get([CodeHostLossy<GitHubReviewComment>].self,
                                                       from: try url("/repos/\(repository.fullPath)/pulls/comments", query: query))
        comments += reviewComments.compactMap(\.value).compactMap(Self.map)
        return comments
            .filter { $0.createdAt >= since }
            .sorted { ($0.createdAt, $0.id) > ($1.createdAt, $1.id) }
    }

    /// `GET /repos/{o}/{r}/events` (one page of 100, Metadata: read): the
    /// events created since `since`, newest first.
    func activity(in repository: CodeRepository, since: Date) async throws -> [CodeActivityEvent] {
        let (events, _) = try await client.get([CodeHostLossy<GitHubEvent>].self,
                                               from: try url("/repos/\(repository.fullPath)/events", query: [("per_page", "100")]))
        return events.compactMap(\.value)
            .compactMap { Self.map($0, repository: repository) }
            .filter { $0.date >= since }
            .sorted { ($0.date, $0.id) > ($1.date, $1.id) }
    }

    /// The pull request number of a conversation comment: from its web page
    /// (`/pull/{n}#issuecomment-…`), else its issue's number when it is a
    /// known pull request; `nil` for an issue's comment.
    static func pullRequestNumber(of comment: GitHubIssueComment, knownPullRequests: Set<Int>) -> Int? {
        if let number = number(after: "/pull/", in: comment.htmlURL) { return number }
        if let number = number(after: "/issues/", in: comment.issueURL), knownPullRequests.contains(number) { return number }
        return nil
    }

    /// The number right after `marker` in `url` ("…/pull/42#…" → 42).
    static func number(after marker: String, in url: String?) -> Int? {
        guard let url, let range = url.range(of: marker, options: .backwards) else { return nil }
        let digits = url[range.upperBound...].prefix { $0.isNumber }
        return Int(digits)
    }

    static func map(_ comment: GitHubIssueComment, knownPullRequests: Set<Int>) -> CodeComment? {
        guard let number = pullRequestNumber(of: comment, knownPullRequests: knownPullRequests),
              let createdAt = CodeHostDate.parse(comment.createdAt) else { return nil }
        return CodeComment(
            id: "issue.\(comment.id)",
            pullRequestNumber: number,
            author: comment.user?.login,
            body: CodeComment.excerpt(comment.body),
            filePath: nil,
            line: nil,
            createdAt: createdAt,
            webURL: CodeHostWebURL.parse(comment.htmlURL)
        )
    }

    static func map(_ comment: GitHubReviewComment) -> CodeComment? {
        guard let number = number(after: "/pulls/", in: comment.pullRequestURL) ?? number(after: "/pull/", in: comment.htmlURL),
              let createdAt = CodeHostDate.parse(comment.createdAt) else { return nil }
        return CodeComment(
            id: "review.\(comment.id)",
            pullRequestNumber: number,
            author: comment.user?.login,
            body: CodeComment.excerpt(comment.body),
            filePath: comment.path,
            line: comment.line ?? comment.originalLine,
            createdAt: createdAt,
            webURL: CodeHostWebURL.parse(comment.htmlURL)
        )
    }

    /// One repository event as activity; `nil` for the kinds Today doesn't
    /// show (stars, forks, branch creation…) or an unreadable one.
    static func map(_ event: GitHubEvent, repository: CodeRepository) -> CodeActivityEvent? {
        guard let date = CodeHostDate.parse(event.createdAt) else { return nil }
        let payload = event.payload
        let actor = event.actor?.login
        let web = CodeHostWebURL.sanitized(repository.webURL)
        func pullURL(_ number: Int?) -> URL? {
            CodeHostWebURL.parse(payload?.pullRequest?.htmlURL) ?? number.flatMap { web?.appendingPathComponent("pull/\($0)") }
        }
        switch event.type {
        case "PushEvent":
            guard let ref = payload?.ref, ref.hasPrefix("refs/heads/") else { return nil }
            let branch = ref.removingPrefix("refs/heads/")
            let compare: URL?
            if let before = payload?.before, let head = payload?.head, !before.allSatisfy({ $0 == "0" }) {
                compare = web?.appendingPathComponent("compare/\(before)...\(head)")
            } else {
                compare = web?.appendingPathComponent("commits/\(branch)")
            }
            return CodeActivityEvent(id: event.id, kind: .push, actor: actor, ref: branch, title: nil, number: nil,
                                     date: date, webURL: compare, commitCount: payload?.size)
        case "PullRequestEvent":
            let number = payload?.number ?? payload?.pullRequest?.number
            let kind: CodeActivityKind
            switch payload?.action {
            case "opened"?, "reopened"?:
                kind = .pullRequestOpened
            case "merged"?:
                kind = .merge
            case "closed"? where payload?.pullRequest?.merged == true || payload?.pullRequest?.mergedAt != nil:
                kind = .merge
            default:
                return nil
            }
            return CodeActivityEvent(id: event.id, kind: kind, actor: actor, ref: payload?.pullRequest?.base?.ref,
                                     title: payload?.pullRequest?.title, number: number, date: date, webURL: pullURL(number))
        case "CreateEvent":
            guard payload?.refType == "tag", let tag = payload?.ref else { return nil }
            return CodeActivityEvent(id: event.id, kind: .tag, actor: actor, ref: tag, title: nil, number: nil, date: date,
                                     webURL: web?.appendingPathComponent("releases/tag/\(tag)"))
        case "ReleaseEvent":
            guard payload?.action == "published", let release = payload?.release else { return nil }
            let name = release.name.flatMap { $0.isEmpty ? nil : $0 }
            return CodeActivityEvent(id: event.id, kind: .release, actor: actor, ref: release.tagName, title: name, number: nil,
                                     date: date, webURL: CodeHostWebURL.parse(release.htmlURL))
        case "IssueCommentEvent":
            guard payload?.issue?.pullRequest != nil, let number = payload?.issue?.number else { return nil }
            return CodeActivityEvent(id: event.id, kind: .comment, actor: actor, ref: nil, title: payload?.issue?.title,
                                     number: number, date: date, webURL: CodeHostWebURL.parse(payload?.comment?.htmlURL) ?? pullURL(number))
        case "PullRequestReviewCommentEvent":
            let number = payload?.pullRequest?.number ?? payload?.number
            return CodeActivityEvent(id: event.id, kind: .comment, actor: actor, ref: nil, title: payload?.pullRequest?.title,
                                     number: number, date: date, webURL: CodeHostWebURL.parse(payload?.comment?.htmlURL) ?? pullURL(number))
        default:
            return nil
        }
    }

    static func isoDate(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    // MARK: - URLs

    func url(_ path: String, query: [(String, String)] = []) throws -> URL {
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
            author: run.actor?.login ?? run.triggeringActor?.login,
            runNumber: run.runNumber.map(String.init),
            trigger: run.event.map(Self.trigger),
            pullRequestNumber: run.pullRequests?.compactMap(\.number).first,
            workflowPath: run.path.flatMap { $0.isEmpty ? nil : $0 }
        )
    }

    /// A run's `event` as a trigger.
    static func trigger(_ event: String) -> CodePipelineTrigger {
        switch event {
        case "push":                                return .push
        case "pull_request", "pull_request_target": return .pullRequest
        case "workflow_dispatch":                   return .manual
        case "schedule":                            return .schedule
        default:                                    return .other
        }
    }

    static func map(_ job: GitHubJob, runId: String) -> CodePipelineJob {
        let state = Self.state(job.status)
        var mapped = CodePipelineJob(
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
        // `waiting`: an environment's protection rule waits for a reviewer.
        if job.status == "waiting" { mapped.hold = .manualApproval }
        mapped.attempt = job.runAttempt
        return mapped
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
            requestedReviewers: (pull.requestedReviewers ?? []).compactMap(\.login),
            headSHA: pull.head?.sha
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
    /// The token user's role on the repository (`GET /repos/{r}`): `push`
    /// is what re-running or cancelling Actions takes.
    var permissions: Permissions? = nil

    struct Permissions: Decodable {
        let admin: Bool?
        let maintain: Bool?
        let push: Bool?
    }

    enum CodingKeys: String, CodingKey {
        case id, name, visibility, description, archived, permissions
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
    var totalCount: Int? = nil

    enum CodingKeys: String, CodingKey {
        case workflowRuns = "workflow_runs"
        case totalCount = "total_count"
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
    var runNumber: Int? = nil
    var event: String? = nil
    /// The workflow file, ".github/workflows/ci.yml".
    var path: String? = nil
    var pullRequests: [PullRequest]? = nil

    struct PullRequest: Decodable { let number: Int? }

    enum CodingKeys: String, CodingKey {
        case id, name, status, conclusion, actor, event, path
        case pullRequests = "pull_requests"
        case runNumber = "run_number"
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

/// A file of `GET /repos/{r}/contents/{path}?ref=` (base64, with line
/// breaks; files over 1 MB come without content).
struct GitHubContentFile: Decodable {
    let content: String?
    let encoding: String?

    var decodedText: String? {
        guard encoding == "base64", let content,
              let data = Data(base64Encoded: content, options: .ignoreUnknownCharacters) else { return nil }
        return String(data: data, encoding: .utf8)
    }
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
    /// The attempt of the run the job belongs to.
    var runAttempt: Int? = nil

    enum CodingKeys: String, CodingKey {
        case id, name, status, conclusion, steps
        case startedAt = "started_at"
        case completedAt = "completed_at"
        case htmlURL = "html_url"
        case runAttempt = "run_attempt"
    }
}

struct GitHubPullRequest: Decodable {
    struct Ref: Decodable {
        let ref: String?
        var sha: String? = nil
    }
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
    /// Closed ones (the Closed chip): merged when `merged_at` is set.
    var mergedAt: String? = nil
    var closedAt: String? = nil

    enum CodingKeys: String, CodingKey {
        case number, title, user, draft, head, base
        case createdAt = "created_at"
        case htmlURL = "html_url"
        case requestedReviewers = "requested_reviewers"
        case mergedAt = "merged_at"
        case closedAt = "closed_at"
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

/// A conversation comment (`/issues/comments`): no `pull_request` field,
/// the pull request is told by its web page or number.
struct GitHubIssueComment: Decodable {
    struct User: Decodable { let login: String? }

    let id: Int
    let htmlURL: String?
    let issueURL: String?
    let body: String?
    let user: User?
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id, body, user
        case htmlURL = "html_url"
        case issueURL = "issue_url"
        case createdAt = "created_at"
    }
}

/// A review (diff) comment (`/pulls/comments`).
struct GitHubReviewComment: Decodable {
    struct User: Decodable { let login: String? }

    let id: Int
    let htmlURL: String?
    let pullRequestURL: String?
    let body: String?
    let user: User?
    let path: String?
    let line: Int?
    let originalLine: Int?
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id, body, user, path, line
        case htmlURL = "html_url"
        case pullRequestURL = "pull_request_url"
        case originalLine = "original_line"
        case createdAt = "created_at"
    }
}

/// A repository event (`/repos/{o}/{r}/events`). Payloads were trimmed on
/// 2025-10-07: every payload field is optional.
struct GitHubEvent: Decodable {
    struct Actor: Decodable { let login: String? }

    struct Payload: Decodable {
        struct PullRequest: Decodable {
            struct Ref: Decodable { let ref: String? }
            let number: Int?
            let title: String?
            let htmlURL: String?
            let merged: Bool?
            let mergedAt: String?
            let base: Ref?

            enum CodingKeys: String, CodingKey {
                case number, title, merged, base
                case htmlURL = "html_url"
                case mergedAt = "merged_at"
            }
        }
        struct Release: Decodable {
            let tagName: String?
            let name: String?
            let htmlURL: String?

            enum CodingKeys: String, CodingKey {
                case name
                case tagName = "tag_name"
                case htmlURL = "html_url"
            }
        }
        struct Issue: Decodable {
            /// Present (an object) when the issue is a pull request.
            struct PullRequestMarker: Decodable {}
            let number: Int?
            let title: String?
            let pullRequest: PullRequestMarker?

            enum CodingKeys: String, CodingKey {
                case number, title
                case pullRequest = "pull_request"
            }
        }
        struct Comment: Decodable {
            let htmlURL: String?

            enum CodingKeys: String, CodingKey {
                case htmlURL = "html_url"
            }
        }

        let action: String?
        let ref: String?
        let refType: String?
        let head: String?
        let before: String?
        /// Gone from trimmed push payloads; read when a host still sends it.
        let size: Int?
        let number: Int?
        let pullRequest: PullRequest?
        let release: Release?
        let issue: Issue?
        let comment: Comment?

        enum CodingKeys: String, CodingKey {
            case action, ref, head, before, size, number, release, issue, comment
            case refType = "ref_type"
            case pullRequest = "pull_request"
        }
    }

    let id: String
    let type: String
    let actor: Actor?
    let payload: Payload?
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id, type, actor, payload
        case createdAt = "created_at"
    }
}

// MARK: - Helpers

extension String {
    /// The first line of a commit message.
    var firstLine: String {
        split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? self
    }
}
