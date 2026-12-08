import Foundation

/// GitLab REST v4 with a personal access token (`PRIVATE-TOKEN`), on
/// gitlab.com or a self-managed instance. Read only: projects (nested group
/// paths), pipelines, merge requests, tags and commits. Pagination follows the
/// `Link` header (keyset or offset), falling back to `X-Next-Page`.
struct GitLabCodeHostProvider: CodeHostProviding {

    let host: CodeHostKind = .gitlab
    /// `{instance}/api/v4`.
    private let apiURL: URL
    private let client: CodeHostHTTPClient

    init(token: String, instanceURL: URL, transport: CodeHostHTTPTransport = URLSessionCodeHostTransport()) {
        self.apiURL = instanceURL.appendingPathComponent("api").appendingPathComponent("v4")
        self.client = CodeHostHTTPClient(
            host: .gitlab,
            transport: transport,
            headers: [
                "PRIVATE-TOKEN": token,
                "Accept": "application/json"
            ]
        )
    }

    // MARK: - CodeHostProviding

    func currentUser() async throws -> CodeHostUser {
        do {
            let (user, _) = try await client.get(GitLabUser.self, from: try url("/user"))
            return CodeHostUser(login: user.username, displayName: user.name)
        } catch CodeHostError.notFound, CodeHostError.invalidResponse {
            // Not a GitLab API at this address (a wrong instance URL).
            throw CodeHostError.instanceNotFound
        } catch CodeHostError.network {
            throw CodeHostError.instanceNotFound
        }
    }

    func repositories() async throws -> [CodeRepository] {
        let url = try url("/projects", query: [
            ("membership", "true"),
            ("archived", "false"),
            ("order_by", "last_activity_at"),
            ("sort", "desc"),
            ("per_page", "100")
        ])
        return try await allPages([GitLabProject].self, from: url).map(Self.map)
    }

    func latestPipelineRun(in repository: CodeRepository, branch: String?) async throws -> CodePipelineRun? {
        var query = [("per_page", "1"), ("order_by", "id"), ("sort", "desc")]
        if let branch = branch ?? repository.defaultBranch {
            query.append(("ref", branch))
        }
        let base = "/projects/\(repository.externalId)/pipelines"
        let (pipelines, _) = try await client.get([GitLabPipeline].self, from: try url(base, query: query))
        guard let latest = pipelines.first else { return nil }
        // The list has no start / finish times: the pipeline itself does.
        let detailed = (try? await client.get(GitLabPipeline.self, from: try url("\(base)/\(latest.id)")).0) ?? latest
        return Self.map(detailed)
    }

    func openPullRequests(in repository: CodeRepository) async throws -> [CodePullRequest] {
        let url = try url("/projects/\(repository.externalId)/merge_requests", query: [
            ("state", "opened"),
            ("order_by", "created_at"),
            ("sort", "desc"),
            ("per_page", "100")
        ])
        return try await allPages([GitLabMergeRequest].self, from: url).map(Self.map)
    }

