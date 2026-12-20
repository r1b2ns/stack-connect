import Foundation

/// Azure DevOps REST 7.1 pull request reviews (plan `pull-request-reviews.md`,
/// API table): the pull request (`pullrequests/{id}`: `mergeStatus`,
/// `isDraft`, reviewers with votes, completion options), its iterations (the
/// latest one's `changes`), threads (`threadContext` = file + line), the
/// builds of `refs/pull/{id}/merge` and, best effort, the branch policy
/// evaluations (`policy/evaluations`: builds, reviewers, comments, merge
/// strategy). A file's diff is computed on device between the iteration's
/// common commit and the head (`CodeLineDiff`, as for commits).
///
/// Writes: each line comment is a thread with `threadContext` and
/// `pullRequestThreadContext` (iteration and `changeTrackingId`), the summary
/// a thread without context, the verdict the viewer's vote
/// (`PUT reviewers/{viewerId}` 10 / -10), a reply a comment of the thread,
/// the merge `PATCH pullrequests/{id}` `status: completed` with
/// `lastMergeSourceCommit` and `completionOptions`. They take "Code: Read &
/// write". Azure DevOps has no scope probe: write access is `.unknown`, a 401
/// (or the sign-in page) on a write means the scope is missing.
///
/// Not checked against the live API: the policy type ids and settings
/// names, the end offset of a line thread (1, like its start), and a stale
/// `lastMergeSourceCommit` answering 409 (read as a head that moved).
extension AzureDevOpsCodeHostProvider: CodePullRequestReading, CodePullRequestWriting {

    /// Policy type ids (Azure DevOps' built-in branch policies).
    enum PolicyType {
        static let build = "0609b952-1397-4640-95ec-e00a01b2c241"
        static let minimumReviewers = "fa4e907d-c16b-4a4c-9dfa-4906e5d171dd"
        static let requiredReviewers = "fd2167ab-b0be-447a-8ec8-39368250530e"
        static let commentRequirements = "c6a1889d-b943-4856-b76f-9e46bb6b0df2"
        static let mergeStrategy = "fa4e907d-c16b-4a4c-9dfa-4916e5d171ab"
    }

    /// The policy evaluations API version (preview on 7.1).
    static let policyApiVersion = "7.1-preview.1"

    // MARK: - Reading

    func pullRequestDetail(number: Int, in repository: CodeRepository, viewer: CodeHostUser?) async throws -> CodePullRequestDetail {
        async let iterations = iterationList(number: number, in: repository)
        let pull = try await pullRequest(number: number, in: repository)
        async let evaluations = policyEvaluations(of: pull, in: repository)
        let viewerId = await resolvedViewerId(viewer)
        return Self.map(pull, latestIteration: (try? await iterations)?.last, evaluations: await evaluations,
                        repositoryURL: repository.webURL, viewerId: viewerId)
    }

    /// The latest iteration's changes (`$compareTo=0`: everything since the
    /// target), `$skip` paging; folders left out.
    func changedFiles(of pullRequest: CodePullRequestDetail, in repository: CodeRepository, cursor: String?) async throws -> CodePage<CodeFileChange> {
        var iterationId = pullRequest.latestIterationId
        if iterationId == nil {
            iterationId = try await iterationList(number: pullRequest.number, in: repository).last?.id
        }
        guard let iterationId else { return .empty }
        let skip = max(0, cursor.flatMap { Int($0) } ?? 0)
        let path = pullRequestPath(pullRequest.number, in: repository) + "/iterations/\(iterationId)/changes"
        let (data, response) = try await client.get(try url(path, query: [
            ("$top", String(CodePullRequestReviewLimits.filesPageSize)),
            ("$skip", String(skip)),
            ("$compareTo", "0"),
            ("api-version", Self.apiVersion)
        ]))
        try Self.requireJSON(data, response: response)
        let changes = try CodeHostHTTPClient.decode(AzureIterationChanges.self, from: data)
        let files = (changes.changeEntries ?? []).compactMap { entry -> CodeFileChange? in
            var file = Self.map(AzureChange(item: entry.item, changeType: entry.changeType,
                                            sourceServerItem: entry.sourceServerItem, originalPath: entry.originalPath))
            file?.changeTrackingId = entry.changeTrackingId
            return file
        }
        let next = changes.nextSkip.flatMap { $0 > skip ? String($0) : nil }
        return CodePage(items: files, nextCursor: next)
    }

