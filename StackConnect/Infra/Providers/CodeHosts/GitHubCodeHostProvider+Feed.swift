import Foundation

/// GitHub REST v3 feed (plan `code-repositories-and-feed.md`): Activity from
/// the events the user received (`/users/{me}/received_events`, 90 days,
/// 300 events at most), the inbox from Notifications (`/notifications`,
/// classic tokens with `notifications` only: a fine-grained token gets a 403,
/// `.missingScope`) and a push's commits (`/compare/{before}...{head}`).
extension GitHubCodeHostProvider: CodeActivityFeedReading, CodeInboxReading, CodePushReading {

    // MARK: - Activity

    /// One page of 100 received events; `repositories` is ignored. Polled
    /// politely (`pollingCache`): `If-None-Match` with the last `ETag`, and no
    /// call before `X-Poll-Interval` has passed.
    func activityFeed(viewer: CodeHostUser, repositories: [CodeRepository]) async throws -> [CodeFeedEvent] {
        let events = try await client.getPolled([GitHubFeedEvent].self, from: try url(
            "/users/\(CodeHostHTTPClient.segment(viewer.login))/received_events", query: [("per_page", "100")]
        ), cache: pollingCache)
        return events.compactMap { Self.map($0, webBase: Self.webBase(for: baseURL)) }
    }

    /// github.com for the public API, the instance for GitHub Enterprise
    /// Server (`https://host/api/v3` → `https://host`).
    static func webBase(for apiURL: URL) -> URL {
        if apiURL.host == "api.github.com" { return URL(string: "https://github.com")! }
        var text = apiURL.absoluteString
        if let range = text.range(of: "/api/v3") { text.removeSubrange(range.lowerBound..<text.endIndex) }
        return URL(string: text) ?? apiURL
    }

