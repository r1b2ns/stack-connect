import Foundation

/// Azure DevOps REST 7.1 with a personal access token (Basic auth, empty user
/// name), in one organization (`https://dev.azure.com/{organization}`). Read
/// only: Git repositories of every project, builds, pull requests, tags and
/// commits. A repository's path is "organization/project/repository".
struct AzureDevOpsCodeHostProvider: CodeHostProviding {

    static let apiVersion = "7.1"

    let host: CodeHostKind = .azureDevOps
    let organization: String
    /// `https://dev.azure.com/{organization}`.
    private let organizationURL: URL
    private let client: CodeHostHTTPClient

    init(token: String, organization: String, baseURL: URL = URL(string: "https://dev.azure.com")!,
         transport: CodeHostHTTPTransport = URLSessionCodeHostTransport()) {
        self.organization = organization
        self.organizationURL = baseURL.appendingPathComponent(organization)
        let basic = Data(":\(token)".utf8).base64EncodedString()
        self.client = CodeHostHTTPClient(
            host: .azureDevOps,
            transport: transport,
            headers: [
                "Authorization": "Basic \(basic)",
                "Accept": "application/json",
                // Without it, an unauthenticated call answers 203 with the
                // sign-in page instead of 401.
                "X-TFS-FedAuthRedirect": "Suppress"
            ]
        )
    }

    // MARK: - CodeHostProviding

    /// A cheap call that needs a valid token and an existing organization:
    /// the first project. Azure DevOps names no user here, so the
    /// organization stands for it.
    func currentUser() async throws -> CodeHostUser {
        do {
            let (data, response) = try await client.get(try url("/_apis/projects", query: [("$top", "1"), ("api-version", Self.apiVersion)]))
            try Self.requireJSON(data, response: response)
            _ = try CodeHostHTTPClient.decode(AzureList<AzureProject>.self, from: data)
            return CodeHostUser(login: organization, displayName: nil, id: await authenticatedUserId())
        } catch CodeHostError.notFound {
            throw CodeHostError.organizationNotFound
        }
    }

    /// The token owner's identity id (`_apis/connectionData`), what pull
    /// request reviewers are keyed by. Best effort: `nil` when unreadable.
    private func authenticatedUserId() async -> String? {
        guard let url = try? url("/_apis/connectionData"),
              let answer = try? await client.get(AzureConnectionData.self, from: url) else { return nil }
        return answer.0.authenticatedUser?.id
    }

    func repositories() async throws -> [CodeRepository] {
        let (data, response) = try await client.get(try url("/_apis/git/repositories", query: [("api-version", Self.apiVersion)]))
        try Self.requireJSON(data, response: response)
        let list = try CodeHostHTTPClient.decode(AzureList<AzureRepository>.self, from: data)
        return list.value
            .filter { $0.isDisabled != true }
            .map { Self.map($0, organization: organization) }
            .sorted { ($0.lastActivityAt ?? .distantPast) > ($1.lastActivityAt ?? .distantPast) }
    }

    func latestPipelineRun(in repository: CodeRepository, branch: String?) async throws -> CodePipelineRun? {
        var query = [
            ("repositoryId", repository.externalId),
            ("repositoryType", "TfsGit"),
            ("$top", "1"),
            ("queryOrder", "queueTimeDescending"),
            ("api-version", Self.apiVersion)
        ]
        if let branch = branch ?? repository.defaultBranch {
            query.append(("branchName", "refs/heads/\(branch)"))
        }
        let (builds, _) = try await client.get(AzureList<AzureBuild>.self, from: try url(projectPath(repository) + "/_apis/build/builds", query: query))
        return builds.value.first.map(Self.map)
    }

    func openPullRequests(in repository: CodeRepository) async throws -> [CodePullRequest] {
        let path = projectPath(repository) + "/_apis/git/repositories/\(repository.externalId)/pullrequests"
        let (list, _) = try await client.get(AzureList<AzurePullRequest>.self, from: try url(path, query: [
            ("searchCriteria.status", "active"),
            ("$top", "100"),
            ("api-version", Self.apiVersion)
        ]))
        return list.value.map { Self.map($0, repositoryURL: repository.webURL) }
    }

