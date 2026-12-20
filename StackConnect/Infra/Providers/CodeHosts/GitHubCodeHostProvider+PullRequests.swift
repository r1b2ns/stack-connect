import Foundation

/// GitHub REST v3 pull request reviews (plan `pull-request-reviews.md`, API
/// table): the pull request (`/pulls/{n}`: SHAs, `mergeable_state`, line
/// counts), its files (`/pulls/{n}/files`, patches), reviews
/// (`/pulls/{n}/reviews`, the latest verdict per user), review comments
/// (`/pulls/{n}/comments`, threads by `in_reply_to_id`) and conversation
/// comments (`/issues/{n}/comments`), the repository's merge settings
/// (`allow_*`, `delete_branch_on_merge`) and the Actions runs of the head.
///
/// Writes: one `POST /pulls/{n}/reviews` per review (event, body, commit and
/// every line comment with `line` + `side`), `POST /pulls/{n}/comments` (a
/// single line comment), `POST /pulls/{n}/comments/{id}/replies`,
/// `POST /issues/{n}/comments`, `PUT /pulls/{n}/merge` (bypassing the
/// rules: `PUT /pulls/{n}/merge-async`, `+MergeBypass`) and, when the
/// repository doesn't delete merged branches itself,
/// `DELETE /git/refs/heads/{branch}`. They take, on a fine-grained token,
/// "Pull requests: Read and write" (+ "Contents: Read and write" to merge);
/// on a classic token, `repo`. Thread resolution isn't in REST (GraphQL
/// only): `isResolved` is `nil`.
extension GitHubCodeHostProvider: CodePullRequestReading, CodePullRequestWriting {

    // MARK: - Reading

    func pullRequestDetail(number: Int, in repository: CodeRepository, viewer: CodeHostUser?) async throws -> CodePullRequestDetail {
        async let settings = mergeSettings(of: repository)
        async let reviews = reviewList(number: number, in: repository)
        let (pull, _) = try await client.get(GitHubPullRequestDetail.self, from: try pullURL(number, in: repository))
        let me = await resolvedViewer(viewer)
        let reviewers = Self.reviewers(of: pull, reviews: (try? await reviews) ?? [], viewer: me)
        var runs: [CodePipelineRun] = []
        var canBypass: Bool?
        if pull.mergeableState == "blocked" {
            // Best effort, never failing the detail (`+MergeBypass`).
            async let bypass = viewerCanBypassRules(number: number, in: repository)
            if let head = pull.head?.sha {
                runs = (try? await pipelineRuns(in: repository, filter: CodeRunFilter(commitSHA: head), cursor: nil).items) ?? []
            }
            canBypass = await bypass
        }
        var detail = Self.map(pull, settings: await settings, reviewers: reviewers, runs: runs, viewer: me)
        detail.bypassesMergeRules = canBypass
        return detail
    }

    func changedFiles(of pullRequest: CodePullRequestDetail, in repository: CodeRepository, cursor: String?) async throws -> CodePage<CodeFileChange> {
        let page = Self.page(cursor)
        let (files, response) = try await client.get([GitHubCommitDetail.File].self, from: try url(
            "/repos/\(repository.fullPath)/pulls/\(pullRequest.number)/files",
            query: [("per_page", String(CodePullRequestReviewLimits.filesPageSize)), ("page", String(page))]
        ))
        let hasNext = CodeHostHTTPClient.nextPageURL(response) != nil
        return CodePage(items: files.map(Self.map), nextCursor: hasNext ? String(page + 1) : nil)
    }

    func fileDiff(of file: CodeFileChange, in pullRequest: CodePullRequestDetail, repository: CodeRepository) async throws -> CodeDiff {
        CodeUnifiedDiffParser.diff(of: file)
    }

    func reviewers(of pullRequest: CodePullRequestDetail, in repository: CodeRepository, viewer: CodeHostUser?) async throws -> [CodePullRequestReviewer] {
        async let reviews = reviewList(number: pullRequest.number, in: repository)
        let (pull, _) = try await client.get(GitHubPullRequestDetail.self, from: try pullURL(pullRequest.number, in: repository))
        return Self.reviewers(of: pull, reviews: try await reviews, viewer: await resolvedViewer(viewer))
    }