    /// One received event as a feed row; `nil` for the kinds the feed
    /// doesn't show (wiki, membership…) or an unreadable one.
    static func map(_ event: GitHubFeedEvent, webBase: URL) -> CodeFeedEvent? {
        guard let date = CodeHostDate.parse(event.createdAt), let repositoryPath = event.repo?.name else { return nil }
        let payload = event.payload
        let repositoryURL = webBase.appendingPathComponent(repositoryPath)
        func make(_ kind: CodeFeedEventKind, subject: String?, excerpt: String?, target: CodeFeedTarget, web: URL?) -> CodeFeedEvent {
            CodeFeedEvent(id: event.id, kind: kind, actor: event.actor?.login, actorAvatarURL: CodeHostWebURL.parse(event.actor?.avatarURL),
                          repositoryPath: repositoryPath, subject: subject, excerpt: excerpt, date: date, target: target, webURL: web)
        }
        switch event.type {
        case "PushEvent":
            guard let ref = payload?.ref, ref.hasPrefix("refs/heads/") else { return nil }
            let branch = ref.removingPrefix("refs/heads/")
            let reference = CodePushReference(branch: branch, beforeSHA: payload?.before, headSHA: payload?.head, pushId: payload?.pushId.map(String.init),
                                              actor: event.actor?.login, date: date, commitCount: payload?.size ?? payload?.commits?.count)
            return make(.push, subject: branch, excerpt: payload?.commits?.last?.message?.firstLine, target: .push(reference),
                        web: repositoryURL.appendingPathComponent("commits/\(branch)"))
        case "CreateEvent":
            guard let ref = payload?.ref else { return nil }
            switch payload?.refType {
            case "branch"?:
                return make(.branchCreated, subject: ref, excerpt: nil, target: .repository(path: repositoryPath),
                            web: repositoryURL.appendingPathComponent("tree/\(ref)"))
            case "tag"?:
                return make(.tagCreated, subject: ref, excerpt: nil, target: .release(tag: ref),
                            web: repositoryURL.appendingPathComponent("releases/tag/\(ref)"))
            default:
                return nil
            }
        case "PullRequestEvent":
            guard let number = payload?.number ?? payload?.pullRequest?.number else { return nil }
            let kind: CodeFeedEventKind
            switch payload?.action {
            case "opened"?, "reopened"?: kind = .pullRequestOpened
            case "merged"?:              kind = .pullRequestMerged
            case "closed"?:
                kind = payload?.pullRequest?.merged == true || payload?.pullRequest?.mergedAt != nil ? .pullRequestMerged : .pullRequestClosed
            default:
                return nil
            }
            return make(kind, subject: "#\(number)", excerpt: payload?.pullRequest?.title, target: .pullRequest(number: number),
                        web: CodeHostWebURL.parse(payload?.pullRequest?.htmlURL) ?? repositoryURL.appendingPathComponent("pull/\(number)"))
        case "PullRequestReviewEvent":
            guard let number = payload?.pullRequest?.number else { return nil }
            return make(.pullRequestReview, subject: "#\(number)", excerpt: payload?.pullRequest?.title, target: .pullRequest(number: number),
                        web: CodeHostWebURL.parse(payload?.pullRequest?.htmlURL))
        case "PullRequestReviewCommentEvent":
            guard let number = payload?.pullRequest?.number else { return nil }
            let commentId = payload?.comment?.id.map(String.init)
            return make(.pullRequestComment, subject: "#\(number)", excerpt: excerpt(payload?.comment?.body),
                        target: .pullRequest(number: number, commentId: commentId), web: CodeHostWebURL.parse(payload?.comment?.htmlURL))
        case "IssueCommentEvent":
            guard let issue = payload?.issue, let number = issue.number else { return nil }
            let commentId = payload?.comment?.id.map(String.init)
            let isPull = issue.pullRequest != nil
            return make(isPull ? .pullRequestComment : .issueComment, subject: "#\(number)", excerpt: excerpt(payload?.comment?.body),
                        target: isPull ? .pullRequest(number: number, commentId: commentId) : .issue(number: number, commentId: commentId),
                        web: CodeHostWebURL.parse(payload?.comment?.htmlURL))
        case "IssuesEvent":
            guard let issue = payload?.issue, let number = issue.number else { return nil }
            let kind: CodeFeedEventKind
            switch payload?.action {
            case "opened"?, "reopened"?: kind = .issueOpened
            case "closed"?:              kind = .issueClosed
            default:                     return nil
            }
            return make(kind, subject: "#\(number)", excerpt: issue.title, target: .issue(number: number),
                        web: CodeHostWebURL.parse(issue.htmlURL))
        case "ReleaseEvent":
            guard payload?.action == "published", let tag = payload?.release?.tagName else { return nil }
            return make(.releasePublished, subject: tag, excerpt: payload?.release?.name.flatMap { $0.isEmpty ? nil : $0 },
                        target: .release(tag: tag), web: CodeHostWebURL.parse(payload?.release?.htmlURL))
        case "WatchEvent":
            return make(.star, subject: nil, excerpt: nil, target: .repository(path: repositoryPath), web: repositoryURL)
        case "ForkEvent":
            guard let fork = payload?.forkee?.fullName else { return nil }
            return make(.fork, subject: fork, excerpt: nil, target: .repository(path: fork),
                        web: CodeHostWebURL.parse(payload?.forkee?.htmlURL))
        default:
            return nil
        }
    }

    /// A comment's start for the row (one line).
    private static func excerpt(_ body: String?) -> String? {
        let text = CodeComment.excerpt(body).replacingOccurrences(of: "\n", with: " ")
        guard !text.isEmpty else { return nil }
        return text.count > 200 ? String(text.prefix(200)) + "…" : text
    }

    // MARK: - Inbox

    /// `all=false` for Unread, `participating=true` for Participating.
    /// Polled like the Activity (`ETag`, `X-Poll-Interval`); a write
    /// (`+InboxWriting`) forgets the cached answers.
    func inbox(filter: CodeInboxFilter, viewer: CodeHostUser?, repositories: [CodeRepository]) async throws -> [CodeInboxItem] {
        var query = [("per_page", "50")]
        switch filter {
        case .unread:        query.append(("all", "false"))
        case .participating: query += [("all", "true"), ("participating", "true")]
        case .all:           query.append(("all", "true"))
        }
        let threads = try await client.getPolled([GitHubNotificationThread].self, from: try url("/notifications", query: query),
                                                 cache: pollingCache)
        return threads.compactMap { Self.map($0, webBase: Self.webBase(for: baseURL)) }
    }