    /// One page of `$top=100`, "100+" when full.
    func openPullRequestCount(in repository: CodeRepository) async throws -> CodePullRequestCount {
        let path = projectPath(repository) + "/_apis/git/repositories/\(repository.externalId)/pullrequests"
        let (list, _) = try await client.get(AzureList<AzurePullRequest>.self, from: try url(path, query: [
            ("searchCriteria.status", "active"),
            ("$top", String(CodePullRequestCount.pageSize)),
            ("api-version", Self.apiVersion)
        ]))
        return .page(count: list.value.count)
    }

    func tags(in repository: CodeRepository) async throws -> [CodeTag] {
        let path = projectPath(repository) + "/_apis/git/repositories/\(repository.externalId)/refs"
        var refs: [AzureRef] = []
        var continuation: String?
        var pages = 0
        repeat {
            var query = [("filter", "tags/"), ("peelTags", "true"), ("$top", "100"), ("api-version", Self.apiVersion)]
            if let continuation { query.append(("continuationToken", continuation)) }
            let (list, response) = try await client.get(AzureList<AzureRef>.self, from: try url(path, query: query))
            refs.append(contentsOf: list.value)
            continuation = response.value(forHTTPHeaderField: "x-ms-continuationtoken")
            pages += 1
        } while continuation != nil && pages < 3
        return refs.map { ref in
            CodeTag(
                name: ref.name.removingPrefix("refs/tags/"),
                commitSHA: ref.peeledObjectId ?? ref.objectId,
                date: nil
            )
        }
    }

    func commits(in repository: CodeRepository, since sinceTag: String?, until untilTag: String?) async throws -> [CodeCommit] {
        let path = projectPath(repository) + "/_apis/git/repositories/\(repository.externalId)/commits"
        var query = [("$top", sinceTag == nil ? "30" : "100"), ("api-version", Self.apiVersion)]
        if let untilTag {
            query += [("searchCriteria.itemVersion.version", untilTag), ("searchCriteria.itemVersion.versionType", "tag")]
        } else if let branch = repository.defaultBranch {
            query += [("searchCriteria.itemVersion.version", branch), ("searchCriteria.itemVersion.versionType", "branch")]
        }
        if let sinceTag {
            query += [("searchCriteria.compareVersion.version", sinceTag), ("searchCriteria.compareVersion.versionType", "tag")]
        }
        let (list, _) = try await client.get(AzureList<AzureCommit>.self, from: try url(path, query: query))
        return list.value.map(Self.map)
    }

    // MARK: - Today

    /// The builds queued since `since` (`minTime` with
    /// `queueTimeDescending`), plus those still in progress that were queued
    /// earlier (a second call: `minTime` would leave them out).
    func recentPipelineRuns(in repository: CodeRepository, since: Date) async throws -> [CodePipelineRun] {
        let path = projectPath(repository) + "/_apis/build/builds"
        let common = [
            ("repositoryId", repository.externalId),
            ("repositoryType", "TfsGit"),
            ("queryOrder", "queueTimeDescending"),
            ("$top", "100"),
            ("api-version", Self.apiVersion)
        ]
        let (recent, _) = try await client.get(AzureList<AzureBuild>.self, from: try url(path, query: common + [("minTime", GitHubCodeHostProvider.isoDate(since))]))
        let (inProgress, _) = try await client.get(AzureList<AzureBuild>.self, from: try url(path, query: common + [("statusFilter", "inProgress")]))
        var seen = Set<Int>()
        let builds = (recent.value + inProgress.value).filter { seen.insert($0.id).inserted }
        return builds.map(Self.map).sorted { ($0.startedAt ?? .distantPast) > ($1.startedAt ?? .distantPast) }
    }

    func pipelineRun(id: String, in repository: CodeRepository) async throws -> CodePipelineRun? {
        let path = projectPath(repository) + "/_apis/build/builds/\(CodeHostHTTPClient.segment(id))"
        do {
            let (data, response) = try await client.get(try url(path, query: [("api-version", Self.apiVersion)]))
            try Self.requireJSON(data, response: response)
            return Self.map(try CodeHostHTTPClient.decode(AzureBuild.self, from: data))
        } catch CodeHostError.notFound {
            return nil
        }
    }

