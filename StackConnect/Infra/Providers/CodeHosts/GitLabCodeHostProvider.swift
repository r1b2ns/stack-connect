import Foundation

/// GitLab REST v4 with a personal access token (`PRIVATE-TOKEN`), on
/// gitlab.com or a self-managed instance. Read only: projects (nested group
/// paths), pipelines, merge requests, tags and commits. Pagination follows the
/// `Link` header (keyset or offset), falling back to `X-Next-Page`.
struct GitLabCodeHostProvider: CodeHostProviding {

    let host: CodeHostKind = .gitlab
    /// `{instance}/api/v4`.
    private let apiURL: URL
    let client: CodeHostHTTPClient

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
            // The numeric id goes to the push relay (`actorIds`): merge
            // request and note deliveries name their author only by it.
            return CodeHostUser(login: user.username, displayName: user.name, id: user.id.map(String.init))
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
    /// Every job of the pipeline (all pages), those not started included
    /// (`created`, `manual`, `scheduled`…), and its bridges (trigger jobs of
    /// child / downstream pipelines, with the downstream pipeline's status;
    /// best effort), stage by stage. The jobs API has no stage index: jobs
    /// are created stage by stage when the pipeline is, so a stage's lowest
    /// job id gives its place. Retried jobs are read too (a retry gets a new,
    /// higher id, which would move a one-job stage to the end) and only the
    /// latest of each name is kept.
    func pipelineJobs(of run: CodePipelineRun, in repository: CodeRepository) async throws -> [CodePipelineJob] {
        let base = "/projects/\(repository.externalId)/pipelines/\(CodeHostHTTPClient.segment(run.id))"
        let jobs = try await client.getAllPages([GitLabJob].self, from: try url("\(base)/jobs", query: [
            ("per_page", "100"),
            ("include_retried", "true")
        ]))
        let bridges: [GitLabBridge]
        do {
            bridges = try await client.getAllPages([GitLabBridge].self, from: try url("\(base)/bridges", query: [("per_page", "100")]))
        } catch {
            Log.print.notice("[GitLab] Bridges unavailable: \(CodeHostError.from(error).category, privacy: .public)")
            bridges = []
        }
        return Self.jobs(jobs, bridges: bridges, runId: run.id)
    }