    /// The commit diff's on-device computation, between the iteration's
    /// common commit (old side) and the head (new side).
    func fileDiff(of file: CodeFileChange, in pullRequest: CodePullRequestDetail, repository: CodeRepository) async throws -> CodeDiff {
        guard let head = pullRequest.headSHA else { return .tooLarge }
        let commit = CodeCommitDetail(commit: CodeCommit(sha: head, title: pullRequest.title), message: pullRequest.title,
                                      parentSHAs: pullRequest.baseSHA.map { [$0] } ?? [], files: [file])
        return try await fileDiff(of: file, in: commit, repository: repository)
    }

    func reviewers(of pullRequest: CodePullRequestDetail, in repository: CodeRepository, viewer: CodeHostUser?) async throws -> [CodePullRequestReviewer] {
        let pull = try await self.pullRequest(number: pullRequest.number, in: repository)
        return Self.reviewers(pull.reviewers ?? [], viewerId: await resolvedViewerId(viewer))
    }

    func conversation(of pullRequest: CodePullRequestDetail, in repository: CodeRepository, viewer: CodeHostUser?) async throws -> [CodeReviewThread] {
        let (data, response) = try await client.get(try url(pullRequestPath(pullRequest.number, in: repository) + "/threads",
                                                            query: [("api-version", Self.apiVersion)]))
        try Self.requireJSON(data, response: response)
        let threads = try CodeHostHTTPClient.decode(AzureList<CodeHostLossy<AzureThread>>.self, from: data).value.compactMap(\.value)
        return Self.threads(threads, viewerId: await resolvedViewerId(viewer))
    }

    /// The builds of the pull request's merge ref, the latest per pipeline.
    func checks(of pullRequest: CodePullRequestDetail, in repository: CodeRepository) async throws -> [CodePipelineRun] {
        let (data, response) = try await client.get(try url(projectPath(repository) + "/_apis/build/builds", query: [
            ("repositoryId", repository.externalId),
            ("repositoryType", "TfsGit"),
            ("branchName", "refs/pull/\(pullRequest.number)/merge"),
            ("queryOrder", "queueTimeDescending"),
            ("$top", "50"),
            ("api-version", Self.apiVersion)
        ]))
        try Self.requireJSON(data, response: response)
        let builds = try CodeHostHTTPClient.decode(AzureList<AzureBuild>.self, from: data).value
        return Self.latestPerWorkflow(builds.map(Self.map))
    }

    /// One listing of the active pull requests: their reviewers' votes and
    /// merge status.
    func reviewSummaries(for pullRequests: [CodePullRequest], in repository: CodeRepository,
                         viewer: CodeHostUser?) async -> [Int: CodePullRequestReviewSummary] {
        let wanted = Set(pullRequests.map(\.number))
        guard !wanted.isEmpty,
              let listURL = try? url(repositoryPath(repository) + "/pullrequests", query: [
                ("searchCriteria.status", "active"), ("$top", "100"), ("api-version", Self.apiVersion)
              ]),
              let (data, response) = try? await client.get(listURL),
              (try? Self.requireJSON(data, response: response)) != nil,
              let list = try? CodeHostHTTPClient.decode(AzureList<CodeHostLossy<AzurePullRequestDetail>>.self, from: data) else { return [:] }
        let viewerId = await resolvedViewerId(viewer)
        var result: [Int: CodePullRequestReviewSummary] = [:]
        for pull in list.value.compactMap(\.value) where wanted.contains(pull.pullRequestId) {
            result[pull.pullRequestId] = CodePullRequestReviewSummary.from(Self.reviewers(pull.reviewers ?? [], viewerId: viewerId),
                                                                           hasConflicts: pull.mergeStatus.map { $0 == "conflicts" })
        }
        return result
    }