    /// The build timeline's `Job` records, by stage then order, each with
    /// its `Task` records as steps (YAML pipelines put a `Phase` between
    /// Stage and Job). A build that hasn't started has no timeline yet.
    func pipelineJobs(of run: CodePipelineRun, in repository: CodeRepository) async throws -> [CodePipelineJob] {
        let path = projectPath(repository) + "/_apis/build/builds/\(CodeHostHTTPClient.segment(run.id))/timeline"
        let (data, response) = try await client.get(try url(path, query: [("api-version", Self.apiVersion)]))
        try Self.requireJSON(data, response: response)
        guard !data.isEmpty, let timeline = try? CodeHostHTTPClient.decode(AzureTimeline.self, from: data) else { return [] }
        return Self.jobs(from: timeline.records ?? [], run: run)
    }

    /// The failing step's error messages (`issues`), which usually say it
    /// all; else the last lines of its log (`startLine` from the log's
    /// `lineCount`).
    func failingLogExcerpt(of job: CodePipelineJob, in repository: CodeRepository) async throws -> String? {
        guard let step = job.failingStep else { return nil }
        if !step.errorMessages.isEmpty {
            return CodeHostLogExcerpt.tail(ofLines: step.errorMessages.flatMap { $0.components(separatedBy: "\n") })
        }
        guard let logId = step.logId else { return nil }
        let logsPath = projectPath(repository) + "/_apis/build/builds/\(CodeHostHTTPClient.segment(job.runId))/logs"
        var query = [("api-version", Self.apiVersion)]
        if let logs = try? await client.get(AzureList<AzureBuildLog>.self, from: try url(logsPath, query: query)).0,
           let lineCount = logs.value.first(where: { String($0.id) == logId })?.lineCount, lineCount > 0 {
            let start = max(1, lineCount - CodeHostLogExcerpt.lineCount * 2 + 1)
            query += [("startLine", String(start)), ("endLine", String(lineCount))]
        }
        do {
            let (data, response) = try await client.get(try url("\(logsPath)/\(CodeHostHTTPClient.segment(logId))", query: query))
            try Self.requireJSON(data, response: response)
            let lines = try CodeHostHTTPClient.decode(AzureList<String>.self, from: data).value
            return CodeHostLogExcerpt.tail(ofLines: lines)
        } catch CodeHostError.notFound {
            return nil
        }
    }

    // MARK: - URLs

    /// `/{project}`, read from the repository's path
    /// ("organization/project/repository").
    private func projectPath(_ repository: CodeRepository) -> String {
        let components = repository.fullPath.split(separator: "/", omittingEmptySubsequences: false)
        let project = components.count >= 3 ? String(components[1]) : repository.namespace
        return "/" + CodeHostHTTPClient.segment(project)
    }

    private func url(_ path: String, query: [(String, String)] = []) throws -> URL {
        guard let url = CodeHostHTTPClient.url(organizationURL, path: path, query: query) else { throw CodeHostError.invalidResponse }
        return url
    }

    /// Azure DevOps answers 203 with an HTML sign-in page for a token it
    /// doesn't accept (despite `X-TFS-FedAuthRedirect`, on some proxies).
    static func requireJSON(_ data: Data, response: HTTPURLResponse) throws {
        let contentType = response.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        if response.statusCode == 203 || contentType.contains("text/html") {
            throw CodeHostError.invalidToken
        }
    }

    // MARK: - Mapping

    static func map(_ repository: AzureRepository, organization: String) -> CodeRepository {
        let project = repository.project?.name ?? ""
        return CodeRepository(
            host: .azureDevOps,
            externalId: repository.id,
            fullPath: "\(organization)/\(project)/\(repository.name)",
            name: repository.name,
            defaultBranch: repository.defaultBranch?.removingPrefix("refs/heads/"),
            webURL: CodeHostWebURL.parse(repository.webUrl),
            visibility: repository.project?.visibility == "public" ? .public : .private,
            lastActivityAt: CodeHostDate.parse(repository.project?.lastUpdateTime),
            summary: repository.project?.description
        )
    }