    /// `jobs` and `bridges` in stage order (by each stage's lowest id), then
    /// by id; the latest job of each name per stage.
    static func jobs(_ jobs: [GitLabJob], bridges: [GitLabBridge], runId: String) -> [CodePipelineJob] {
        let all: [(id: Int, job: CodePipelineJob)] = jobs.map { ($0.id, map($0, runId: runId)) }
            + bridges.map { ($0.id, map($0, runId: runId)) }
        var stageOrder: [String: Int] = [:]
        var latest: [String: (id: Int, job: CodePipelineJob)] = [:]
        for entry in all {
            let stage = entry.job.stage ?? ""
            stageOrder[stage] = min(stageOrder[stage] ?? .max, entry.id)
            let key = "\(stage)\u{1F}\(entry.job.name)"
            if let current = latest[key], current.id > entry.id { continue }
            latest[key] = entry
        }
        return latest.values.sorted { lhs, rhs in
            let lhsStage = stageOrder[lhs.job.stage ?? ""] ?? .max
            let rhsStage = stageOrder[rhs.job.stage ?? ""] ?? .max
            if lhsStage != rhsStage { return lhsStage < rhsStage }
            return lhs.id < rhs.id
        }.map(\.job)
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

    // MARK: - Today, activity

    /// The most merge requests whose notes a listing reads.
    static let mergeRequestNotesLimit = 10

    /// Merge requests have no "notes since": the merge requests updated
    /// since `since` (a new note bumps `updated_at`), at most
    /// `mergeRequestNotesLimit` with notes, then each one's notes, newest
    /// update first; the notes created since `since`, system ones left out.
    /// A merge request whose notes can't be read is skipped (an
    /// account-wide failure ends the listing).
    func pullRequestComments(in repository: CodeRepository, since: Date, pullRequests: [CodePullRequest]) async throws -> [CodeComment] {
        let base = "/projects/\(repository.externalId)/merge_requests"
        let (requests, _) = try await client.get([GitLabMergeRequest].self, from: try url(base, query: [
            ("updated_after", GitHubCodeHostProvider.isoDate(since)),
            ("order_by", "updated_at"),
            ("sort", "desc"),
            ("state", "all"),
            ("per_page", "50")
        ]))
        let withNotes = requests.filter { ($0.userNotesCount ?? 1) > 0 }.prefix(Self.mergeRequestNotesLimit)
        var comments: [CodeComment] = []
        for request in withNotes {
            do {
                let (notes, _) = try await client.get([CodeHostLossy<GitLabNote>].self, from: try url("\(base)/\(request.iid)/notes", query: [
                    ("order_by", "updated_at"),
                    ("sort", "desc"),
                    ("per_page", "100")
                ]))
                comments += notes.compactMap(\.value).compactMap { Self.map($0, mergeRequest: request) }
            } catch {
                let codeHostError = CodeHostError.from(error)
                if codeHostError.isAccountWide { throw codeHostError }
            }
        }
        return comments
            .filter { $0.createdAt >= since }
            .sorted { ($0.createdAt, $0.id) > ($1.createdAt, $1.id) }
    }

    /// `GET /projects/:id/events?after=<day before since>` (one page of
    /// 100): `after` takes a date only (UTC) and excludes that day, so the
    /// day before is asked and the events are filtered by time here.
    func activity(in repository: CodeRepository, since: Date) async throws -> [CodeActivityEvent] {
        let (events, _) = try await client.get([CodeHostLossy<GitLabEvent>].self, from: try url("/projects/\(repository.externalId)/events", query: [
            ("after", Self.dayBefore(since)),
            ("sort", "desc"),
            ("per_page", "100")
        ]))
        return events.compactMap(\.value)
            .compactMap { Self.map($0, repository: repository) }
            .filter { $0.date >= since }
            .sorted { ($0.date, $0.id) > ($1.date, $1.id) }
    }

    /// "2026-12-06" for any time on 2026-12-07 (UTC).
    static func dayBefore(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let previous = calendar.date(byAdding: .day, value: -1, to: date) ?? date
        let parts = calendar.dateComponents([.year, .month, .day], from: previous)
        return String(format: "%04d-%02d-%02d", parts.year ?? 1970, parts.month ?? 1, parts.day ?? 1)
    }

    static func map(_ note: GitLabNote, mergeRequest: GitLabMergeRequest) -> CodeComment? {
        guard note.system != true, let createdAt = CodeHostDate.parse(note.createdAt) else { return nil }
        let web = CodeHostWebURL.parse(mergeRequest.webURL)
        return CodeComment(
            id: "note.\(note.id)",
            pullRequestNumber: mergeRequest.iid,
            author: note.author?.username,
            body: CodeComment.excerpt(note.body),
            filePath: note.position?.newPath ?? note.position?.oldPath,
            line: note.position?.newLine ?? note.position?.oldLine,
            createdAt: createdAt,
            webURL: web.flatMap { URL(string: "\($0.absoluteString)#note_\(note.id)") }
        )
    }

    /// One project event as activity; `nil` for the kinds Today doesn't
    /// show (issues, branch deletions, wiki…).
    static func map(_ event: GitLabEvent, repository: CodeRepository) -> CodeActivityEvent? {
        guard let date = CodeHostDate.parse(event.createdAt) else { return nil }
        let id = String(event.id)
        let actor = event.author?.username ?? event.authorUsername
        let web = CodeHostWebURL.sanitized(repository.webURL)
        let action = event.actionName ?? ""
        if let push = event.pushData, action.hasPrefix("pushed") {
            guard push.action != "removed", let ref = push.ref else { return nil }
            if push.refType == "tag" {
                return CodeActivityEvent(id: id, kind: .tag, actor: actor, ref: ref, title: nil, number: nil, date: date,
                                         webURL: web?.appendingPathComponent("-/tags/\(ref)"))
            }
            return CodeActivityEvent(id: id, kind: .push, actor: actor, ref: ref, title: push.commitTitle, number: nil, date: date,
                                     webURL: web?.appendingPathComponent("-/commits/\(ref)"), commitCount: push.commitCount)
        }
        let isMergeRequest = event.targetType == "MergeRequest"
        func mergeRequestURL(_ iid: Int?) -> URL? {
            iid.flatMap { web?.appendingPathComponent("-/merge_requests/\($0)") }
        }
        switch action {
        case "accepted" where isMergeRequest:
            return CodeActivityEvent(id: id, kind: .merge, actor: actor, ref: nil, title: event.targetTitle, number: event.targetIid,
                                     date: date, webURL: mergeRequestURL(event.targetIid))
        case "opened" where isMergeRequest:
            return CodeActivityEvent(id: id, kind: .pullRequestOpened, actor: actor, ref: nil, title: event.targetTitle,
                                     number: event.targetIid, date: date, webURL: mergeRequestURL(event.targetIid))
        case "commented on":
            guard event.note?.noteableType == "MergeRequest", event.note?.system != true else { return nil }
            let iid = event.note?.noteableIid
            return CodeActivityEvent(id: id, kind: .comment, actor: actor, ref: nil, title: event.targetTitle, number: iid,
                                     date: date, webURL: mergeRequestURL(iid))
        default:
            return nil
        }
    }

    // MARK: - Pagination

    func allPages<Item: Decodable>(_ type: [Item].Type, from url: URL) async throws -> [Item] {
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

    func url(_ path: String, query: [(String, String)] = []) throws -> URL {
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
            author: pipeline.user?.username,
            runNumber: pipeline.iid.map(String.init),
            trigger: pipeline.source.map(Self.trigger),
            pullRequestNumber: pipeline.ref.flatMap(Self.mergeRequestNumber)
        )
    }

    /// "refs/merge-requests/12/head" (a merge request pipeline's ref) → 12.
    static func mergeRequestNumber(fromRef ref: String) -> Int? {
        let prefix = "refs/merge-requests/"
        guard ref.hasPrefix(prefix) else { return nil }
        return Int(ref.dropFirst(prefix.count).prefix { $0.isNumber })
    }

    /// A pipeline's `source` as a trigger.
    static func trigger(_ source: String) -> CodePipelineTrigger {
        switch source {
        case "push":                                                      return .push
        case "merge_request_event", "external_pull_request_event":        return .pullRequest
        case "web":                                                       return .manual
        case "schedule":                                                  return .schedule
        default:                                                          return .other
        }
    }

    /// A job's `status`: like a pipeline's, but a job not started says why
    /// (`created`: an earlier stage first; `manual`: someone has to play it).
    static func jobStatus(_ raw: String) -> (CodePipelineState, CodePipelineConclusion?, CodePipelineJobHold?) {
        switch raw {
        case "created": return (.queued, nil, .previousStage)
        case "manual":  return (.queued, nil, .manualApproval)
        default:
            let (state, conclusion) = status(raw)
            return (state, conclusion, nil)
        }
    }

    static func map(_ job: GitLabJob, runId: String) -> CodePipelineJob {
        let (state, conclusion, hold) = jobStatus(job.status)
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
            allowsFailure: job.allowFailure ?? false,
            hold: hold
        )
    }