    // MARK: - Writing

    /// Each line comment as a thread, the summary as a thread, then the
    /// viewer's vote (10 approve, -10 request changes; none for a comment).
    func submitReview(_ submission: CodeReviewSubmission, on pullRequest: CodePullRequestDetail, in repository: CodeRepository) async throws {
        if submission.verdict.needsAnotherAuthor && pullRequest.isOwnedByTokenUser { throw CodePullRequestWriteError.ownPullRequest }
        let threadsURL = try url(pullRequestPath(pullRequest.number, in: repository) + "/threads", query: [("api-version", Self.apiVersion)])
        if !submission.comments.isEmpty {
            let tracking = await changeTrackingIds(of: pullRequest, in: repository)
            for comment in submission.comments {
                let body = Self.threadBody(comment.body, at: comment.position, pullRequest: pullRequest,
                                           changeTrackingId: tracking[comment.position.path])
                _ = try await send(.post, threadsURL, body: body)
            }
        }
        if let summary = submission.trimmedSummary {
            _ = try await send(.post, threadsURL, body: Self.threadBody(summary, at: nil, pullRequest: pullRequest, changeTrackingId: nil))
        }
        guard let vote = submission.verdict.azureVote else { return }
        guard let viewerId = await authenticatedUserId() else { throw CodePullRequestWriteError.actionRejected(hostMessage: nil) }
        let path = pullRequestPath(pullRequest.number, in: repository) + "/reviewers/\(CodeHostHTTPClient.segment(viewerId))"
        _ = try await send(.put, try url(path, query: [("api-version", Self.apiVersion)]), body: AzureVoteBody(vote: vote))
    }

    func addComment(_ body: String, at position: CodeReviewLinePosition, on pullRequest: CodePullRequestDetail,
                    in repository: CodeRepository) async throws -> CodeReviewThread {
        let tracking = await changeTrackingIds(of: pullRequest, in: repository)
        let payload = Self.threadBody(body, at: position, pullRequest: pullRequest, changeTrackingId: tracking[position.path])
        let threadsURL = try url(pullRequestPath(pullRequest.number, in: repository) + "/threads", query: [("api-version", Self.apiVersion)])
        let data = try await send(.post, threadsURL, body: payload)
        let thread = try CodeHostHTTPClient.decode(AzureThread.self, from: data)
        guard let mapped = Self.threads([thread], viewerId: await authenticatedUserId()).first else { throw CodeHostError.invalidResponse }
        return mapped
    }

    func reply(_ body: String, to thread: CodeReviewThread, on pullRequest: CodePullRequestDetail,
               in repository: CodeRepository) async throws -> CodeReviewComment {
        let path = pullRequestPath(pullRequest.number, in: repository) + "/threads/\(CodeHostHTTPClient.segment(thread.id))/comments"
        let data = try await send(.post, try url(path, query: [("api-version", Self.apiVersion)]),
                                  body: AzureThreadBody.Comment(parentCommentId: 1, content: body))
        let comment = try CodeHostHTTPClient.decode(AzureThread.Comment.self, from: data)
        return Self.map(comment, threadId: thread.id, viewerId: await authenticatedUserId())
    }

    func postGeneralComment(_ body: String, on pullRequest: CodePullRequestDetail, in repository: CodeRepository) async throws -> CodeReviewComment {
        let threadsURL = try url(pullRequestPath(pullRequest.number, in: repository) + "/threads", query: [("api-version", Self.apiVersion)])
        let data = try await send(.post, threadsURL, body: Self.threadBody(body, at: nil, pullRequest: pullRequest, changeTrackingId: nil))
        let thread = try CodeHostHTTPClient.decode(AzureThread.self, from: data)
        guard let comment = Self.threads([thread], viewerId: await authenticatedUserId()).first?.root else { throw CodeHostError.invalidResponse }
        return comment
    }