    static func map(_ build: AzureBuild) -> CodePipelineRun {
        let state: CodePipelineState
        switch build.status {
        case "completed":               state = .completed
        case "inProgress", "cancelling": state = .running
        default:                        state = .queued   // notStarted, postponed
        }
        let conclusion: CodePipelineConclusion?
        switch build.result {
        case "succeeded"?:          conclusion = .succeeded
        case "failed"?:             conclusion = .failed
        case "canceled"?:           conclusion = .cancelled
        case "partiallySucceeded"?: conclusion = .neutral
        default:                    conclusion = state == .completed ? .neutral : nil
        }
        let message = build.triggerInfo?["ci.message"]?.firstLine
        return CodePipelineRun(
            id: String(build.id),
            name: build.definition?.name ?? build.buildNumber,
            branch: build.sourceBranch?.removingPrefix("refs/heads/"),
            commitSHA: build.sourceVersion,
            state: state,
            conclusion: state == .completed ? conclusion : nil,
            rawStatus: build.result ?? build.status ?? "",
            startedAt: CodeHostDate.parse(build.startTime) ?? CodeHostDate.parse(build.queueTime),
            finishedAt: CodeHostDate.parse(build.finishTime),
            webURL: CodeHostWebURL.parse(build.links?.web?.href),
            workflowId: build.definition?.id.map(String.init),
            title: message.flatMap { $0.isEmpty ? nil : $0 },
            author: build.requestedFor?.displayName
        )
    }

    /// A timeline record's `state` and `result`.
    static func status(state raw: String?, result: String?) -> (CodePipelineState, CodePipelineConclusion?) {
        switch raw {
        case "completed"?:
            switch result {
            case "succeeded"?, "succeededWithIssues"?: return (.completed, .succeeded)
            case "failed"?:                            return (.completed, .failed)
            case "canceled"?, "abandoned"?:            return (.completed, .cancelled)
            case "skipped"?:                           return (.completed, .skipped)
            default:                                   return (.completed, .neutral)
            }
        case "inProgress"?:
            return (.running, nil)
        default:
            return (.queued, nil)   // pending
        }
    }

    /// The jobs of a timeline: `Job` records ordered by their stage's order
    /// then their own, with their stage's name and their `Task` children.
    static func jobs(from records: [AzureTimelineRecord], run: CodePipelineRun) -> [CodePipelineJob] {
        let byId = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func stage(of record: AzureTimelineRecord) -> AzureTimelineRecord? {
            var current = record.parentId.flatMap { byId[$0] }
            var hops = 0
            while let node = current, hops < 8 {
                if node.type == "Stage" { return node }
                current = node.parentId.flatMap { byId[$0] }
                hops += 1
            }
            return nil
        }
        let jobs = records.filter { $0.type == "Job" }.sorted { lhs, rhs in
            let lhsStage = stage(of: lhs)?.order ?? 0
            let rhsStage = stage(of: rhs)?.order ?? 0
            if lhsStage != rhsStage { return lhsStage < rhsStage }
            return (lhs.order ?? 0) < (rhs.order ?? 0)
        }
        return jobs.map { job in
            let (state, conclusion) = status(state: job.state, result: job.result)
            let steps = records.filter { $0.type == "Task" && $0.parentId == job.id }
                .sorted { ($0.order ?? 0) < ($1.order ?? 0) }
                .map { task -> CodePipelineStep in
                    let (taskState, taskConclusion) = status(state: task.state, result: task.result)
                    return CodePipelineStep(
                        number: task.order ?? 0,
                        name: task.name ?? "",
                        state: taskState,
                        conclusion: taskConclusion,
                        logId: task.log?.id.map(String.init),
                        errorMessages: (task.issues ?? []).filter { $0.type == "error" }.compactMap(\.message)
                    )
                }
            return CodePipelineJob(
                id: job.id,
                runId: run.id,
                name: job.name ?? "",
                stage: stage(of: job)?.name,
                state: state,
                conclusion: conclusion,
                rawStatus: job.result ?? job.state ?? "",
                startedAt: CodeHostDate.parse(job.startTime),
                finishedAt: CodeHostDate.parse(job.finishTime),
                webURL: run.webURL,
                steps: steps
            )
        }
    }

    static func map(_ pull: AzurePullRequest, repositoryURL: URL?) -> CodePullRequest {
        CodePullRequest(
            number: pull.pullRequestId,
            title: pull.title,
            author: pull.createdBy?.displayName,
            createdAt: CodeHostDate.parse(pull.creationDate),
            webURL: CodeHostWebURL.sanitized(repositoryURL).map { $0.appendingPathComponent("pullrequest").appendingPathComponent(String(pull.pullRequestId)) },
            isDraft: pull.isDraft ?? false,
            sourceBranch: pull.sourceRefName?.removingPrefix("refs/heads/"),
            targetBranch: pull.targetRefName?.removingPrefix("refs/heads/"),
            // Without a vote yet, not declined; teams and groups left out.
            requestedReviewers: (pull.reviewers ?? [])
                .filter { ($0.vote ?? 0) == 0 && $0.hasDeclined != true && $0.isContainer != true }
                .compactMap(\.id)
        )
    }

