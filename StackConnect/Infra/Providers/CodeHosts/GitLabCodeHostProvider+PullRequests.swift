import Foundation

/// GitLab REST v4 merge request reviews (plan `pull-request-reviews.md`, API
/// table): the merge request (`/merge_requests/:iid`: `diff_refs`,
/// `detailed_merge_status`, `has_conflicts`), its diffs
/// (`/merge_requests/:iid/diffs`, paged), approvals (`/approvals`), reviewer
/// states (`/reviewers`, best effort: older instances lack it), discussions
/// (`/discussions`, system notes left out), the project's merge settings
/// (`merge_method`, `squash_option`, `remove_source_branch_after_merge`) and
/// the head's pipelines.
///
/// Writes: line comments as draft notes (`POST /draft_notes` with a
/// `position`) published together (`POST /draft_notes/bulk_publish`), the
/// summary as a note (`POST /notes`), `POST /approve` (`sha`) and
/// `POST /unapprove`; a single line comment is a discussion
/// (`POST /discussions` with a `position`), a reply a note of the discussion,
/// the merge `PUT /merge`. They take the `api` scope (`read_api` only reads)
/// and the Developer role where protected branches allow.
///
/// **Request changes:** GitLab sets the reviewer state "Request changes"
/// only from the web's Submit review popup; no REST or GraphQL endpoint does
/// (gitlab-org/gitlab#451995, checked again 2026-12-09 against the merge
/// request and approvals API docs). The app revokes the viewer's approval
/// when given (`POST /unapprove`) and publishes a note that says changes are
/// requested (`requestChangesNote(summary:)`).
extension GitLabCodeHostProvider: CodePullRequestReading, CodePullRequestWriting {

    // MARK: - Reading

    func pullRequestDetail(number: Int, in repository: CodeRepository, viewer: CodeHostUser?) async throws -> CodePullRequestDetail {
        async let settings = mergeSettings(of: repository)
        async let approvals = approvalState(number: number, in: repository)
        let (request, _) = try await client.get(GitLabMergeRequestDetail.self, from: try mergeRequestURL(number, in: repository))
        let me = await resolvedViewer(viewer)
        return Self.map(request, settings: await settings, approvals: await approvals, viewer: me)
    }

    func changedFiles(of pullRequest: CodePullRequestDetail, in repository: CodeRepository, cursor: String?) async throws -> CodePage<CodeFileChange> {
        let page = GitHubCodeHostProvider.page(cursor)
        let (diffs, response) = try await client.get([GitLabDiff].self, from: try url(
            "/projects/\(repository.externalId)/merge_requests/\(pullRequest.number)/diffs",
            query: [("per_page", String(CodePullRequestReviewLimits.filesPageSize)), ("page", String(page))]
        ))
        return CodePage(items: diffs.map(Self.map), nextCursor: Self.hasNextPage(response) ? String(page + 1) : nil)
    }

    func fileDiff(of file: CodeFileChange, in pullRequest: CodePullRequestDetail, repository: CodeRepository) async throws -> CodeDiff {
        CodeUnifiedDiffParser.diff(of: file)
    }

    func reviewers(of pullRequest: CodePullRequestDetail, in repository: CodeRepository, viewer: CodeHostUser?) async throws -> [CodePullRequestReviewer] {
        async let approvals = approvalState(number: pullRequest.number, in: repository)
        async let states = reviewerStates(number: pullRequest.number, in: repository)
        let (request, _) = try await client.get(GitLabMergeRequestDetail.self, from: try mergeRequestURL(pullRequest.number, in: repository))
        let me = await resolvedViewer(viewer)
        return Self.reviewers(requested: request.reviewers ?? [], states: await states, approvals: await approvals, viewer: me)
    }