    /// `PATCH pullrequests/{id}` `status: completed` with the expected head
    /// (`lastMergeSourceCommit`) and the completion options; bypassing the
    /// policies, `bypassPolicy` and `bypassReason` too (the host refuses
    /// without the "Bypass policies when completing pull requests"
    /// permission: `.actionRejected` with its message).
    func merge(_ pullRequest: CodePullRequestDetail, options: CodeMergeOptions, in repository: CodeRepository) async throws {
        guard let head = options.expectedHeadSHA ?? pullRequest.headSHA else { throw CodePullRequestWriteError.actionRejected(hostMessage: nil) }
        let body = AzureCompleteBody(
            lastMergeSourceCommit: .init(commitId: head),
            completionOptions: .init(
                mergeStrategy: Self.mergeStrategy(options.method),
                deleteSourceBranch: options.deleteSourceBranch,
                mergeCommitMessage: options.method.takesCommitMessage ? options.trimmedMessage : nil,
                bypassPolicy: options.bypassRules ? true : nil,
                bypassReason: options.bypassRules ? options.trimmedBypassReason : nil
            )
        )
        _ = try await send(.patch, try url(pullRequestPath(pullRequest.number, in: repository), query: [("api-version", Self.apiVersion)]),
                           body: body, rules: .init(conflictIsHeadChange: true, forbiddenIsRejection: options.bypassRules))
    }

    /// Azure DevOps' `mergeStrategy`.
    static func mergeStrategy(_ method: CodeMergeMethod) -> String {
        switch method {
        case .merge, .fastForward: return "noFastForward"
        case .squash:              return "squash"
        case .rebase:              return "rebase"
        case .rebaseMerge:         return "rebaseMerge"
        }
    }

    // MARK: - Calls

    func repositoryPath(_ repository: CodeRepository) -> String {
        projectPath(repository) + "/_apis/git/repositories/\(repository.externalId)"
    }

    private func pullRequestPath(_ number: Int, in repository: CodeRepository) -> String {
        repositoryPath(repository) + "/pullrequests/\(number)"
    }

    private func pullRequest(number: Int, in repository: CodeRepository) async throws -> AzurePullRequestDetail {
        let (data, response) = try await client.get(try url(pullRequestPath(number, in: repository), query: [("api-version", Self.apiVersion)]))
        try Self.requireJSON(data, response: response)
        return try CodeHostHTTPClient.decode(AzurePullRequestDetail.self, from: data)
    }

    /// The iterations, oldest first.
    private func iterationList(number: Int, in repository: CodeRepository) async throws -> [AzureIteration] {
        let (data, response) = try await client.get(try url(pullRequestPath(number, in: repository) + "/iterations",
                                                            query: [("api-version", Self.apiVersion)]))
        try Self.requireJSON(data, response: response)
        return try CodeHostHTTPClient.decode(AzureList<AzureIteration>.self, from: data).value.sorted { $0.id < $1.id }
    }

    /// The policy evaluations of the pull request; empty when unreadable.
    private func policyEvaluations(of pull: AzurePullRequestDetail, in repository: CodeRepository) async -> [AzurePolicyEvaluation] {
        guard let projectId = pull.repository?.project?.id,
              let evaluationsURL = try? url(projectPath(repository) + "/_apis/policy/evaluations", query: [
                ("artifactId", "vstfs:///CodeReview/CodeReviewId/\(projectId)/\(pull.pullRequestId)"),
                ("api-version", Self.policyApiVersion)
              ]),
              let (data, response) = try? await client.get(evaluationsURL),
              (try? Self.requireJSON(data, response: response)) != nil,
              let list = try? CodeHostHTTPClient.decode(AzureList<CodeHostLossy<AzurePolicyEvaluation>>.self, from: data) else { return [] }
        return list.value.compactMap(\.value)
    }

    /// The `changeTrackingId` of each file of the latest iteration, by path
    /// (best effort: a thread without it still lands on the file).
    private func changeTrackingIds(of pullRequest: CodePullRequestDetail, in repository: CodeRepository) async -> [String: Int] {
        guard let page = try? await changedFiles(of: pullRequest, in: repository, cursor: nil) else { return [:] }
        var ids: [String: Int] = [:]
        for file in page.items {
            if let id = file.changeTrackingId { ids[file.path] = id }
        }
        return ids
    }