    static func map(_ commit: AzureCommit) -> CodeCommit {
        CodeCommit(
            sha: commit.commitId,
            title: commit.comment?.firstLine ?? "",
            author: commit.author?.name,
            date: CodeHostDate.parse(commit.author?.date),
            webURL: CodeHostWebURL.parse(commit.remoteUrl)
        )
    }
}

// MARK: - Wire types

struct AzureList<Item: Decodable>: Decodable {
    let value: [Item]
}

struct AzureProject: Decodable {
    let id: String?
    let name: String?
    let visibility: String?
    let lastUpdateTime: String?
    let description: String?
}

struct AzureRepository: Decodable {
    let id: String
    let name: String
    let project: AzureProject?
    let defaultBranch: String?
    let webUrl: String?
    let isDisabled: Bool?
}

struct AzureBuild: Decodable {
    struct Definition: Decodable {
        var id: Int? = nil
        let name: String?
    }
    struct Links: Decodable {
        struct Link: Decodable { let href: String? }
        let web: Link?
    }
    struct Identity: Decodable { let displayName: String? }

    let id: Int
    let buildNumber: String?
    let status: String?
    let result: String?
    let queueTime: String?
    let startTime: String?
    let finishTime: String?
    let sourceBranch: String?
    let sourceVersion: String?
    let definition: Definition?
    let links: Links?
    var requestedFor: Identity? = nil
    /// CI builds: `ci.message` (the commit's message), `ci.sourceSha`…
    var triggerInfo: AzureStringMap? = nil

    enum CodingKeys: String, CodingKey {
        case id, buildNumber, status, result, queueTime, startTime, finishTime, sourceBranch, sourceVersion, definition
        case requestedFor, triggerInfo
        case links = "_links"
    }
}

/// A JSON object read as its string values only (a value of another type
/// is skipped instead of failing the whole build).
struct AzureStringMap: Decodable {
    let values: [String: String]

    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        var values: [String: String] = [:]
        for key in container.allKeys {
            if let value = try? container.decode(String.self, forKey: key) {
                values[key.stringValue] = value
            }
        }
        self.values = values
    }

    subscript(key: String) -> String? { values[key] }
}

struct AzureTimeline: Decodable {
    let records: [AzureTimelineRecord]?
}

struct AzureTimelineRecord: Decodable {
    struct Log: Decodable { let id: Int? }
    struct Issue: Decodable {
        let type: String?
        let message: String?
    }

    let id: String
    let parentId: String?
    let type: String?
    let name: String?
    let order: Int?
    let state: String?
    let result: String?
    let startTime: String?
    let finishTime: String?
    let log: Log?
    let issues: [Issue]?
}

struct AzureBuildLog: Decodable {
    let id: Int
    let lineCount: Int?
}

struct AzureConnectionData: Decodable {
    struct User: Decodable { let id: String? }
    let authenticatedUser: User?
}

struct AzurePullRequest: Decodable {
    struct Identity: Decodable { let displayName: String? }
    struct Reviewer: Decodable {
        let id: String?
        /// 10 approved, 5 with suggestions, 0 none, -5 waiting, -10 rejected.
        let vote: Int?
        let hasDeclined: Bool?
        /// A team or group.
        let isContainer: Bool?
    }

    let pullRequestId: Int
    let title: String
    let createdBy: Identity?
    let creationDate: String?
    let isDraft: Bool?
    let sourceRefName: String?
    let targetRefName: String?
    var reviewers: [Reviewer]? = nil
}

struct AzureRef: Decodable {
    let name: String
    let objectId: String?
    let peeledObjectId: String?
}

struct AzureCommit: Decodable {
    struct Person: Decodable {
        let name: String?
        let date: String?
    }
    let commitId: String
    let comment: String?
    let author: Person?
    let remoteUrl: String?
}

// MARK: - Helpers

extension String {
    func removingPrefix(_ prefix: String) -> String {
        hasPrefix(prefix) ? String(dropFirst(prefix.count)) : self
    }
}