    func conversation(of pullRequest: CodePullRequestDetail, in repository: CodeRepository, viewer: CodeHostUser?) async throws -> [CodeReviewThread] {
        var limited = client
        limited.maxPages = CodePullRequestReviewLimits.conversationPages
        let discussions = try await Self.allPages([CodeHostLossy<GitLabDiscussion>].self, from: try url(
            "/projects/\(repository.externalId)/merge_requests/\(pullRequest.number)/discussions", query: [("per_page", "100")]
        ), client: limited).compactMap(\.value)
        let me = await resolvedViewer(viewer)
        return Self.threads(discussions, viewer: me)
    }

    /// The pipelines of the head commit, newest first.
    func checks(of pullRequest: CodePullRequestDetail, in repository: CodeRepository) async throws -> [CodePipelineRun] {
        guard let head = pullRequest.headSHA else { return [] }
        let page = try await pipelineRuns(in: repository, filter: CodeRunFilter(commitSHA: head), cursor: nil)
        return Self.latestPerWorkflow(page.items)
    }

    /// One listing of the open merge requests (`has_conflicts`), then the
    /// approvals and the reviewer states of the first `summaries`.
    func reviewSummaries(for pullRequests: [CodePullRequest], in repository: CodeRepository,
                         viewer: CodeHostUser?) async -> [Int: CodePullRequestReviewSummary] {
        let me = await resolvedViewer(viewer)
        let listURL = try? url("/projects/\(repository.externalId)/merge_requests", query: [("state", "opened"), ("per_page", "100")])
        var listed: [GitLabMergeRequest] = []
        if let listURL, let answer = try? await client.get([GitLabMergeRequest].self, from: listURL) {
            listed = answer.0
        }
        let conflicts = Dictionary(listed.map { ($0.iid, $0.hasConflicts) }, uniquingKeysWith: { first, _ in first })
        let picked = Array(pullRequests.prefix(CodePullRequestReviewLimits.summaries))
        return await withTaskGroup(of: (Int, CodePullRequestReviewSummary?).self) { group in
            for pull in picked {
                group.addTask {
                    async let states = self.reviewerStates(number: pull.number, in: repository)
                    guard let approvals = await self.approvalState(number: pull.number, in: repository) else { return (pull.number, nil) }
                    let requested = (pull.requestedReviewers ?? []).map { GitLabUserRef(id: nil, username: $0, name: nil) }
                    let reviewers = Self.reviewers(requested: requested, states: await states, approvals: approvals, viewer: me)
                    return (pull.number, CodePullRequestReviewSummary.from(reviewers, hasConflicts: conflicts[pull.number] ?? nil))
                }
            }
            var result: [Int: CodePullRequestReviewSummary] = [:]
            for await (number, summary) in group {
                if let summary { result[number] = summary }
            }
            return result
        }
    }

    // MARK: - Writing

    /// The line comments as draft notes, published together; the summary as
    /// a note; then the verdict: approve (`sha`), or for Request changes the
    /// approval revoked (when given) and the note saying so.
    func submitReview(_ submission: CodeReviewSubmission, on pullRequest: CodePullRequestDetail, in repository: CodeRepository) async throws {
        if submission.verdict.needsAnotherAuthor && pullRequest.isOwnedByTokenUser { throw CodePullRequestWriteError.ownPullRequest }
        let base = "/projects/\(repository.externalId)/merge_requests/\(pullRequest.number)"
        if !submission.comments.isEmpty {
            for comment in submission.comments {
                let body = GitLabDraftNoteBody(note: comment.body, position: try Self.positionBody(comment.position, of: pullRequest))
                _ = try await client.pullRequestWrite(.post, try url("\(base)/draft_notes"), body: body)
            }
            _ = try await client.pullRequestWrite(.post, try url("\(base)/draft_notes/bulk_publish"))
        }
        let writeRules = CodeHostHTTPClient.RejectionRules(conflictIsHeadChange: true, unauthorizedIsRejection: true)
        switch submission.verdict {
        case .comment:
            if let summary = submission.trimmedSummary {
                _ = try await client.pullRequestWrite(.post, try url("\(base)/notes"), body: GitLabNoteBody(body: summary))
            }
        case .approve, .approveWithSuggestions:
            // Azure DevOps' votes never reach GitLab's sheet; closest one.
            if let summary = submission.trimmedSummary {
                _ = try await client.pullRequestWrite(.post, try url("\(base)/notes"), body: GitLabNoteBody(body: summary))
            }
            _ = try await client.pullRequestWrite(.post, try url("\(base)/approve"), body: GitLabApproveBody(sha: pullRequest.headSHA),
                                                  rules: writeRules)
        case .requestChanges, .waitForAuthor:
            if await approvalState(number: pullRequest.number, in: repository)?.userHasApproved == true {
                _ = try await client.pullRequestWrite(.post, try url("\(base)/unapprove"), rules: writeRules)
            }
            let note = Self.requestChangesNote(summary: submission.trimmedSummary)
            _ = try await client.pullRequestWrite(.post, try url("\(base)/notes"), body: GitLabNoteBody(body: note))
        }
    }