    /// Conversation comments (none when the token can't read Issues), review
    /// summaries with a body, and the review comments grouped in threads.
    func conversation(of pullRequest: CodePullRequestDetail, in repository: CodeRepository, viewer: CodeHostUser?) async throws -> [CodeReviewThread] {
        let limited: CodeHostHTTPClient = {
            var limited = client
            limited.maxPages = CodePullRequestReviewLimits.conversationPages
            return limited
        }()
        let base = "/repos/\(repository.fullPath)"
        async let reviewComments = limited.getAllPages([CodeHostLossy<GitHubPullReviewComment>].self,
                                                       from: try url("\(base)/pulls/\(pullRequest.number)/comments", query: [("per_page", "100")]))
        async let reviews = reviewList(number: pullRequest.number, in: repository)
        var issueComments: [GitHubIssueComment] = []
        do {
            issueComments = try await limited.getAllPages([CodeHostLossy<GitHubIssueComment>].self,
                                                          from: try url("\(base)/issues/\(pullRequest.number)/comments", query: [("per_page", "100")]))
                .compactMap(\.value)
        } catch CodeHostError.missingScope {
            // A token without Issues: read has no conversation comments.
        }
        let me = await resolvedViewer(viewer)
        return Self.threads(issueComments: issueComments, reviews: try await reviews,
                            reviewComments: try await reviewComments.compactMap(\.value), viewer: me)
    }

    /// The Actions runs of the head commit, the latest per workflow.
    func checks(of pullRequest: CodePullRequestDetail, in repository: CodeRepository) async throws -> [CodePipelineRun] {
        guard let head = pullRequest.headSHA else { return [] }
        let page = try await pipelineRuns(in: repository, filter: CodeRunFilter(commitSHA: head), cursor: nil)
        return Self.latestPerWorkflow(page.items)
    }