    /// One page of `per_page=100`: `X-Total` when the instance sends it
    /// (exact), else the page, "100+" when there's a next one or it's full.
    func openPullRequestCount(in repository: CodeRepository) async throws -> CodePullRequestCount {
        let url = try url("/projects/\(repository.externalId)/merge_requests", query: [
            ("state", "opened"),
            ("per_page", String(CodePullRequestCount.pageSize))
        ])
        let (page, response) = try await client.get([GitLabMergeRequest].self, from: url)
        if let total = response.value(forHTTPHeaderField: "X-Total").flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }),
           total >= page.count {
            return CodePullRequestCount(count: total, isLowerBound: false)
        }
        let hasNextPage = CodeHostHTTPClient.nextPageURL(response) != nil || Self.nextPageURL(after: url, response: response) != nil
        return .page(count: page.count, hasNextPage: hasNextPage)
    }

    func tags(in repository: CodeRepository) async throws -> [CodeTag] {
        let url = try url("/projects/\(repository.externalId)/repository/tags", query: [("per_page", "100")])
        var limited = client
        limited.maxPages = 3
        return try await Self.allPages([GitLabTag].self, from: url, client: limited).map { tag in
            CodeTag(
                name: tag.name,
                commitSHA: tag.commit?.id,
                date: CodeHostDate.parse(tag.commit?.committedDate) ?? CodeHostDate.parse(tag.commit?.createdAt)
            )
        }
    }

    func commits(in repository: CodeRepository, since sinceTag: String?, until untilTag: String?) async throws -> [CodeCommit] {
        let head = untilTag ?? repository.defaultBranch ?? "HEAD"
        let base = "/projects/\(repository.externalId)/repository"
        if let sinceTag {
            let (comparison, _) = try await client.get(GitLabComparison.self, from: try url("\(base)/compare", query: [("from", sinceTag), ("to", head)]))
            return comparison.commits.map(Self.map).reversed()
        }
        let (commits, _) = try await client.get([GitLabCommit].self, from: try url("\(base)/commits", query: [("ref_name", head), ("per_page", "30")]))
        return commits.map(Self.map)
    }

    // MARK: - Today

    /// The most pipelines whose details (times, user) a listing reads.
    static let pipelineDetailLimit = 10

    /// `GET /pipelines?updated_after=<since>` (every ref, newest update
    /// first): catches a long run started before `since`. The list has no
    /// start / finish times nor user, so the details of the runs Today shows
    /// (the live ones and the latest per ref) are read, at most
    /// `pipelineDetailLimit`; the others keep the list's dates.
    func recentPipelineRuns(in repository: CodeRepository, since: Date) async throws -> [CodePipelineRun] {
        let base = "/projects/\(repository.externalId)/pipelines"
        let (pipelines, _) = try await client.get([GitLabPipeline].self, from: try url(base, query: [
            ("updated_after", GitHubCodeHostProvider.isoDate(since)),
            ("order_by", "updated_at"),
            ("sort", "desc"),
            ("per_page", "100")
        ]))
        let detailed = Set(Self.pipelinesNeedingDetails(pipelines).map(\.id))
        var runs: [CodePipelineRun] = []
        for pipeline in pipelines {
            guard detailed.contains(pipeline.id) else {
                runs.append(Self.map(pipeline))
                continue
            }
            do {
                let (detail, _) = try await client.get(GitLabPipeline.self, from: try url("\(base)/\(pipeline.id)"))
                runs.append(Self.map(detail))
            } catch CodeHostError.rateLimited(let retryAfter) {
                throw CodeHostError.rateLimited(retryAfter: retryAfter)
            } catch {
                runs.append(Self.map(pipeline))
            }
        }
        return runs.sorted { ($0.startedAt ?? .distantPast) > ($1.startedAt ?? .distantPast) }
    }

    /// The live pipelines and the latest of each ref, at most
    /// `pipelineDetailLimit`, live ones first. Internal for tests.
    static func pipelinesNeedingDetails(_ pipelines: [GitLabPipeline]) -> [GitLabPipeline] {
        var seenRefs = Set<String>()
        var latestPerRef: [GitLabPipeline] = []
        for pipeline in pipelines where seenRefs.insert(pipeline.ref ?? "").inserted {
            latestPerRef.append(pipeline)
        }
        let live = pipelines.filter { Self.map($0).isLive }
        var picked: [GitLabPipeline] = []
        var pickedIds = Set<Int>()
        for pipeline in live + latestPerRef where pickedIds.insert(pipeline.id).inserted {
            picked.append(pipeline)
        }
        return Array(picked.prefix(pipelineDetailLimit))
    }

    func pipelineRun(id: String, in repository: CodeRepository) async throws -> CodePipelineRun? {
        do {
            let path = "/projects/\(repository.externalId)/pipelines/\(CodeHostHTTPClient.segment(id))"
            return Self.map(try await client.get(GitLabPipeline.self, from: try url(path)).0)
        } catch CodeHostError.notFound {
            return nil
        }
    }

    /// The pipeline's jobs (retried ones left out), in run order, each with
    /// its stage. Trigger jobs (child pipelines) are not listed.
    func pipelineJobs(of run: CodePipelineRun, in repository: CodeRepository) async throws -> [CodePipelineJob] {
        let path = "/projects/\(repository.externalId)/pipelines/\(CodeHostHTTPClient.segment(run.id))/jobs"
        let (jobs, _) = try await client.get([GitLabJob].self, from: try url(path, query: [("per_page", "100")]))
        return jobs.sorted { $0.id < $1.id }.map { Self.map($0, runId: run.id) }
    }

    /// The end of the job's trace (GitLab jobs have no steps).
    func failingLogExcerpt(of job: CodePipelineJob, in repository: CodeRepository) async throws -> String? {
        let path = "/projects/\(repository.externalId)/jobs/\(CodeHostHTTPClient.segment(job.id))/trace"
        do {
            let data = try await client.getLog(try url(path))
            return CodeHostLogExcerpt.tail(of: CodeHostLogExcerpt.text(from: data))
        } catch CodeHostError.notFound {
            return nil
        }
    }

    // MARK: - Pagination

    private func allPages<Item: Decodable>(_ type: [Item].Type, from url: URL) async throws -> [Item] {
        try await Self.allPages(type, from: url, client: client)
    }

    /// `Link: rel="next"` first (keyset and offset pagination), else
    /// `X-Next-Page` (older instances, or a proxy that drops `Link`).
    static func allPages<Item: Decodable>(_ type: [Item].Type, from url: URL, client: CodeHostHTTPClient) async throws -> [Item] {
        var items: [Item] = []
        var next: URL? = url
        var pages = 0
        while let pageURL = next, pages < client.maxPages {
            let (page, response) = try await client.get(type, from: pageURL)
            items.append(contentsOf: page)
            pages += 1
            // Pinned to the first page's origin: `PRIVATE-TOKEN` goes with
            // every page.
            next = client.pinned(CodeHostHTTPClient.nextPageURL(response) ?? nextPageURL(after: pageURL, response: response), to: url)
        }
        return items
    }

    static func nextPageURL(after url: URL, response: HTTPURLResponse) -> URL? {
        guard let nextPage = response.value(forHTTPHeaderField: "X-Next-Page")?.trimmingCharacters(in: .whitespaces),
              !nextPage.isEmpty,
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        var items = components.queryItems?.filter { $0.name != "page" } ?? []
        items.append(URLQueryItem(name: "page", value: nextPage))
        components.queryItems = items
        return components.url
    }

    // MARK: - URLs

    private func url(_ path: String, query: [(String, String)] = []) throws -> URL {
        guard let url = CodeHostHTTPClient.url(apiURL, path: path, query: query) else { throw CodeHostError.invalidResponse }
        return url
    }

    // MARK: - Mapping

    static func map(_ project: GitLabProject) -> CodeRepository {
        let visibility: CodeRepositoryVisibility
        switch project.visibility {
        case "public"?:   visibility = .public
        case "internal"?: visibility = .internal
        default:          visibility = .private
        }
        return CodeRepository(
            host: .gitlab,
            externalId: String(project.id),
            fullPath: project.pathWithNamespace,
            name: project.name,
            defaultBranch: project.defaultBranch,
            webURL: CodeHostWebURL.parse(project.webURL),
            visibility: visibility,
            lastActivityAt: CodeHostDate.parse(project.lastActivityAt),
            summary: project.description
        )
    }

    /// A pipeline's or job's `status` as a state and conclusion.
    static func status(_ raw: String) -> (CodePipelineState, CodePipelineConclusion?) {
        switch raw {
        case "running":
            return (.running, nil)
        case "created", "waiting_for_resource", "preparing", "pending", "scheduled":
            return (.queued, nil)
        case "success":
            return (.completed, .succeeded)
        case "failed":
            return (.completed, .failed)
        case "canceled", "canceling":
            return (.completed, .cancelled)
        case "skipped":
            return (.completed, .skipped)
        default:   // manual
            return (.completed, .neutral)
        }
    }

    static func map(_ pipeline: GitLabPipeline) -> CodePipelineRun {
        let (state, conclusion) = status(pipeline.status)
        // The list has no finish time: its last update stands for it.
        let finishedAt = CodeHostDate.parse(pipeline.finishedAt)
            ?? (state == .completed && pipeline.startedAt == nil ? CodeHostDate.parse(pipeline.updatedAt) : nil)
        return CodePipelineRun(
            id: String(pipeline.id),
            name: pipeline.name,
            branch: pipeline.ref,
            commitSHA: pipeline.sha,
            state: state,
            conclusion: conclusion,
            rawStatus: pipeline.status,
            startedAt: CodeHostDate.parse(pipeline.startedAt) ?? CodeHostDate.parse(pipeline.createdAt),
            finishedAt: finishedAt,
            webURL: CodeHostWebURL.parse(pipeline.webURL),
            author: pipeline.user?.username
        )
    }

    static func map(_ job: GitLabJob, runId: String) -> CodePipelineJob {
        let (state, conclusion) = status(job.status)
        return CodePipelineJob(
            id: String(job.id),
            runId: runId,
            name: job.name,
            stage: job.stage,
            state: state,
            conclusion: conclusion,
            rawStatus: job.status,
            startedAt: CodeHostDate.parse(job.startedAt),
            finishedAt: CodeHostDate.parse(job.finishedAt),
            webURL: CodeHostWebURL.parse(job.webURL),
            steps: [],
            allowsFailure: job.allowFailure ?? false
        )
    }

    static func map(_ request: GitLabMergeRequest) -> CodePullRequest {
        CodePullRequest(
            number: request.iid,
            title: request.title,
            author: request.author?.username,
            createdAt: CodeHostDate.parse(request.createdAt),
            webURL: CodeHostWebURL.parse(request.webURL),
            isDraft: request.draft ?? request.workInProgress ?? false,
            sourceBranch: request.sourceBranch,
            targetBranch: request.targetBranch,
            requestedReviewers: (request.reviewers ?? []).compactMap(\.username)
        )
    }

    static func map(_ commit: GitLabCommit) -> CodeCommit {
        CodeCommit(
            sha: commit.id,
            title: commit.title ?? commit.message?.firstLine ?? "",
            author: commit.authorName,
            date: CodeHostDate.parse(commit.committedDate) ?? CodeHostDate.parse(commit.createdAt),
            webURL: CodeHostWebURL.parse(commit.webURL)
        )
    }
}