    /// The viewer's identity id: `viewer.id`, else `connectionData`.
    private func resolvedViewerId(_ viewer: CodeHostUser?) async -> String? {
        if let id = viewer?.id, !id.isEmpty { return id }
        return await authenticatedUserId()
    }

    /// A pull request write. The token already read this organization, so
    /// "not authorized" (401, or the sign-in page) means it lacks "Code:
    /// Read & write": `.missingScope`.
    private func send(_ method: CodeHostHTTPClient.WriteMethod, _ url: URL, body: some Encodable,
                      rules: CodeHostHTTPClient.RejectionRules = .standard) async throws -> Data {
        do {
            let (data, response) = try await client.pullRequestWrite(method, url, body: body, rules: rules)
            try Self.requireWriteAnswer(data, response: response)
            return data
        } catch CodeHostError.invalidToken {
            throw CodeHostError.missingScope
        }
    }

    // MARK: - Mapping

    static func map(_ pull: AzurePullRequestDetail, latestIteration: AzureIteration?, evaluations: [AzurePolicyEvaluation],
                    repositoryURL: URL?, viewerId: String?) -> CodePullRequestDetail {
        let state: CodePullRequestState
        switch pull.status {
        case "completed"?: state = .merged
        case "abandoned"?: state = .closed
        default:           state = pull.isDraft == true ? .draft : .open
        }
        let methods = allowedMergeMethods(evaluations)
        let preferred = pull.completionOptions?.mergeStrategy.flatMap(mergeMethod(strategy:))
        return CodePullRequestDetail(
            number: pull.pullRequestId,
            title: pull.title,
            body: pull.description ?? "",
            author: pull.createdBy?.displayName ?? pull.createdBy?.uniqueName,
            authorDisplayName: nil,
            state: state,
            sourceBranch: pull.sourceRefName?.removingPrefix("refs/heads/") ?? "",
            targetBranch: pull.targetRefName?.removingPrefix("refs/heads/") ?? "",
            headSHA: pull.lastMergeSourceCommit?.commitId ?? latestIteration?.sourceRefCommit?.commitId,
            baseSHA: latestIteration?.commonRefCommit?.commitId ?? pull.lastMergeTargetCommit?.commitId,
            latestIterationId: latestIteration?.id,
            createdAt: CodeHostDate.parse(pull.creationDate),
            webURL: CodeHostWebURL.sanitized(repositoryURL).map { $0.appendingPathComponent("pullrequest").appendingPathComponent(String(pull.pullRequestId)) },
            isOwnedByTokenUser: isSame(pull.createdBy?.id, viewerId),
            mergeability: mergeability(of: pull, state: state, evaluations: evaluations),
            allowedMergeMethods: methods,
            defaultMergeMethod: preferred.flatMap { methods.contains($0) ? $0 : nil } ?? methods.first,
            deletesSourceBranchByDefault: pull.completionOptions?.deleteSourceBranch ?? false,
            changedFilesCount: nil,
            additions: nil,
            deletions: nil
        )
    }

    static func isSame(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let lhs, let rhs, !lhs.isEmpty else { return false }
        return lhs.lowercased() == rhs.lowercased()
    }

    static func mergeMethod(strategy: String) -> CodeMergeMethod? {
        switch strategy {
        case "noFastForward": return .merge
        case "squash":        return .squash
        case "rebase":        return .rebase
        case "rebaseMerge":   return .rebaseMerge
        default:              return nil
        }
    }

    /// The merge strategy policy's allowed types, else every type.
    static func allowedMergeMethods(_ evaluations: [AzurePolicyEvaluation]) -> [CodeMergeMethod] {
        let all: [CodeMergeMethod] = [.merge, .squash, .rebase, .rebaseMerge]
        guard let settings = evaluations.first(where: {
            $0.configuration?.type?.id?.lowercased() == PolicyType.mergeStrategy && $0.configuration?.isEnabled != false
        })?.configuration?.settings else { return all }
        var methods: [CodeMergeMethod] = []
        if settings.allowNoFastForward == true { methods.append(.merge) }
        if settings.allowSquash == true { methods.append(.squash) }
        if settings.allowRebase == true { methods.append(.rebase) }
        if settings.allowRebaseMerge == true { methods.append(.rebaseMerge) }
        return methods.isEmpty ? all : methods
    }