    /// The note that stands for GitLab's missing "Request changes" state.
    /// English on purpose: it is written to the host for the whole team, not
    /// shown in the app.
    static func requestChangesNote(summary: String?) -> String {
        guard let summary, !summary.isEmpty else { return "**Changes requested**" }
        return "**Changes requested**\n\n\(summary)"
    }

    func addComment(_ body: String, at position: CodeReviewLinePosition, on pullRequest: CodePullRequestDetail,
                    in repository: CodeRepository) async throws -> CodeReviewThread {
        let payload = GitLabDiscussionBody(body: body, position: try Self.positionBody(position, of: pullRequest))
        let path = "/projects/\(repository.externalId)/merge_requests/\(pullRequest.number)/discussions"
        let (data, _) = try await client.pullRequestWrite(.post, try url(path), body: payload)
        let discussion = try CodeHostHTTPClient.decode(GitLabDiscussion.self, from: data)
        let me = await resolvedViewer(nil)
        guard let thread = Self.threads([discussion], viewer: me).first else { throw CodeHostError.invalidResponse }
        return thread
    }

    func reply(_ body: String, to thread: CodeReviewThread, on pullRequest: CodePullRequestDetail,
               in repository: CodeRepository) async throws -> CodeReviewComment {
        let path = "/projects/\(repository.externalId)/merge_requests/\(pullRequest.number)/discussions/\(CodeHostHTTPClient.segment(thread.id))/notes"
        let (data, _) = try await client.pullRequestWrite(.post, try url(path), body: GitLabNoteBody(body: body))
        return Self.map(try CodeHostHTTPClient.decode(GitLabDiscussion.Note.self, from: data), viewer: await resolvedViewer(nil))
    }

    func postGeneralComment(_ body: String, on pullRequest: CodePullRequestDetail, in repository: CodeRepository) async throws -> CodeReviewComment {
        let path = "/projects/\(repository.externalId)/merge_requests/\(pullRequest.number)/notes"
        let (data, _) = try await client.pullRequestWrite(.post, try url(path), body: GitLabNoteBody(body: body))
        return Self.map(try CodeHostHTTPClient.decode(GitLabDiscussion.Note.self, from: data), viewer: await resolvedViewer(nil))
    }

    /// `PUT /merge` with `sha` (409: the head moved), `squash`,
    /// `should_remove_source_branch` and the commit message of the merge or
    /// the squash commit. 401 (no right to merge), 405 / 406 / 422 (can't be
    /// merged) are refusals with GitLab's message. GitLab has no bypass of
    /// its rules: asked for one, nothing is sent.
    func merge(_ pullRequest: CodePullRequestDetail, options: CodeMergeOptions, in repository: CodeRepository) async throws {
        guard !options.bypassRules else { throw CodePullRequestWriteError.bypassUnsupported }
        let isSquash = options.method == .squash
        let message = options.method.takesCommitMessage ? options.trimmedMessage : nil
        let body = GitLabMergeBody(
            sha: options.expectedHeadSHA,
            squash: isSquash,
            shouldRemoveSourceBranch: options.deleteSourceBranch,
            mergeCommitMessage: isSquash ? nil : message,
            squashCommitMessage: isSquash ? message : nil
        )
        _ = try await client.pullRequestWrite(.put, try url("/projects/\(repository.externalId)/merge_requests/\(pullRequest.number)/merge"),
                                              body: body, rules: .init(conflictIsHeadChange: true, unauthorizedIsRejection: true))
    }