// MARK: - Wire types

struct GitLabUser: Decodable {
    let username: String
    let name: String?
}

struct GitLabProject: Decodable {
    let id: Int
    let name: String
    let pathWithNamespace: String
    let defaultBranch: String?
    let webURL: String?
    let visibility: String?
    let lastActivityAt: String?
    let description: String?

    enum CodingKeys: String, CodingKey {
        case id, name, visibility, description
        case pathWithNamespace = "path_with_namespace"
        case defaultBranch = "default_branch"
        case webURL = "web_url"
        case lastActivityAt = "last_activity_at"
    }
}

struct GitLabPipeline: Decodable {
    struct User: Decodable { let username: String? }

    let id: Int
    let name: String?
    let ref: String?
    let sha: String?
    let status: String
    let webURL: String?
    let createdAt: String?
    let startedAt: String?
    let finishedAt: String?
    /// List only (the detail has it too).
    var updatedAt: String? = nil
    /// Detail only.
    var user: User? = nil

    enum CodingKeys: String, CodingKey {
        case id, name, ref, sha, status, user
        case webURL = "web_url"
        case createdAt = "created_at"
        case startedAt = "started_at"
        case finishedAt = "finished_at"
        case updatedAt = "updated_at"
    }
}

struct GitLabJob: Decodable {
    let id: Int
    let name: String
    let stage: String?
    let status: String
    let startedAt: String?
    let finishedAt: String?
    let webURL: String?
    let allowFailure: Bool?