    /// Not active → not open; a draft; `mergeStatus` conflicts; the
    /// blocking policies not approved (builds, reviewers, comments, others
    /// by name); required reviewers who haven't approved. Without a block,
    /// `succeeded` merges and anything else lets the call decide.
    static func mergeability(of pull: AzurePullRequestDetail, state: CodePullRequestState,
                             evaluations: [AzurePolicyEvaluation]) -> CodePullRequestMergeability {
        guard state.isOpen else { return .blocked([.notOpen]) }
        var blocks: [CodePullRequestMergeBlock] = []
        func add(_ block: CodePullRequestMergeBlock) {
            if !blocks.contains(block) { blocks.append(block) }
        }
        if state == .draft { add(.draft) }
        if pull.mergeStatus == "conflicts" { add(.conflicts) }
        for evaluation in evaluations {
            guard let configuration = evaluation.configuration, configuration.isBlocking == true, configuration.isEnabled != false,
                  let status = evaluation.status, ["rejected", "running", "queued", "broken"].contains(status) else { continue }
            switch configuration.type?.id?.lowercased() ?? "" {
            case PolicyType.build:
                add(status == "rejected" || status == "broken" ? .checksFailing : .checksPending)
            case PolicyType.minimumReviewers:
                let approvals = (pull.reviewers ?? []).filter { CodeReviewVerdict.azure(vote: $0.vote).isApproval }.count
                let minimum = configuration.settings?.minimumApproverCount
                add(.approvalsMissing(minimum.map { max(1, $0 - approvals) }))
            case PolicyType.requiredReviewers:
                add(.approvalsMissing(nil))
            case PolicyType.commentRequirements:
                add(.unresolvedThreads)
            case PolicyType.mergeStrategy:
                break
            default:
                add(.policy(configuration.type?.displayName ?? ""))
            }
        }
        let required = (pull.reviewers ?? []).filter { $0.isRequired == true && $0.isContainer != true }
        if required.contains(where: { CodeReviewVerdict.azure(vote: $0.vote).isBlocking }) {
            add(.changesRequested)
        } else if required.contains(where: { !CodeReviewVerdict.azure(vote: $0.vote).isApproval }),
                  !blocks.contains(where: { if case .approvalsMissing = $0 { return true } else { return false } }) {
            add(.approvalsMissing(nil))
        }
        if !blocks.isEmpty { return .blocked(blocks) }
        switch pull.mergeStatus {
        case "succeeded"?:        return .mergeable
        case "rejectedByPolicy"?: return .blocked([.other("rejectedByPolicy")])
        case "failure"?:          return .blocked([.other("failure")])
        default:                  return .unknown
        }
    }

