import Foundation

/// Azure DevOps REST 7.1 with a personal access token (Basic auth, empty user
/// name), in one organization (`https://dev.azure.com/{organization}`). Read
/// only: Git repositories of every project, builds, pull requests, tags and
/// commits. A repository's path is "organization/project/repository".
struct AzureDevOpsCodeHostProvider: CodeHostProviding, CodeHostOrganizationNaming {

    static let apiVersion = "7.1"

    let host: CodeHostKind = .azureDevOps
    let organization: String
    /// `https://dev.azure.com/{organization}`.
    private let organizationURL: URL
    let client: CodeHostHTTPClient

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

    /// The organization as Azure DevOps spells it (`_apis/connectionData`,
    /// its access point), `nil` when unreadable or naming another
    /// organization than the one typed.
    func canonicalOrganization() async -> String? {
        guard let url = try? url("/_apis/connectionData"),
              let answer = try? await client.get(AzureConnectionData.self, from: url),
              let name = answer.0.organizationName,
              name.caseInsensitiveCompare(organization) == .orderedSame else { return nil }
        return name
    }

    /// The token owner's identity id (`_apis/connectionData`), what pull
    /// request reviewers are keyed by. Best effort: `nil` when unreadable.
    func authenticatedUserId() async -> String? {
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
        try await latestPipelineRun(in: repository, ref: branch.map(CodeRef.branch))
    }