    enum CodingKeys: String, CodingKey {
        case id, name, stage, status
        case startedAt = "started_at"
        case finishedAt = "finished_at"
        case webURL = "web_url"
        case allowFailure = "allow_failure"
    }
}

struct GitLabMergeRequest: Decodable {
    struct Author: Decodable { let username: String? }

    let iid: Int
    let title: String
    let author: Author?
    /// Who is asked to review (GitLab keeps a reviewer after they review;
    /// "awaiting" is "a reviewer of an open merge request" for now).
    var reviewers: [Author]? = nil
    let createdAt: String?
    let webURL: String?
    let draft: Bool?
    let workInProgress: Bool?
    let sourceBranch: String?
    let targetBranch: String?

    enum CodingKeys: String, CodingKey {
        case iid, title, author, draft, reviewers
        case createdAt = "created_at"
        case webURL = "web_url"
        case workInProgress = "work_in_progress"
        case sourceBranch = "source_branch"
        case targetBranch = "target_branch"
    }
}

struct GitLabTag: Decodable {
    struct Commit: Decodable {
        let id: String?
        let createdAt: String?
        let committedDate: String?

        enum CodingKeys: String, CodingKey {
            case id
            case createdAt = "created_at"
            case committedDate = "committed_date"
        }
    }
    let name: String
    let commit: Commit?
}

struct GitLabCommit: Decodable {
    let id: String
    let title: String?
    let message: String?
    let authorName: String?
    let createdAt: String?
    let committedDate: String?
    let webURL: String?

    enum CodingKeys: String, CodingKey {
        case id, title, message
        case authorName = "author_name"
        case createdAt = "created_at"
        case committedDate = "committed_date"
        case webURL = "web_url"
    }
}

struct GitLabComparison: Decodable {
    let commits: [GitLabCommit]
}