    // MARK: - Calls

    private func mergeRequestURL(_ number: Int, in repository: CodeRepository) throws -> URL {
        try url("/projects/\(repository.externalId)/merge_requests/\(number)")
    }

    /// `/approvals`; `nil` when unreadable.
    private func approvalState(number: Int, in repository: CodeRepository) async -> GitLabApprovals? {
        guard let approvalsURL = try? url("/projects/\(repository.externalId)/merge_requests/\(number)/approvals") else { return nil }
        return try? await client.get(GitLabApprovals.self, from: approvalsURL).0
    }

    /// `/reviewers` (GitLab 15.x+); `nil` when unreadable.
    private func reviewerStates(number: Int, in repository: CodeRepository) async -> [GitLabReviewerState]? {
        guard let reviewersURL = try? url("/projects/\(repository.externalId)/merge_requests/\(number)/reviewers") else { return nil }
        return (try? await client.get([CodeHostLossy<GitLabReviewerState>].self, from: reviewersURL).0)?.compactMap(\.value)
    }

    /// The project's merge settings; `nil` when unreadable.
    private func mergeSettings(of repository: CodeRepository) async -> GitLabProjectMergeSettings? {
        guard let projectURL = try? url("/projects/\(repository.externalId)") else { return nil }
        return try? await client.get(GitLabProjectMergeSettings.self, from: projectURL).0
    }

    /// `viewer`, else the token's user (best effort).
    func resolvedViewer(_ viewer: CodeHostUser?) async -> CodeHostUser? {
        if let viewer { return viewer }
        return try? await currentUser()
    }

    // MARK: - Mapping

    static func map(_ request: GitLabMergeRequestDetail, settings: GitLabProjectMergeSettings?, approvals: GitLabApprovals?,
                    viewer: CodeHostUser?) -> CodePullRequestDetail {
        let state: CodePullRequestState
        switch request.state {
        case "merged"?:            state = .merged
        case "closed"?, "locked"?: state = .closed
        default:                   state = (request.draft ?? request.workInProgress ?? false) ? .draft : .open
        }
        let (methods, preferred) = mergeMethods(settings)
        return CodePullRequestDetail(
            number: request.iid,
            title: request.title,
            body: request.description ?? "",
            author: request.author?.username,
            authorDisplayName: request.author?.name,
            state: state,
            sourceBranch: request.sourceBranch ?? "",
            targetBranch: request.targetBranch ?? "",
            headSHA: request.diffRefs?.headSha ?? request.sha,
            baseSHA: request.diffRefs?.baseSha,
            startSHA: request.diffRefs?.startSha,
            createdAt: CodeHostDate.parse(request.createdAt),
            webURL: CodeHostWebURL.parse(request.webURL),
            isOwnedByTokenUser: viewer?.matches(request.author?.username) ?? false,
            mergeability: mergeability(of: request, state: state, approvals: approvals),
            allowedMergeMethods: methods,
            defaultMergeMethod: preferred,
            deletesSourceBranchByDefault: request.forceRemoveSourceBranch ?? settings?.removeSourceBranchAfterMerge ?? false,
            changedFilesCount: request.changesCount.flatMap { Int($0.prefix { $0.isNumber }) },
            additions: nil,
            deletions: nil
        )
    }

    /// The project's merge method (merge commit, semi-linear, fast-forward)
    /// and, unless squashing is never allowed, `.squash` (only it when
    /// always); squash first and preferred when the project defaults to it.
    /// Without the settings: merge and squash, merge preferred.
    static func mergeMethods(_ settings: GitLabProjectMergeSettings?) -> ([CodeMergeMethod], CodeMergeMethod) {
        let base: CodeMergeMethod
        switch settings?.mergeMethod {
        case "rebase_merge"?: base = .rebaseMerge
        case "ff"?:           base = .fastForward
        default:              base = .merge
        }
        switch settings?.squashOption {
        case "never"?:      return ([base], base)
        case "always"?:     return ([.squash], .squash)
        case "default_on"?: return ([.squash, base], .squash)
        default:            return ([base, .squash], base)
        }
    }