    /// `branchName=refs/heads/<branch>` or `refs/tags/<tag>`.
    func latestPipelineRun(in repository: CodeRepository, ref: CodeRef?) async throws -> CodePipelineRun? {
        var query = [
            ("repositoryId", repository.externalId),
            ("repositoryType", "TfsGit"),
            ("$top", "1"),
            ("queryOrder", "queueTimeDescending"),
            ("api-version", Self.apiVersion)
        ]
        if let ref = ref ?? repository.defaultBranch.map(CodeRef.branch) {
            query.append(("branchName", ref.fullName))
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

    // MARK: - Today, activity

    /// The most pull requests whose threads a listing reads.
    static let threadPullRequestLimit = 10
    /// The completed pull requests a listing reads.
    static let completedPullRequestLimit = 50

    /// Pull requests can't be filtered by update time: the threads of the
    /// active `pullRequests` (newest first, at most
    /// `threadPullRequestLimit`); the text comments published since `since`
    /// (deleted ones and system threads — votes, ref updates — left out). A
    /// pull request whose threads can't be read is skipped (an account-wide
    /// failure ends the listing).
    func pullRequestComments(in repository: CodeRepository, since: Date, pullRequests: [CodePullRequest]) async throws -> [CodeComment] {
        let candidates = pullRequests
            .sorted { ($0.createdAt ?? .distantPast, $0.number) > ($1.createdAt ?? .distantPast, $1.number) }
            .prefix(Self.threadPullRequestLimit)
        var comments: [CodeComment] = []
        for pull in candidates {
            let path = projectPath(repository) + "/_apis/git/repositories/\(repository.externalId)/pullRequests/\(pull.number)/threads"
            do {
                let (data, response) = try await client.get(try url(path, query: [("api-version", Self.apiVersion)]))
                try Self.requireJSON(data, response: response)
                let threads = try CodeHostHTTPClient.decode(AzureList<CodeHostLossy<AzureThread>>.self, from: data).value.compactMap(\.value)
                comments += Self.comments(from: threads, pullRequest: pull, since: since)
            } catch {
                let codeHostError = CodeHostError.from(error)
                if codeHostError.isAccountWide { throw codeHostError }
            }
        }
        return comments.sorted { ($0.createdAt, $0.id) > ($1.createdAt, $1.id) }
    }

    /// The text comments of `threads` published since `since`.
    static func comments(from threads: [AzureThread], pullRequest: CodePullRequest, since: Date) -> [CodeComment] {
        threads
            .filter { $0.isDeleted != true && !$0.isSystem }
            .flatMap { thread in
                (thread.comments ?? []).compactMap { comment -> CodeComment? in
                    guard comment.isDeleted != true,
                          comment.commentType == nil || comment.commentType == "text",
                          let published = CodeHostDate.parse(comment.publishedDate), published >= since else { return nil }
                    return CodeComment(
                        id: "thread.\(pullRequest.number).\(thread.id).\(comment.id)",
                        pullRequestNumber: pullRequest.number,
                        author: comment.author?.displayName ?? comment.author?.uniqueName,
                        body: CodeComment.excerpt(comment.content),
                        filePath: thread.threadContext?.filePath.map { $0.hasPrefix("/") ? String($0.dropFirst()) : $0 },
                        line: thread.threadContext?.rightFileStart?.line ?? thread.threadContext?.leftFileStart?.line,
                        createdAt: published,
                        webURL: pullRequest.webURL.flatMap { URL(string: "\($0.absoluteString)?discussionId=\(thread.id)") }
                    )
                }
            }
    }

    /// The pushes since `since` (each branch or tag it updated, deletions
    /// left out) and the pull requests completed since then (merges).
    func activity(in repository: CodeRepository, since: Date) async throws -> [CodeActivityEvent] {
        let repositoryPath = projectPath(repository) + "/_apis/git/repositories/\(repository.externalId)"
        let (pushData, pushResponse) = try await client.get(try url(repositoryPath + "/pushes", query: [
            ("searchCriteria.fromDate", GitHubCodeHostProvider.isoDate(since)),
            ("searchCriteria.includeRefUpdates", "true"),
            ("$top", "100"),
            ("api-version", Self.apiVersion)
        ]))
        try Self.requireJSON(pushData, response: pushResponse)
        let pushes = try CodeHostHTTPClient.decode(AzureList<CodeHostLossy<AzurePush>>.self, from: pushData).value.compactMap(\.value)

        let (pulls, _) = try await client.get(AzureList<CodeHostLossy<AzurePullRequest>>.self, from: try url(repositoryPath + "/pullrequests", query: [
            ("searchCriteria.status", "completed"),
            ("searchCriteria.queryTimeRangeType", "closed"),
            ("searchCriteria.minTime", GitHubCodeHostProvider.isoDate(since)),
            ("$top", String(Self.completedPullRequestLimit)),
            ("api-version", Self.apiVersion)
        ]))
        let events = pushes.flatMap { Self.events(from: $0, repository: repository) }
            + pulls.value.compactMap(\.value).compactMap { Self.mergeEvent($0, repository: repository) }
        return events
            .filter { $0.date >= since }
            .sorted { ($0.date, $0.id) > ($1.date, $1.id) }
    }

    static func events(from push: AzurePush, repository: CodeRepository) -> [CodeActivityEvent] {
        guard let date = CodeHostDate.parse(push.date) else { return [] }
        let web = CodeHostWebURL.sanitized(repository.webURL)
        let actor = push.pushedBy?.displayName ?? push.pushedBy?.uniqueName
        return (push.refUpdates ?? []).compactMap { update in
            guard let name = update.name, !(update.newObjectId ?? "").allSatisfy({ $0 == "0" }) else { return nil }
            let id = "push.\(push.pushId).\(name)"
            if name.hasPrefix("refs/tags/") {
                let tag = name.removingPrefix("refs/tags/")
                return CodeActivityEvent(id: id, kind: .tag, actor: actor, ref: tag, title: nil, number: nil, date: date,
                                         webURL: web.flatMap { URL(string: "\($0.absoluteString)?version=GT\(CodeHostHTTPClient.segment(tag))") })
            }
            guard name.hasPrefix("refs/heads/") else { return nil }
            let branch = name.removingPrefix("refs/heads/")
            return CodeActivityEvent(id: id, kind: .push, actor: actor, ref: branch, title: nil, number: nil, date: date,
                                     webURL: web.flatMap { URL(string: "\($0.absoluteString)?version=GB\(CodeHostHTTPClient.segment(branch))") })
        }
    }

    static func mergeEvent(_ pull: AzurePullRequest, repository: CodeRepository) -> CodeActivityEvent? {
        guard let closed = CodeHostDate.parse(pull.closedDate), pull.status == nil || pull.status == "completed" else { return nil }
        let mapped = map(pull, repositoryURL: repository.webURL)
        return CodeActivityEvent(
            id: "pr.\(pull.pullRequestId).completed",
            kind: .merge,
            actor: pull.closedBy?.displayName ?? pull.createdBy?.displayName,
            ref: mapped.targetBranch,
            title: pull.title,
            number: pull.pullRequestId,
            date: closed,
            webURL: mapped.webURL
        )
    }

    // MARK: - URLs

    /// `/{project}`, read from the repository's path
    /// ("organization/project/repository").
    func projectPath(_ repository: CodeRepository) -> String {
        let components = repository.fullPath.split(separator: "/", omittingEmptySubsequences: false)
        let project = components.count >= 3 ? String(components[1]) : repository.namespace
        return "/" + CodeHostHTTPClient.segment(project)
    }

    func url(_ path: String, query: [(String, String)] = []) throws -> URL {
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
            author: build.requestedFor?.displayName,
            runNumber: build.buildNumber,
            trigger: build.reason.map(Self.trigger),
            pullRequestNumber: build.triggerInfo?["pr.number"].flatMap { Int($0) }
        )
    }

    /// A build's `reason` as a trigger.
    static func trigger(_ reason: String) -> CodePipelineTrigger {
        switch reason {
        case "individualCI", "batchedCI": return .push
        case "pullRequest":               return .pullRequest
        case "manual":                    return .manual
        case "schedule":                  return .schedule
        default:                          return .other
        }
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

    /// The jobs of a timeline, the whole run: every `Stage` in `order` and,
    /// in each, its `Job` records (by phase, then their own order) with
    /// their `Task` children as steps. A phase without a job record yet (a
    /// stage not started) and a stage with neither are listed as
    /// placeholder jobs. A pending job waits for its stage (`previousStage`),
    /// or for an approval when one of the stage's checks (`Checkpoint
    /// .Approval`) is still open; a skipped stage's jobs, and the pending jobs
    /// of a finished stage, are skipped. A classic build without stages
    /// keeps its jobs in order.
    static func jobs(from records: [AzureTimelineRecord], run: CodePipelineRun) -> [CodePipelineJob] {
        let byId = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func ancestor(of record: AzureTimelineRecord, type: String) -> AzureTimelineRecord? {
            var current = record.parentId.flatMap { byId[$0] }
            var hops = 0
            while let node = current, hops < 8 {
                if node.type == type { return node }
                current = node.parentId.flatMap { byId[$0] }
                hops += 1
            }
            return nil
        }
        func byOrder(_ lhs: AzureTimelineRecord, _ rhs: AzureTimelineRecord) -> Bool {
            (lhs.order ?? 0) < (rhs.order ?? 0)
        }
        let stages = records.filter { $0.type == "Stage" }.sorted(by: byOrder)
        let allJobs = records.filter { $0.type == "Job" }
        guard !stages.isEmpty else {
            return allJobs.sorted(by: byOrder).map { job(from: $0, records: records, stage: nil, run: run) }
        }
        var result: [CodePipelineJob] = []
        var listed = Set<String>()
        for stage in stages {
            let context = StageContext(
                record: stage,
                awaitsApproval: records.contains { record in
                    record.type == "Checkpoint.Approval" && record.state != "completed"
                        && ancestor(of: record, type: "Stage")?.id == stage.id
                }
            )
            let stageJobs = allJobs.filter { ancestor(of: $0, type: "Stage")?.id == stage.id }
            let phases = records.filter { $0.type == "Phase" && ancestor(of: $0, type: "Stage")?.id == stage.id }.sorted(by: byOrder)
            var jobs: [CodePipelineJob] = []
            for phase in phases {
                let phaseJobs = stageJobs.filter { $0.parentId == phase.id }.sorted(by: byOrder)
                if phaseJobs.isEmpty {
                    jobs.append(placeholder(from: phase, stage: context, run: run))
                } else {
                    jobs += phaseJobs.map { job(from: $0, records: records, stage: context, run: run) }
                }
            }
            let phaseIds = Set(phases.map(\.id))
            jobs += stageJobs.filter { !phaseIds.contains($0.parentId ?? "") }.sorted(by: byOrder)
                .map { job(from: $0, records: records, stage: context, run: run) }
            if jobs.isEmpty {
                jobs.append(placeholder(from: stage, stage: context, run: run))
            }
            listed.formUnion(stageJobs.map(\.id))
            result += jobs
        }
        // Jobs outside every stage (not expected with stages): at the end.
        result += allJobs.filter { !listed.contains($0.id) }.sorted(by: byOrder)
            .map { job(from: $0, records: records, stage: nil, run: run) }
        return result
    }

    /// A stage record and whether one of its approvals is open.
    struct StageContext {
        let record: AzureTimelineRecord
        let awaitsApproval: Bool

        var name: String? { record.name }
        var isSkipped: Bool { record.result == "skipped" }
        var isCompleted: Bool { record.state == "completed" }
        var hasStarted: Bool { record.state == "inProgress" || isCompleted }
    }

    /// A record's state within its stage: skipped with a skipped stage,
    /// skipped when still pending in a finished stage, else as recorded; a
    /// pending one says what it waits for.
    static func status(of record: AzureTimelineRecord, stage: StageContext?) -> (CodePipelineState, CodePipelineConclusion?, CodePipelineJobHold?) {
        let (state, conclusion) = status(state: record.state, result: record.result)
        guard let stage else { return (state, conclusion, nil) }
        if stage.isSkipped || (state != .completed && stage.isCompleted) {
            return (.completed, .skipped, nil)
        }
        guard state == .queued else { return (state, conclusion, nil) }
        if stage.awaitsApproval { return (.queued, nil, .manualApproval) }
        return (.queued, nil, stage.hasStarted ? nil : .previousStage)
    }

    static func job(from record: AzureTimelineRecord, records: [AzureTimelineRecord], stage: StageContext?, run: CodePipelineRun) -> CodePipelineJob {
        let (state, conclusion, hold) = status(of: record, stage: stage)
        let steps = records.filter { $0.type == "Task" && $0.parentId == record.id }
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
            id: record.id,
            runId: run.id,
            name: record.name ?? "",
            stage: stage?.name,
            state: state,
            conclusion: conclusion,
            rawStatus: record.result ?? record.state ?? "",
            startedAt: CodeHostDate.parse(record.startTime),
            finishedAt: CodeHostDate.parse(record.finishTime),
            webURL: run.webURL,
            steps: steps,
            hold: hold
        )
    }

    /// A phase (or stage) without job records yet, as one job of its name.
    static func placeholder(from record: AzureTimelineRecord, stage: StageContext, run: CodePipelineRun) -> CodePipelineJob {
        let (state, conclusion, hold) = status(of: record, stage: stage)
        return CodePipelineJob(
            id: record.id,
            runId: run.id,
            name: record.name ?? stage.name ?? "",
            stage: stage.name,
            state: state,
            conclusion: conclusion,
            rawStatus: record.result ?? record.state ?? "pending",
            startedAt: CodeHostDate.parse(record.startTime),
            finishedAt: CodeHostDate.parse(record.finishTime),
            webURL: run.webURL,
            hold: hold,
            isPlaceholder: true
        )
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
                .compactMap(\.id),
            headSHA: pull.lastMergeSourceCommit?.commitId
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
    /// "individualCI", "manual", "schedule", "pullRequest"…
    var reason: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, buildNumber, status, result, queueTime, startTime, finishTime, sourceBranch, sourceVersion, definition
        case requestedFor, triggerInfo, reason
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
    /// A stage's reference name (`stageRefName` of a stage retry); its
    /// display `name` may differ.
    var identifier: String? = nil
}

struct AzureBuildLog: Decodable {
    let id: Int
    let lineCount: Int?
}

struct AzureConnectionData: Decodable {
    struct User: Decodable { let id: String? }
    struct LocationServiceData: Decodable {
        struct AccessMapping: Decodable {
            let moniker: String?
            /// The organization's address ("https://dev.azure.com/CONTOSO/").
            let accessPoint: String?
        }
        let defaultAccessMappingMoniker: String?
        let accessMappings: [AccessMapping]?
    }
    let authenticatedUser: User?
    var locationServiceData: LocationServiceData? = nil

    /// The organization named by the default access point (else any of
    /// them), as Azure DevOps spells it.
    var organizationName: String? {
        let mappings = locationServiceData?.accessMappings ?? []
        let preferred = mappings.filter { $0.moniker != nil && $0.moniker == locationServiceData?.defaultAccessMappingMoniker }
        for mapping in preferred + mappings {
            guard let accessPoint = mapping.accessPoint,
                  accessPoint.range(of: "dev.azure.com/", options: .caseInsensitive) != nil
                    || accessPoint.range(of: ".visualstudio.com", options: .caseInsensitive) != nil,
                  let name = CodeHostInput.normalizedOrganization(accessPoint) else { continue }
            return name
        }
        return nil
    }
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
    /// "active", "completed" or "abandoned".
    var status: String? = nil
    var closedDate: String? = nil
    var closedBy: Identity? = nil
    /// The source branch's commit the pull request was last merged from.
    var lastMergeSourceCommit: CommitRef? = nil
    /// "succeeded", "conflicts", "rejectedByPolicy", "failure", "queued",
    /// "notSet".
    var mergeStatus: String? = nil

    struct CommitRef: Decodable { let commitId: String? }
}

/// A pull request thread (`…/pullRequests/{id}/threads`).
struct AzureThread: Decodable {
    struct Context: Decodable {
        struct Position: Decodable { let line: Int? }
        let filePath: String?
        let rightFileStart: Position?
        let leftFileStart: Position?
    }
    struct Comment: Decodable {
        struct Author: Decodable {
            let displayName: String?
            let uniqueName: String?
            /// The identity id (pull request reviews: "You").
            var id: String? = nil
        }
        let id: Int
        let author: Author?
        let content: String?
        let publishedDate: String?
        /// "text", "codeChange", "system" or "unknown".
        let commentType: String?
        let isDeleted: Bool?
        /// 0 for a thread's first comment.
        var parentCommentId: Int? = nil
    }

    let id: Int
    let threadContext: Context?
    let comments: [Comment]?
    let isDeleted: Bool?
    /// "active", "pending", "fixed", "wontFix", "closed", "byDesign",
    /// "unknown" (pull request reviews: resolved or not).
    var status: String? = nil
    /// The property names only: a system thread (vote, ref update, merge
    /// attempt) carries `CodeReviewThreadType`.
    var propertyNames: Set<String> = []

    var isSystem: Bool {
        propertyNames.contains("CodeReviewThreadType")
    }

    enum CodingKeys: String, CodingKey {
        case id, threadContext, comments, isDeleted, properties, status
    }

    private struct AnyKey: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        threadContext = try container.decodeIfPresent(Context.self, forKey: .threadContext)
        comments = try container.decodeIfPresent([Comment].self, forKey: .comments)
        isDeleted = try container.decodeIfPresent(Bool.self, forKey: .isDeleted)
        status = try? container.decodeIfPresent(String.self, forKey: .status)
        if let properties = try? container.nestedContainer(keyedBy: AnyKey.self, forKey: .properties) {
            propertyNames = Set(properties.allKeys.map(\.stringValue))
        }
    }
}

/// A push (`…/pushes?searchCriteria.includeRefUpdates=true`): no commits in
/// the list.
struct AzurePush: Decodable {
    struct Identity: Decodable {
        let displayName: String?
        let uniqueName: String?
    }
    struct RefUpdate: Decodable {
        let name: String?
        let oldObjectId: String?
        let newObjectId: String?
    }

    let pushId: Int
    let date: String?
    let pushedBy: Identity?
    let refUpdates: [RefUpdate]?
}

struct AzureRef: Decodable {
    let name: String
    let objectId: String?
    let peeledObjectId: String?
    /// A locked branch (read only for everyone): shown as protected.
    var isLocked: Bool? = nil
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