    static func reason(_ raw: String?) -> CodeInboxReason {
        switch raw {
        case "review_requested"?:            return .reviewRequested
        case "ci_activity"?:                 return .ciFailed
        case "mention"?, "team_mention"?:    return .mention
        case "author"?:                      return .author
        case "subscribed"?:                  return .watching
        case "assign"?:                      return .assigned
        case "comment"?:                     return .comment
        case "state_change"?:                return .stateChange
        case "approval_requested"?:          return .approvalRequired
        default:                             return .other
        }
    }

    static func map(_ thread: GitHubNotificationThread, webBase: URL) -> CodeInboxItem? {
        guard let repositoryPath = thread.repository?.fullName, let subject = thread.subject else { return nil }
        let reason = Self.reason(thread.reason)
        let repositoryURL = CodeHostWebURL.parse(thread.repository?.htmlURL) ?? webBase.appendingPathComponent(repositoryPath)
        let lastPathComponent = subject.url.flatMap { URL(string: $0)?.lastPathComponent }
        let commentId = subject.latestCommentURL.flatMap { URL(string: $0)?.lastPathComponent }
        let kind: CodeInboxSubjectKind
        let target: CodeFeedTarget
        let web: URL?
        switch subject.type {
        case "PullRequest"?:
            guard let number = lastPathComponent.flatMap(Int.init) else { return nil }
            kind = .pullRequest
            target = .pullRequest(number: number, commentId: reason == .mention || reason == .comment ? commentId : nil,
                                  opensReview: reason == .reviewRequested)
            web = repositoryURL.appendingPathComponent("pull/\(number)")
        case "Issue"?:
            guard let number = lastPathComponent.flatMap(Int.init) else { return nil }
            kind = .issue
            target = .issue(number: number, commentId: reason == .mention || reason == .comment ? commentId : nil)
            web = repositoryURL.appendingPathComponent("issues/\(number)")
        case "Release"?:
            kind = .release
            target = .release(tag: nil, id: lastPathComponent)
            web = repositoryURL.appendingPathComponent("releases")
        case "CheckSuite"?, "WorkflowRun"?:
            kind = .run
            target = .run(runId: nil)
            web = repositoryURL.appendingPathComponent("actions")
        case "Commit"?:
            guard let sha = lastPathComponent else { return nil }
            kind = .commit
            target = .commit(sha: sha)
            web = repositoryURL.appendingPathComponent("commit/\(sha)")
        case "Discussion"?:
            kind = .discussion
            web = repositoryURL.appendingPathComponent("discussions")
            target = web.map(CodeFeedTarget.web) ?? .repository(path: repositoryPath)
        default:
            kind = .other
            target = .repository(path: repositoryPath)
            web = repositoryURL
        }
        // A failed check suite's title says so ("CI workflow run failed");
        // a passing one only "watching".
        let resolvedReason = reason == .ciFailed && !(subject.title ?? "").lowercased().contains("fail") ? .watching : reason
        return CodeInboxItem(id: thread.id, repositoryPath: repositoryPath, title: subject.title ?? "", reason: resolvedReason,
                             subjectKind: kind, isUnread: thread.unread ?? false, updatedAt: CodeHostDate.parse(thread.updatedAt),
                             target: target, webURL: web)
    }

    // MARK: - Push

    /// `compare/{before}...{head}` (oldest first, reversed); a new branch
    /// (no before, or all zeros) lists the head's last commits instead.
    func pushDetail(_ reference: CodePushReference, in repository: CodeRepository) async throws -> CodePushDetail {
        guard let head = reference.headSHA else { throw CodeHostError.notFound }
        let web = CodeHostWebURL.sanitized(repository.webURL)
        if let before = reference.beforeSHA, !before.isEmpty, !before.allSatisfy({ $0 == "0" }) {
            let (comparison, _) = try await client.get(GitHubPushComparison.self, from: try url(
                "/repos/\(repository.fullPath)/compare/\(CodeHostHTTPClient.segment(before))...\(CodeHostHTTPClient.segment(head))"
            ))
            let files = comparison.files ?? []
            return CodePushDetail(
                reference: reference,
                commits: Array(comparison.commits.reversed().prefix(CodeDiscoveryLimits.pushCommits)).map(Self.map),
                totalCommits: comparison.totalCommits ?? comparison.commits.count,
                changedFiles: comparison.files.map(\.count),
                additions: files.isEmpty ? nil : files.reduce(0) { $0 + ($1.additions ?? 0) },
                deletions: files.isEmpty ? nil : files.reduce(0) { $0 + ($1.deletions ?? 0) },
                compareURL: CodeHostWebURL.parse(comparison.htmlURL) ?? web?.appendingPathComponent("compare/\(before)...\(head)")
            )
        }
        let count = min(max(reference.commitCount ?? 1, 1), CodeDiscoveryLimits.pushCommits)
        let (commits, _) = try await client.get([GitHubCommit].self, from: try url("/repos/\(repository.fullPath)/commits", query: [
            ("sha", head), ("per_page", String(count))
        ]))
        return CodePushDetail(reference: reference, commits: commits.map(Self.map), totalCommits: reference.commitCount ?? commits.count,
                              compareURL: web?.appendingPathComponent("commits/\(head)"))
    }
}