    /// `detailed_merge_status` (GitLab 15.6+), else `merge_status` /
    /// `has_conflicts`.
    static func mergeability(of request: GitLabMergeRequestDetail, state: CodePullRequestState,
                             approvals: GitLabApprovals?) -> CodePullRequestMergeability {
        guard state.isOpen else { return .blocked([.notOpen]) }
        let pipelineLive = ["running", "pending", "created", "waiting_for_resource", "preparing", "scheduled"]
            .contains(request.headPipeline?.status ?? "")
        switch request.detailedMergeStatus {
        case "mergeable"?:
            return .mergeable
        case "not_approved"?, "approvals_syncing"?:
            return .blocked([.approvalsMissing(approvals?.approvalsLeft)])
        case "requested_changes"?:
            return .blocked([.changesRequested])
        case "ci_must_pass"?:
            return .blocked([pipelineLive ? .checksPending : .checksFailing])
        case "ci_still_running"?:
            return .blocked([.checksPending])
        case "draft_status"?:
            return .blocked([.draft])
        case "conflict"?:
            return .blocked([.conflicts])
        case "discussions_not_resolved"?:
            return .blocked([.unresolvedThreads])
        case "need_rebase"?:
            return .blocked([.behindTarget])
        case "not_open"?:
            return .blocked([.notOpen])
        case "checking"?, "unchecked"?, "preparing"?:
            return .unknown
        case let other?:
            return .blocked([.other(other)])
        case nil:
            if request.hasConflicts == true { return .blocked([.conflicts]) }
            if state == .draft { return .blocked([.draft]) }
            switch request.mergeStatus {
            case "can_be_merged"?:    return .mergeable
            case "cannot_be_merged"?: return .blocked([.conflicts])
            default:                  return .unknown
            }
        }
    }