    /// A bridge as a job: the downstream pipeline's status once it exists,
    /// else the bridge's own (`created`, `manual`…). It has no trace.
    static func map(_ bridge: GitLabBridge, runId: String) -> CodePipelineJob {
        let raw = bridge.downstreamPipeline?.status ?? bridge.status
        let (state, conclusion, hold) = jobStatus(raw)
        return CodePipelineJob(
            id: String(bridge.id),
            runId: runId,
            name: bridge.name,
            stage: bridge.stage,
            state: state,
            conclusion: conclusion,
            rawStatus: raw,
            startedAt: CodeHostDate.parse(bridge.startedAt),
            finishedAt: CodeHostDate.parse(bridge.finishedAt),
            webURL: CodeHostWebURL.parse(bridge.downstreamPipeline?.webURL) ?? CodeHostWebURL.parse(bridge.webURL),
            steps: [],
            allowsFailure: bridge.allowFailure ?? false,
            hold: hold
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
            requestedReviewers: (request.reviewers ?? []).compactMap(\.username),
            headSHA: request.sha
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
    /// The numeric user id (`nil` when an instance leaves it out).
    var id: Int? = nil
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
    var iid: Int? = nil
    /// "push", "web", "schedule", "merge_request_event"…
    var source: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, name, ref, sha, status, user, iid, source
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

/// A trigger job (`/pipelines/:id/bridges`) starting a child or downstream
/// pipeline.
struct GitLabBridge: Decodable {
    struct Downstream: Decodable {
        let status: String?
        let webURL: String?

        enum CodingKeys: String, CodingKey {
            case status
            case webURL = "web_url"
        }
    }

    let id: Int
    let name: String
    let stage: String?
    let status: String
    let startedAt: String?
    let finishedAt: String?
    let webURL: String?
    let allowFailure: Bool?
    let downstreamPipeline: Downstream?

    enum CodingKeys: String, CodingKey {
        case id, name, stage, status
        case startedAt = "started_at"
        case finishedAt = "finished_at"
        case webURL = "web_url"
        case allowFailure = "allow_failure"
        case downstreamPipeline = "downstream_pipeline"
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
    /// Comments on it (system notes left out).
    var userNotesCount: Int? = nil
    /// The source branch's head commit.
    var sha: String? = nil
    /// The list says whether it conflicts with the target.
    var hasConflicts: Bool? = nil
    /// "opened", "closed", "locked" or "merged" (the Closed chip).
    var state: String? = nil
    var mergedAt: String? = nil
    var closedAt: String? = nil

    enum CodingKeys: String, CodingKey {
        case iid, title, author, draft, reviewers, sha, state
        case mergedAt = "merged_at"
        case closedAt = "closed_at"
        case hasConflicts = "has_conflicts"
        case createdAt = "created_at"
        case webURL = "web_url"
        case workInProgress = "work_in_progress"
        case sourceBranch = "source_branch"
        case targetBranch = "target_branch"
        case userNotesCount = "user_notes_count"
    }
}

/// A merge request note (`/merge_requests/:iid/notes`); a `DiffNote` has a
/// `position`.
struct GitLabNote: Decodable {
    struct Author: Decodable { let username: String? }
    struct Position: Decodable {
        let newPath: String?
        let oldPath: String?
        let newLine: Int?
        let oldLine: Int?

        enum CodingKeys: String, CodingKey {
            case newPath = "new_path"
            case oldPath = "old_path"
            case newLine = "new_line"
            case oldLine = "old_line"
        }
    }

    let id: Int
    let body: String?
    let author: Author?
    let createdAt: String?
    let system: Bool?
    let position: Position?

    enum CodingKeys: String, CodingKey {
        case id, body, author, system, position
        case createdAt = "created_at"
    }
}

/// A project event (`/projects/:id/events`).
struct GitLabEvent: Decodable {
    struct Author: Decodable { let username: String? }
    struct PushData: Decodable {
        let commitCount: Int?
        /// "pushed", "created" or "removed".
        let action: String?
        /// "branch" or "tag".
        let refType: String?
        let ref: String?
        let commitTitle: String?

        enum CodingKeys: String, CodingKey {
            case action, ref
            case commitCount = "commit_count"
            case refType = "ref_type"
            case commitTitle = "commit_title"
        }
    }
    struct Note: Decodable {
        let noteableType: String?
        let noteableIid: Int?
        let system: Bool?

        enum CodingKeys: String, CodingKey {
            case system
            case noteableType = "noteable_type"
            case noteableIid = "noteable_iid"
        }
    }

    let id: Int
    let actionName: String?
    let targetType: String?
    let targetIid: Int?
    let targetTitle: String?
    let author: Author?
    let authorUsername: String?
    let createdAt: String?
    let pushData: PushData?
    let note: Note?

    enum CodingKeys: String, CodingKey {
        case id, author, note
        case actionName = "action_name"
        case targetType = "target_type"
        case targetIid = "target_iid"
        case targetTitle = "target_title"
        case authorUsername = "author_username"
        case createdAt = "created_at"
        case pushData = "push_data"
    }
}

struct GitLabTag: Decodable {
    struct Commit: Decodable {
        let id: String?
        let createdAt: String?
        let committedDate: String?
        let title: String?
        let authorName: String?

        enum CodingKeys: String, CodingKey {
            case id, title
            case createdAt = "created_at"
            case committedDate = "committed_date"
            case authorName = "author_name"
        }
    }
    /// Present (non-null) when a release is attached to the tag.
    struct Release: Decodable {
        let tagName: String?

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
        }
    }
    let name: String
    let commit: Commit?
    /// An annotated tag's message; `null` or empty for a lightweight one.
    var message: String? = nil
    var release: Release? = nil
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