    /// The reviews of the first `summaries` pull requests, one call each.
    func reviewSummaries(for pullRequests: [CodePullRequest], in repository: CodeRepository,
                         viewer: CodeHostUser?) async -> [Int: CodePullRequestReviewSummary] {
        let me = await resolvedViewer(viewer)
        let picked = Array(pullRequests.prefix(CodePullRequestReviewLimits.summaries))
        return await withTaskGroup(of: (Int, CodePullRequestReviewSummary?).self) { group in
            for pull in picked {
                group.addTask {
                    guard let reviews = try? await self.reviewList(number: pull.number, in: repository) else { return (pull.number, nil) }
                    let reviewers = Self.reviewers(author: pull.author, requested: pull.requestedReviewers ?? [], teams: [],
                                                   reviews: reviews, viewer: me)
                    return (pull.number, CodePullRequestReviewSummary.from(reviewers))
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

    /// One `POST /pulls/{n}/reviews` with the event, the summary, the head
    /// commit and every pending line comment (`line` + `side`).
    func submitReview(_ submission: CodeReviewSubmission, on pullRequest: CodePullRequestDetail, in repository: CodeRepository) async throws {
        if submission.verdict.needsAnotherAuthor && pullRequest.isOwnedByTokenUser { throw CodePullRequestWriteError.ownPullRequest }
        let body = GitHubReviewBody(
            commitId: pullRequest.headSHA,
            body: submission.trimmedSummary,
            event: Self.event(submission.verdict),
            comments: submission.comments.compactMap { comment in
                comment.position.line.map {
                    GitHubReviewBody.Comment(path: comment.position.path, body: comment.body, line: $0, side: comment.position.githubSide)
                }
            }
        )
        _ = try await client.pullRequestWrite(.post, try url("/repos/\(repository.fullPath)/pulls/\(pullRequest.number)/reviews"), body: body)
    }

    static func event(_ verdict: CodeReviewSubmissionVerdict) -> String {
        switch verdict {
        case .comment:        return "COMMENT"
        // The Azure DevOps votes never reach GitHub's sheet; closest event.
        case .approve, .approveWithSuggestions: return "APPROVE"
        case .requestChanges, .waitForAuthor:   return "REQUEST_CHANGES"
        }
    }

    func addComment(_ body: String, at position: CodeReviewLinePosition, on pullRequest: CodePullRequestDetail,
                    in repository: CodeRepository) async throws -> CodeReviewThread {
        guard let line = position.line, let head = pullRequest.headSHA else { throw CodePullRequestWriteError.actionRejected(hostMessage: nil) }
        let payload = GitHubLineCommentBody(body: body, commitId: head, path: position.path, line: line, side: position.githubSide)
        let (data, _) = try await client.pullRequestWrite(.post, try url("/repos/\(repository.fullPath)/pulls/\(pullRequest.number)/comments"),
                                                         body: payload)
        let comment = try CodeHostHTTPClient.decode(GitHubPullReviewComment.self, from: data)
        let me = await resolvedViewer(nil)
        return Self.threads(issueComments: [], reviews: [], reviewComments: [comment], viewer: me).first
            ?? CodeReviewThread(id: String(comment.id), kind: .line, position: position,
                                comments: [Self.map(comment, viewer: me)], isResolved: nil, canReply: true)
    }

    /// A line thread: `POST /pulls/{n}/comments/{root}/replies`; anything
    /// else gets a conversation comment.
    func reply(_ body: String, to thread: CodeReviewThread, on pullRequest: CodePullRequestDetail,
               in repository: CodeRepository) async throws -> CodeReviewComment {
        guard thread.kind == .line, thread.canReply else {
            return try await postGeneralComment(body, on: pullRequest, in: repository)
        }
        let path = "/repos/\(repository.fullPath)/pulls/\(pullRequest.number)/comments/\(CodeHostHTTPClient.segment(thread.id))/replies"
        let (data, _) = try await client.pullRequestWrite(.post, try url(path), body: GitHubCommentBody(body: body))
        return Self.map(try CodeHostHTTPClient.decode(GitHubPullReviewComment.self, from: data), viewer: await resolvedViewer(nil))
    }

    func postGeneralComment(_ body: String, on pullRequest: CodePullRequestDetail, in repository: CodeRepository) async throws -> CodeReviewComment {
        let path = "/repos/\(repository.fullPath)/issues/\(pullRequest.number)/comments"
        let (data, _) = try await client.pullRequestWrite(.post, try url(path), body: GitHubCommentBody(body: body))
        let comment = try CodeHostHTTPClient.decode(GitHubIssueComment.self, from: data)
        return CodeReviewComment(id: "issue.\(comment.id)", author: comment.user?.login, body: comment.body ?? body,
                                 createdAt: CodeHostDate.parse(comment.createdAt), isViewer: true)
    }

    /// `PUT /pulls/{n}/merge` (a 409 is a head that moved), or, bypassing
    /// the rules, the asynchronous merge followed until it ends
    /// (`mergeBypassingRules`); then the source branch is deleted when
    /// asked, the repository doesn't do it itself and it isn't a fork's
    /// (best effort: the merge stands either way).
    func merge(_ pullRequest: CodePullRequestDetail, options: CodeMergeOptions, in repository: CodeRepository) async throws {
        if options.bypassRules {
            try await mergeBypassingRules(pullRequest, options: options, in: repository)
        } else {
            let body = GitHubMergeBody(
                mergeMethod: Self.mergeMethod(options.method),
                sha: options.expectedHeadSHA,
                commitTitle: options.method.takesCommitMessage ? options.trimmedTitle : nil,
                commitMessage: options.method.takesCommitMessage ? options.trimmedMessage : nil
            )
            _ = try await client.pullRequestWrite(.put, try url("/repos/\(repository.fullPath)/pulls/\(pullRequest.number)/merge"), body: body,
                                                  rules: .init(conflictIsHeadChange: true))
        }
        guard options.deleteSourceBranch, !pullRequest.deletesSourceBranchByDefault, !pullRequest.isFromFork,
              !pullRequest.sourceBranch.isEmpty else { return }
        let ref = pullRequest.sourceBranch.split(separator: "/").map { CodeHostHTTPClient.segment(String($0)) }.joined(separator: "/")
        do {
            _ = try await client.pullRequestWrite(.delete, try url("/repos/\(repository.fullPath)/git/refs/heads/\(ref)"))
        } catch {
            Log.print.notice("[GitHub] Source branch not deleted after merge")
        }
    }

    /// GitHub's `merge_method`: only merge, squash and rebase exist.
    static func mergeMethod(_ method: CodeMergeMethod) -> String {
        switch method {
        case .squash:                   return "squash"
        case .rebase:                   return "rebase"
        case .merge, .rebaseMerge, .fastForward: return "merge"
        }
    }

    // MARK: - Calls

    private func pullURL(_ number: Int, in repository: CodeRepository) throws -> URL {
        try url("/repos/\(repository.fullPath)/pulls/\(number)")
    }

    /// Every review (a few pages at most), oldest first.
    private func reviewList(number: Int, in repository: CodeRepository) async throws -> [GitHubReview] {
        var limited = client
        limited.maxPages = CodePullRequestReviewLimits.conversationPages
        return try await limited.getAllPages([CodeHostLossy<GitHubReview>].self, from: try url(
            "/repos/\(repository.fullPath)/pulls/\(number)/reviews", query: [("per_page", "100")]
        )).compactMap(\.value)
    }

    /// The repository's merge settings; `nil` when unreadable (every method
    /// allowed then).
    private func mergeSettings(of repository: CodeRepository) async -> GitHubMergeSettings? {
        guard let settingsURL = try? url("/repos/\(repository.fullPath)") else { return nil }
        return try? await client.get(GitHubMergeSettings.self, from: settingsURL).0
    }

    /// `viewer`, else the token's user (best effort).
    func resolvedViewer(_ viewer: CodeHostUser?) async -> CodeHostUser? {
        if let viewer { return viewer }
        return try? await currentUser()
    }

    // MARK: - Mapping

    static func map(_ pull: GitHubPullRequestDetail, settings: GitHubMergeSettings?, reviewers: [CodePullRequestReviewer],
                    runs: [CodePipelineRun], viewer: CodeHostUser?) -> CodePullRequestDetail {
        let state: CodePullRequestState
        if pull.merged == true || pull.mergedAt != nil {
            state = .merged
        } else if pull.state == "closed" {
            state = .closed
        } else {
            state = pull.draft == true ? .draft : .open
        }
        let methods = allowedMergeMethods(settings)
        let headRepository = pull.head?.repo?.fullName
        let baseRepository = pull.base?.repo?.fullName
        return CodePullRequestDetail(
            number: pull.number,
            title: pull.title,
            body: pull.body ?? "",
            author: pull.user?.login,
            authorDisplayName: nil,
            state: state,
            sourceBranch: pull.head?.ref ?? "",
            targetBranch: pull.base?.ref ?? "",
            headSHA: pull.head?.sha,
            baseSHA: pull.base?.sha,
            createdAt: CodeHostDate.parse(pull.createdAt),
            webURL: CodeHostWebURL.parse(pull.htmlURL),
            isOwnedByTokenUser: viewer?.matches(pull.user?.login) ?? false,
            mergeability: mergeability(of: pull, state: state, reviewers: reviewers, runs: runs),
            allowedMergeMethods: methods,
            defaultMergeMethod: methods.first,
            deletesSourceBranchByDefault: settings?.deleteBranchOnMerge ?? false,
            changedFilesCount: pull.changedFiles,
            additions: pull.additions,
            deletions: pull.deletions,
            isFromFork: headRepository != nil && baseRepository != nil && headRepository != baseRepository
        )
    }

    /// `allow_merge_commit`, `allow_squash_merge`, `allow_rebase_merge` (a
    /// missing one is allowed; none allowed reads as all).
    static func allowedMergeMethods(_ settings: GitHubMergeSettings?) -> [CodeMergeMethod] {
        var methods: [CodeMergeMethod] = []
        if settings?.allowMergeCommit ?? true { methods.append(.merge) }
        if settings?.allowSquashMerge ?? true { methods.append(.squash) }
        if settings?.allowRebaseMerge ?? true { methods.append(.rebase) }
        return methods.isEmpty ? [.merge, .squash, .rebase] : methods
    }

    /// `mergeable_state`: clean / unstable / has_hooks merge; dirty,
    /// draft, behind block; blocked is told apart from the head's runs and
    /// the reviews (branch protection isn't readable with these scopes);
    /// unknown (or `mergeable: null`) lets the call decide.
    static func mergeability(of pull: GitHubPullRequestDetail, state: CodePullRequestState,
                             reviewers: [CodePullRequestReviewer], runs: [CodePipelineRun]) -> CodePullRequestMergeability {
        guard state.isOpen else { return .blocked([.notOpen]) }
        switch pull.mergeableState {
        case "clean"?, "unstable"?, "has_hooks"?:
            return pull.mergeable == false ? .blocked([.conflicts]) : .mergeable
        case "dirty"?:
            return .blocked([.conflicts])
        case "draft"?:
            return .blocked([.draft])
        case "behind"?:
            return .blocked([.behindTarget])
        case "blocked"?:
            var blocks: [CodePullRequestMergeBlock] = []
            let latest = latestPerWorkflow(runs)
            if latest.contains(where: { $0.status == .failed }) {
                blocks.append(.checksFailing)
            } else if latest.contains(where: \.isLive) {
                blocks.append(.checksPending)
            }
            let people = reviewers.filter { !$0.isTeam }
            if people.contains(where: { $0.verdict == .changesRequested }) {
                blocks.append(.changesRequested)
            } else if !people.contains(where: { $0.verdict.isApproval }) {
                blocks.append(.approvalsMissing(nil))
            }
            return .blocked(blocks.isEmpty ? [.other("blocked")] : blocks)
        default:
            if pull.mergeable == false { return .blocked([.conflicts]) }
            return .unknown
        }
    }

    static func reviewers(of pull: GitHubPullRequestDetail, reviews: [GitHubReview], viewer: CodeHostUser?) -> [CodePullRequestReviewer] {
        reviewers(author: pull.user?.login, requested: (pull.requestedReviewers ?? []).compactMap(\.login),
                  teams: pull.requestedTeams ?? [], reviews: reviews, viewer: viewer)
    }

    /// The latest verdict per user: an approval or a change request stays
    /// until a later one (or a dismissal); a comment only counts without
    /// one. Someone asked again is pending. The author's own reviews are left
    /// out. Viewer first, then by first review, then the ones asked.
    static func reviewers(author: String?, requested: [String], teams: [GitHubPullRequestDetail.Team],
                          reviews: [GitHubReview], viewer: CodeHostUser?) -> [CodePullRequestReviewer] {
        var order: [String] = []
        var verdicts: [String: CodeReviewVerdict] = [:]
        var names: [String: String] = [:]
        let sorted = reviews.enumerated().sorted { lhs, rhs in
            let left = CodeHostDate.parse(lhs.element.submittedAt) ?? .distantPast
            let right = CodeHostDate.parse(rhs.element.submittedAt) ?? .distantPast
            return left == right ? lhs.offset < rhs.offset : left < right
        }.map(\.element)
        for review in sorted {
            guard let login = review.user?.login, login.lowercased() != author?.lowercased() else { continue }
            let key = login.lowercased()
            if verdicts[key] == nil, review.state != "PENDING" {
                order.append(key)
                names[key] = login
            }
            switch review.state {
            case "APPROVED":          verdicts[key] = .approved
            case "CHANGES_REQUESTED": verdicts[key] = .changesRequested
            case "DISMISSED":         verdicts[key] = .commented
            case "COMMENTED":
                if verdicts[key] == nil || verdicts[key] == .commented { verdicts[key] = .commented }
            default:                  break
            }
        }
        for login in requested {
            let key = login.lowercased()
            if verdicts[key] == nil { order.append(key) }
            names[key] = login
            verdicts[key] = .pending
        }
        var result = order.compactMap { key -> CodePullRequestReviewer? in
            guard let verdict = verdicts[key], let login = names[key] else { return nil }
            return CodePullRequestReviewer(id: login, login: login, displayName: nil, verdict: verdict,
                                           isViewer: viewer?.matches(login) ?? false)
        }
        result += teams.map { team in
            CodePullRequestReviewer(id: "team:\(team.slug ?? team.name ?? "")", login: team.slug, displayName: team.name,
                                    verdict: .pending, isTeam: true)
        }
        return result.enumerated().sorted { lhs, rhs in
            lhs.element.isViewer != rhs.element.isViewer ? lhs.element.isViewer : lhs.offset < rhs.offset
        }.map(\.element)
    }

    static func verdict(of review: GitHubReview) -> CodeReviewVerdict? {
        switch review.state {
        case "APPROVED":          return .approved
        case "CHANGES_REQUESTED": return .changesRequested
        case "COMMENTED":         return .commented
        default:                  return nil
        }
    }

    /// Conversation comments (one thread each, answered with a new
    /// comment), reviews with a summary (their verdict as a badge) and review
    /// comments grouped by their root (`in_reply_to_id`), oldest first.
    static func threads(issueComments: [GitHubIssueComment], reviews: [GitHubReview],
                        reviewComments: [GitHubPullReviewComment], viewer: CodeHostUser?) -> [CodeReviewThread] {
        var threads: [CodeReviewThread] = issueComments.map { comment in
            CodeReviewThread(
                id: "issue.\(comment.id)", kind: .general, position: nil,
                comments: [CodeReviewComment(id: "issue.\(comment.id)", author: comment.user?.login, body: comment.body ?? "",
                                             createdAt: CodeHostDate.parse(comment.createdAt),
                                             isViewer: viewer?.matches(comment.user?.login) ?? false)],
                isResolved: nil, canReply: false
            )
        }
        for review in reviews {
            guard let body = review.body?.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty,
                  review.state != "PENDING" else { continue }
            threads.append(CodeReviewThread(
                id: "review.\(review.id)", kind: .review, position: nil,
                comments: [CodeReviewComment(id: "review.\(review.id)", author: review.user?.login, body: body,
                                             createdAt: CodeHostDate.parse(review.submittedAt), verdict: verdict(of: review),
                                             isViewer: viewer?.matches(review.user?.login) ?? false)],
                isResolved: nil, canReply: false
            ))
        }
        let byId = Dictionary(reviewComments.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func rootId(of comment: GitHubPullReviewComment) -> Int {
            var current = comment
            var hops = 0
            while let parent = current.inReplyToId, let next = byId[parent], hops < 50 {
                current = next
                hops += 1
            }
            return current.inReplyToId ?? current.id
        }
        var grouped: [Int: [GitHubPullReviewComment]] = [:]
        var rootOrder: [Int] = []
        for comment in reviewComments {
            let root = rootId(of: comment)
            if grouped[root] == nil { rootOrder.append(root) }
            grouped[root, default: []].append(comment)
        }
        for rootKey in rootOrder {
            let comments = (grouped[rootKey] ?? []).sorted {
                (CodeHostDate.parse($0.createdAt) ?? .distantPast, $0.id) < (CodeHostDate.parse($1.createdAt) ?? .distantPast, $1.id)
            }
            guard let root = comments.first(where: { $0.id == rootKey }) ?? comments.first else { continue }
            threads.append(CodeReviewThread(
                id: String(root.id), kind: .line, position: position(of: root),
                comments: comments.map { map($0, viewer: viewer) },
                isResolved: nil, isOutdated: root.line == nil, canReply: true
            ))
        }
        return threads.sorted { ($0.startedAt ?? .distantPast, $0.id) < ($1.startedAt ?? .distantPast, $1.id) }
    }

    /// The current line when the comment still sits on the diff, else the
    /// original one (an outdated thread).
    static func position(of comment: GitHubPullReviewComment) -> CodeReviewLinePosition? {
        guard let path = comment.path else { return nil }
        let line = comment.line ?? comment.originalLine
        if comment.side == "LEFT" {
            return CodeReviewLinePosition(path: path, oldLine: line, newLine: nil, side: .old)
        }
        return CodeReviewLinePosition(path: path, oldLine: nil, newLine: line, side: .new)
    }

    static func map(_ comment: GitHubPullReviewComment, viewer: CodeHostUser?) -> CodeReviewComment {
        CodeReviewComment(id: String(comment.id), author: comment.user?.login, body: comment.body ?? "",
                          createdAt: CodeHostDate.parse(comment.createdAt), isViewer: viewer?.matches(comment.user?.login) ?? false)
    }
}

// MARK: - Wire types

/// `GET /repos/{r}/pulls/{n}`.
struct GitHubPullRequestDetail: Decodable {
    struct User: Decodable { let login: String? }
    struct Team: Decodable {
        let slug: String?
        let name: String?
    }
    struct Ref: Decodable {
        struct Repo: Decodable {
            let fullName: String?

            enum CodingKeys: String, CodingKey {
                case fullName = "full_name"
            }
        }
        let ref: String?
        let sha: String?
        let repo: Repo?
    }

    let number: Int
    let title: String
    let body: String?
    let user: User?
    /// "open" or "closed".
    let state: String?
    let draft: Bool?
    let merged: Bool?
    let mergedAt: String?
    let head: Ref?
    let base: Ref?
    let createdAt: String?
    let htmlURL: String?
    /// `nil` while GitHub computes it.
    let mergeable: Bool?
    /// "clean", "unstable", "has_hooks", "dirty", "draft", "behind",
    /// "blocked", "unknown".
    let mergeableState: String?
    let additions: Int?
    let deletions: Int?
    let changedFiles: Int?
    let requestedReviewers: [User]?
    let requestedTeams: [Team]?

    enum CodingKeys: String, CodingKey {
        case number, title, body, user, state, draft, merged, head, base, mergeable, additions, deletions
        case mergedAt = "merged_at"
        case createdAt = "created_at"
        case htmlURL = "html_url"
        case mergeableState = "mergeable_state"
        case changedFiles = "changed_files"
        case requestedReviewers = "requested_reviewers"
        case requestedTeams = "requested_teams"
    }
}

/// A review of `GET /pulls/{n}/reviews`.
struct GitHubReview: Decodable {
    struct User: Decodable { let login: String? }

    let id: Int
    let user: User?
    /// "APPROVED", "CHANGES_REQUESTED", "COMMENTED", "DISMISSED", "PENDING".
    let state: String?
    let body: String?
    let submittedAt: String?

    enum CodingKeys: String, CodingKey {
        case id, user, state, body
        case submittedAt = "submitted_at"
    }
}

/// A review comment of `GET /pulls/{n}/comments`.
struct GitHubPullReviewComment: Decodable {
    struct User: Decodable { let login: String? }

    let id: Int
    let user: User?
    let body: String?
    let path: String?
    /// `nil` once the line is gone from the diff (outdated).
    let line: Int?
    let originalLine: Int?
    /// "LEFT" or "RIGHT".
    let side: String?
    let inReplyToId: Int?
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id, user, body, path, line, side
        case originalLine = "original_line"
        case inReplyToId = "in_reply_to_id"
        case createdAt = "created_at"
    }
}

/// The merge settings of `GET /repos/{r}`.
struct GitHubMergeSettings: Decodable {
    let allowMergeCommit: Bool?
    let allowSquashMerge: Bool?
    let allowRebaseMerge: Bool?
    let deleteBranchOnMerge: Bool?

    enum CodingKeys: String, CodingKey {
        case allowMergeCommit = "allow_merge_commit"
        case allowSquashMerge = "allow_squash_merge"
        case allowRebaseMerge = "allow_rebase_merge"
        case deleteBranchOnMerge = "delete_branch_on_merge"
    }
}

struct GitHubReviewBody: Encodable {
    struct Comment: Encodable {
        let path: String
        let body: String
        let line: Int
        /// "LEFT" or "RIGHT".
        let side: String
    }

    let commitId: String?
    let body: String?
    let event: String
    let comments: [Comment]

    enum CodingKeys: String, CodingKey {
        case body, event, comments
        case commitId = "commit_id"
    }
}

struct GitHubLineCommentBody: Encodable {
    let body: String
    let commitId: String
    let path: String
    let line: Int
    let side: String

    enum CodingKeys: String, CodingKey {
        case body, path, line, side
        case commitId = "commit_id"
    }
}

struct GitHubCommentBody: Encodable {
    let body: String
}

struct GitHubMergeBody: Encodable {
    let mergeMethod: String
    let sha: String?
    let commitTitle: String?
    let commitMessage: String?

    enum CodingKeys: String, CodingKey {
        case sha
        case mergeMethod = "merge_method"
        case commitTitle = "commit_title"
        case commitMessage = "commit_message"
    }
}