    /// Every reviewer who hasn't declined, their vote as a verdict, the
    /// viewer first.
    static func reviewers(_ reviewers: [AzurePullRequestDetail.Reviewer], viewerId: String?) -> [CodePullRequestReviewer] {
        let mapped = reviewers.filter { $0.hasDeclined != true }.compactMap { reviewer -> CodePullRequestReviewer? in
            guard let id = reviewer.id else { return nil }
            return CodePullRequestReviewer(id: id, login: reviewer.uniqueName, displayName: reviewer.displayName,
                                           verdict: .azure(vote: reviewer.vote), isRequired: reviewer.isRequired ?? false,
                                           isViewer: isSame(id, viewerId), isTeam: reviewer.isContainer ?? false)
        }
        return mapped.enumerated().sorted { lhs, rhs in
            lhs.element.isViewer != rhs.element.isViewer ? lhs.element.isViewer : lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// The text threads (deleted and system ones left out): a line thread
    /// when it has a file, else a general one.
    static func threads(_ threads: [AzureThread], viewerId: String?) -> [CodeReviewThread] {
        threads
            .filter { $0.isDeleted != true && !$0.isSystem }
            .compactMap { thread -> CodeReviewThread? in
                let comments = (thread.comments ?? []).filter {
                    $0.isDeleted != true && ($0.commentType == nil || $0.commentType == "text")
                }
                guard !comments.isEmpty else { return nil }
                let threadId = String(thread.id)
                let position = position(of: thread.threadContext)
                return CodeReviewThread(
                    id: threadId,
                    kind: position == nil ? .general : .line,
                    position: position,
                    comments: comments.sorted { $0.id < $1.id }.map { map($0, threadId: threadId, viewerId: viewerId) },
                    isResolved: isResolved(thread.status),
                    canReply: true
                )
            }
            .sorted { ($0.startedAt ?? .distantPast, $0.id) < ($1.startedAt ?? .distantPast, $1.id) }
    }

    /// fixed / won't fix / closed / by design are resolved; active and
    /// pending aren't; anything else is unknown.
    static func isResolved(_ status: String?) -> Bool? {
        switch status {
        case "fixed"?, "wontFix"?, "closed"?, "byDesign"?: return true
        case "active"?, "pending"?:                        return false
        default:                                           return nil
        }
    }

    static func position(of context: AzureThread.Context?) -> CodeReviewLinePosition? {
        guard let rawPath = context?.filePath, !rawPath.isEmpty else { return nil }
        let path = rawPath.hasPrefix("/") ? String(rawPath.dropFirst()) : rawPath
        if let line = context?.rightFileStart?.line {
            return CodeReviewLinePosition(path: path, oldLine: nil, newLine: line, side: .new)
        }
        if let line = context?.leftFileStart?.line {
            return CodeReviewLinePosition(path: path, oldLine: line, newLine: nil, side: .old)
        }
        return nil
    }

    static func map(_ comment: AzureThread.Comment, threadId: String, viewerId: String?) -> CodeReviewComment {
        CodeReviewComment(id: "\(threadId).\(comment.id)", author: comment.author?.displayName ?? comment.author?.uniqueName,
                          body: comment.content ?? "", createdAt: CodeHostDate.parse(comment.publishedDate),
                          isViewer: isSame(comment.author?.id, viewerId))
    }

    /// A new thread: a line thread (`threadContext` on the position's side,
    /// the iteration and the file's `changeTrackingId` when known) or a
    /// general one (`position` `nil`).
    static func threadBody(_ text: String, at position: CodeReviewLinePosition?, pullRequest: CodePullRequestDetail,
                           changeTrackingId: Int?) -> AzureThreadBody {
        var threadContext: AzureThreadBody.ThreadContext?
        var pullRequestContext: AzureThreadBody.PullRequestContext?
        if let position, let line = position.line {
            let mark = AzureThreadBody.Position(line: line, offset: 1)
            threadContext = AzureThreadBody.ThreadContext(
                filePath: "/" + position.path,
                rightFileStart: position.side == .new ? mark : nil,
                rightFileEnd: position.side == .new ? mark : nil,
                leftFileStart: position.side == .old ? mark : nil,
                leftFileEnd: position.side == .old ? mark : nil
            )
            if let iteration = pullRequest.latestIterationId {
                pullRequestContext = AzureThreadBody.PullRequestContext(
                    changeTrackingId: changeTrackingId,
                    iterationContext: .init(firstComparingIteration: 1, secondComparingIteration: iteration)
                )
            }
        }
        return AzureThreadBody(comments: [.init(parentCommentId: 0, content: text)], threadContext: threadContext,
                               pullRequestThreadContext: pullRequestContext)
    }
}

// MARK: - Wire types

/// `GET pullrequests/{id}` (also an item of the pull request list).
struct AzurePullRequestDetail: Decodable {
    struct Identity: Decodable {
        let id: String?
        let displayName: String?
        let uniqueName: String?
    }
    struct Reviewer: Decodable {
        let id: String?
        let displayName: String?
        let uniqueName: String?
        let vote: Int?
        let isRequired: Bool?
        let hasDeclined: Bool?
        let isContainer: Bool?
    }
    struct CommitRef: Decodable { let commitId: String? }
    struct CompletionOptions: Decodable {
        let deleteSourceBranch: Bool?
        let mergeStrategy: String?
    }
    struct Repository: Decodable {
        struct Project: Decodable { let id: String? }
        let project: Project?
    }

    let pullRequestId: Int
    let title: String
    let description: String?
    /// "active", "completed", "abandoned".
    let status: String?
    let isDraft: Bool?
    let createdBy: Identity?
    let creationDate: String?
    let sourceRefName: String?
    let targetRefName: String?
    let mergeStatus: String?
    let lastMergeSourceCommit: CommitRef?
    let lastMergeTargetCommit: CommitRef?
    let reviewers: [Reviewer]?
    let completionOptions: CompletionOptions?
    let repository: Repository?
}

/// An iteration of `GET pullRequests/{id}/iterations`.
struct AzureIteration: Decodable {
    struct CommitRef: Decodable { let commitId: String? }
    let id: Int
    let sourceRefCommit: CommitRef?
    let commonRefCommit: CommitRef?
}

/// `GET pullRequests/{id}/iterations/{iteration}/changes`.
struct AzureIterationChanges: Decodable {
    struct Entry: Decodable {
        let changeTrackingId: Int?
        let item: AzureChange.Item?
        let changeType: String?
        let sourceServerItem: String?
        let originalPath: String?
    }
    let changeEntries: [Entry]?
    let nextSkip: Int?
}

/// One evaluation of `GET policy/evaluations?artifactId=`.
struct AzurePolicyEvaluation: Decodable {
    struct Configuration: Decodable {
        struct PolicyType: Decodable {
            let id: String?
            let displayName: String?
        }
        struct Settings: Decodable {
            let minimumApproverCount: Int?
            let allowNoFastForward: Bool?
            let allowSquash: Bool?
            let allowRebase: Bool?
            let allowRebaseMerge: Bool?
        }
        let isEnabled: Bool?
        let isBlocking: Bool?
        let type: PolicyType?
        let settings: Settings?
    }
    /// "queued", "running", "approved", "rejected", "notApplicable",
    /// "broken".
    let status: String?
    let configuration: Configuration?
}

struct AzureThreadBody: Encodable {
    struct Comment: Encodable {
        let parentCommentId: Int
        let content: String
        /// 1: text.
        var commentType = 1
    }
    struct Position: Encodable {
        let line: Int
        let offset: Int
    }
    struct ThreadContext: Encodable {
        let filePath: String
        let rightFileStart: Position?
        let rightFileEnd: Position?
        let leftFileStart: Position?
        let leftFileEnd: Position?
    }
    struct PullRequestContext: Encodable {
        struct IterationContext: Encodable {
            let firstComparingIteration: Int
            let secondComparingIteration: Int
        }
        let changeTrackingId: Int?
        let iterationContext: IterationContext
    }

    let comments: [Comment]
    /// 1: active.
    var status = 1
    let threadContext: ThreadContext?
    let pullRequestThreadContext: PullRequestContext?

    init(comments: [Comment], threadContext: ThreadContext?, pullRequestThreadContext: PullRequestContext?) {
        self.comments = comments
        self.threadContext = threadContext
        self.pullRequestThreadContext = pullRequestThreadContext
    }
}

struct AzureVoteBody: Encodable {
    let vote: Int
}

struct AzureCompleteBody: Encodable {
    struct CommitRef: Encodable { let commitId: String }
    struct CompletionOptions: Encodable {
        let mergeStrategy: String
        let deleteSourceBranch: Bool
        let mergeCommitMessage: String?
        /// Sent only when bypassing (`nil` leaves the key out).
        var bypassPolicy: Bool? = nil
        var bypassReason: String? = nil
    }

    var status = "completed"
    let lastMergeSourceCommit: CommitRef
    let completionOptions: CompletionOptions

    init(lastMergeSourceCommit: CommitRef, completionOptions: CompletionOptions) {
        self.lastMergeSourceCommit = lastMergeSourceCommit
        self.completionOptions = completionOptions
    }
}