// MARK: - Wire types

/// A received event, with what the feed reads beyond Today's
/// `GitHubEvent`: the repository, the fork, comment bodies, pushed commits.
struct GitHubFeedEvent: Decodable {
    struct Actor: Decodable {
        let login: String?
        let avatarURL: String?

        enum CodingKeys: String, CodingKey {
            case login
            case avatarURL = "avatar_url"
        }
    }
    struct Repo: Decodable { let name: String? }

    struct Payload: Decodable {
        struct PullRequest: Decodable {
            let number: Int?
            let title: String?
            let htmlURL: String?
            let merged: Bool?
            let mergedAt: String?

            enum CodingKeys: String, CodingKey {
                case number, title, merged
                case htmlURL = "html_url"
                case mergedAt = "merged_at"
            }
        }
        struct Issue: Decodable {
            struct PullRequestMarker: Decodable {}
            let number: Int?
            let title: String?
            let htmlURL: String?
            let pullRequest: PullRequestMarker?

            enum CodingKeys: String, CodingKey {
                case number, title
                case htmlURL = "html_url"
                case pullRequest = "pull_request"
            }
        }
        struct Comment: Decodable {
            let id: Int?
            let body: String?
            let htmlURL: String?

            enum CodingKeys: String, CodingKey {
                case id, body
                case htmlURL = "html_url"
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
        struct Forkee: Decodable {
            let fullName: String?
            let htmlURL: String?

            enum CodingKeys: String, CodingKey {
                case fullName = "full_name"
                case htmlURL = "html_url"
            }
        }
        struct Commit: Decodable {
            let sha: String?
            let message: String?
        }

        let action: String?
        let ref: String?
        let refType: String?
        let head: String?
        let before: String?
        let size: Int?
        let pushId: Int?
        let number: Int?
        let commits: [Commit]?
        let pullRequest: PullRequest?
        let issue: Issue?
        let comment: Comment?
        let release: Release?
        let forkee: Forkee?

        enum CodingKeys: String, CodingKey {
            case action, ref, head, before, size, number, commits, issue, comment, release, forkee
            case refType = "ref_type"
            case pushId = "push_id"
            case pullRequest = "pull_request"
        }
    }

    let id: String
    let type: String
    let actor: Actor?
    let repo: Repo?
    let payload: Payload?
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id, type, actor, repo, payload
        case createdAt = "created_at"
    }
}

struct GitHubNotificationThread: Decodable {
    struct Subject: Decodable {
        let title: String?
        let url: String?
        let latestCommentURL: String?
        let type: String?

        enum CodingKeys: String, CodingKey {
            case title, url, type
            case latestCommentURL = "latest_comment_url"
        }
    }
    struct Repository: Decodable {
        let fullName: String?
        let htmlURL: String?

        enum CodingKeys: String, CodingKey {
            case fullName = "full_name"
            case htmlURL = "html_url"
        }
    }

    let id: String
    let unread: Bool?
    let reason: String?
    let updatedAt: String?
    let subject: Subject?
    let repository: Repository?

    enum CodingKeys: String, CodingKey {
        case id, unread, reason, subject, repository
        case updatedAt = "updated_at"
    }
}

struct GitHubPushComparison: Decodable {
    struct File: Decodable {
        let additions: Int?
        let deletions: Int?
    }

    let commits: [GitHubCommit]
    let totalCommits: Int?
    let files: [File]?
    let htmlURL: String?

    enum CodingKeys: String, CodingKey {
        case commits, files
        case totalCommits = "total_commits"
        case htmlURL = "html_url"
    }
}