    /// Approved by `approved_by`; else the reviewer state (`/reviewers`:
    /// requested_changes, reviewed, approved, unreviewed); else pending.
    /// Approvers who aren't reviewers are listed too. Viewer first.
    static func reviewers(requested: [GitLabUserRef], states: [GitLabReviewerState]?, approvals: GitLabApprovals?,
                          viewer: CodeHostUser?) -> [CodePullRequestReviewer] {
        var order: [String] = []
        var people: [String: GitLabUserRef] = [:]
        var verdicts: [String: CodeReviewVerdict] = [:]
        func add(_ user: GitLabUserRef?, _ verdict: CodeReviewVerdict) {
            guard let user, let username = user.username, !username.isEmpty else { return }
            let key = username.lowercased()
            if people[key] == nil { order.append(key) }
            people[key] = user
            verdicts[key] = verdict
        }
        for user in requested { add(user, .pending) }
        for state in states ?? [] {
            let verdict: CodeReviewVerdict
            switch state.state {
            case "requested_changes"?: verdict = .changesRequested
            case "reviewed"?:          verdict = .commented
            case "approved"?:          verdict = .approved
            default:                   verdict = .pending
            }
            add(state.user, verdict)
        }
        for approver in approvals?.approvedBy ?? [] { add(approver.user, .approved) }
        let result = order.compactMap { key -> CodePullRequestReviewer? in
            guard let user = people[key], let username = user.username, let verdict = verdicts[key] else { return nil }
            return CodePullRequestReviewer(id: username, login: username, displayName: user.name, verdict: verdict,
                                           isViewer: viewer?.matches(username) ?? false)
        }
        return result.enumerated().sorted { lhs, rhs in
            lhs.element.isViewer != rhs.element.isViewer ? lhs.element.isViewer : lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// Each discussion as a thread (system notes left out): a line thread
    /// when its first note has a position, else a general one.
    static func threads(_ discussions: [GitLabDiscussion], viewer: CodeHostUser?) -> [CodeReviewThread] {
        discussions.compactMap { discussion -> CodeReviewThread? in
            let notes = (discussion.notes ?? []).filter { $0.system != true }
            guard let first = notes.first else { return nil }
            let position = first.position.flatMap(position(of:))
            let resolvable = notes.contains { $0.resolvable == true }
            return CodeReviewThread(
                id: discussion.id,
                kind: position == nil ? .general : .line,
                position: position,
                comments: notes.map { map($0, viewer: viewer) },
                isResolved: resolvable ? notes.allSatisfy { $0.resolvable != true || $0.resolved == true } : nil,
                canReply: true
            )
        }
        .sorted { ($0.startedAt ?? .distantPast, $0.id) < ($1.startedAt ?? .distantPast, $1.id) }
    }

    static func position(of position: GitLabDiscussion.Position) -> CodeReviewLinePosition? {
        guard let path = position.newPath ?? position.oldPath else { return nil }
        let oldPath = position.oldPath.flatMap { $0 == path ? nil : $0 }
        if position.newLine == nil, let oldLine = position.oldLine {
            return CodeReviewLinePosition(path: path, oldPath: oldPath, oldLine: oldLine, newLine: nil, side: .old)
        }
        guard position.newLine != nil else { return nil }
        return CodeReviewLinePosition(path: path, oldPath: oldPath, oldLine: position.oldLine, newLine: position.newLine, side: .new)
    }

    static func map(_ note: GitLabDiscussion.Note, viewer: CodeHostUser?) -> CodeReviewComment {
        CodeReviewComment(id: String(note.id), author: note.author?.username, body: note.body ?? "",
                          createdAt: CodeHostDate.parse(note.createdAt), isViewer: viewer?.matches(note.author?.username) ?? false)
    }

    /// A line comment's `position`: the merge request's `diff_refs` and the
    /// line on its side (a context line with both numbers).
    static func positionBody(_ position: CodeReviewLinePosition, of pullRequest: CodePullRequestDetail) throws -> GitLabPositionBody {
        guard let base = pullRequest.baseSHA, let head = pullRequest.headSHA, position.line != nil else {
            throw CodePullRequestWriteError.actionRejected(hostMessage: nil)
        }
        return GitLabPositionBody(
            baseSha: base,
            startSha: pullRequest.startSHA ?? base,
            headSha: head,
            oldPath: position.previousPath,
            newPath: position.path,
            oldLine: position.oldLine,
            newLine: position.side == .new ? position.newLine : nil
        )
    }
}

// MARK: - Wire types

struct GitLabUserRef: Decodable {
    let id: Int?
    let username: String?
    let name: String?
}

/// `GET /projects/:id/merge_requests/:iid`.
struct GitLabMergeRequestDetail: Decodable {
    struct DiffRefs: Decodable {
        let baseSha: String?
        let headSha: String?
        let startSha: String?

        enum CodingKeys: String, CodingKey {
            case baseSha = "base_sha"
            case headSha = "head_sha"
            case startSha = "start_sha"
        }
    }
    struct Pipeline: Decodable { let status: String? }

    let iid: Int
    let title: String
    let description: String?
    let author: GitLabUserRef?
    /// "opened", "closed", "locked", "merged".
    let state: String?
    let draft: Bool?
    let workInProgress: Bool?
    let sourceBranch: String?
    let targetBranch: String?
    let sha: String?
    let diffRefs: DiffRefs?
    let createdAt: String?
    let webURL: String?
    let detailedMergeStatus: String?
    let mergeStatus: String?
    let hasConflicts: Bool?
    let forceRemoveSourceBranch: Bool?
    /// "4", or "1000+" past the cap.
    let changesCount: String?
    let reviewers: [GitLabUserRef]?
    let headPipeline: Pipeline?

    enum CodingKeys: String, CodingKey {
        case iid, title, description, author, state, draft, sha, reviewers
        case workInProgress = "work_in_progress"
        case sourceBranch = "source_branch"
        case targetBranch = "target_branch"
        case diffRefs = "diff_refs"
        case createdAt = "created_at"
        case webURL = "web_url"
        case detailedMergeStatus = "detailed_merge_status"
        case mergeStatus = "merge_status"
        case hasConflicts = "has_conflicts"
        case forceRemoveSourceBranch = "force_remove_source_branch"
        case changesCount = "changes_count"
        case headPipeline = "head_pipeline"
    }
}

/// `GET /merge_requests/:iid/approvals`.
struct GitLabApprovals: Decodable {
    struct Approver: Decodable { let user: GitLabUserRef? }

    let approvedBy: [Approver]?
    let approvalsLeft: Int?
    let userHasApproved: Bool?

    enum CodingKeys: String, CodingKey {
        case approvedBy = "approved_by"
        case approvalsLeft = "approvals_left"
        case userHasApproved = "user_has_approved"
    }
}

/// One entry of `GET /merge_requests/:iid/reviewers`.
struct GitLabReviewerState: Decodable {
    let user: GitLabUserRef?
    /// "unreviewed", "reviewed", "requested_changes", "approved",
    /// "unapproved".
    let state: String?
}

/// The merge settings of `GET /projects/:id`.
struct GitLabProjectMergeSettings: Decodable {
    /// "merge", "rebase_merge", "ff".
    let mergeMethod: String?
    /// "never", "always", "default_on", "default_off".
    let squashOption: String?
    let removeSourceBranchAfterMerge: Bool?

    enum CodingKeys: String, CodingKey {
        case mergeMethod = "merge_method"
        case squashOption = "squash_option"
        case removeSourceBranchAfterMerge = "remove_source_branch_after_merge"
    }
}

/// A discussion of `GET /merge_requests/:iid/discussions`.
struct GitLabDiscussion: Decodable {
    struct Position: Decodable {
        let oldPath: String?
        let newPath: String?
        let oldLine: Int?
        let newLine: Int?

        enum CodingKeys: String, CodingKey {
            case oldPath = "old_path"
            case newPath = "new_path"
            case oldLine = "old_line"
            case newLine = "new_line"
        }
    }
    struct Note: Decodable {
        let id: Int
        let body: String?
        let author: GitLabUserRef?
        let createdAt: String?
        let system: Bool?
        let resolvable: Bool?
        let resolved: Bool?
        let position: Position?

        enum CodingKeys: String, CodingKey {
            case id, body, author, system, resolvable, resolved, position
            case createdAt = "created_at"
        }
    }

    let id: String
    let notes: [Note]?
}

struct GitLabPositionBody: Encodable {
    let positionType = "text"
    let baseSha: String
    let startSha: String
    let headSha: String
    let oldPath: String
    let newPath: String
    let oldLine: Int?
    let newLine: Int?

    enum CodingKeys: String, CodingKey {
        case positionType = "position_type"
        case baseSha = "base_sha"
        case startSha = "start_sha"
        case headSha = "head_sha"
        case oldPath = "old_path"
        case newPath = "new_path"
        case oldLine = "old_line"
        case newLine = "new_line"
    }
}

struct GitLabDraftNoteBody: Encodable {
    let note: String
    let position: GitLabPositionBody
}

struct GitLabDiscussionBody: Encodable {
    let body: String
    let position: GitLabPositionBody
}

struct GitLabNoteBody: Encodable {
    let body: String
}

struct GitLabApproveBody: Encodable {
    let sha: String?
}

struct GitLabMergeBody: Encodable {
    let sha: String?
    let squash: Bool
    let shouldRemoveSourceBranch: Bool
    let mergeCommitMessage: String?
    let squashCommitMessage: String?

    enum CodingKeys: String, CodingKey {
        case sha, squash
        case shouldRemoveSourceBranch = "should_remove_source_branch"
        case mergeCommitMessage = "merge_commit_message"
        case squashCommitMessage = "squash_commit_message"
    }
}
