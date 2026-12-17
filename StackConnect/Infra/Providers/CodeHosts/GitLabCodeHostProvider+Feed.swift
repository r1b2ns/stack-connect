import Foundation

/// GitLab REST v4 feed (plan `code-repositories-and-feed.md`): Activity from
/// the events of a few projects (`/projects/:id/events`, one call per
/// project: GitLab has no "received events"), the inbox from the To-Do list
/// (`/todos`) and a push's commits (`/repository/compare`).
extension GitLabCodeHostProvider: CodeActivityFeedReading, CodeInboxReading, CodePushReading {

    // MARK: - Activity

    /// The events of the first `feedProjects` of `repositories` (the
    /// favorites / starred ones the caller picks), newest first. A project
    /// that fails is skipped; all failing throws the first error.
    func activityFeed(viewer: CodeHostUser, repositories: [CodeRepository]) async throws -> [CodeFeedEvent] {
        let projects = Array(repositories.filter { $0.host == .gitlab }.prefix(CodeDiscoveryLimits.feedProjects))
        guard !projects.isEmpty else { return [] }
        let results = await withTaskGroup(of: Result<[CodeFeedEvent], Error>.self) { group in
            for repository in projects {
                group.addTask {
                    do {
                        let (events, _) = try await self.client.get([GitLabFeedEvent].self, from: try self.url(
                            "/projects/\(repository.externalId)/events",
                            query: [("per_page", String(CodeDiscoveryLimits.eventsPerProject))]
                        ))
                        return .success(events.compactMap { Self.map($0, repository: repository) })
                    } catch {
                        return .failure(error)
                    }
                }
            }
            var results: [Result<[CodeFeedEvent], Error>] = []
            for await result in group { results.append(result) }
            return results
        }
        let events = results.compactMap { try? $0.get() }
        if events.isEmpty, case .failure(let error)? = results.first(where: { if case .failure = $0 { return true } else { return false } }) {
            throw error
        }
        return events.flatMap { $0 }.sorted { $0.date > $1.date }
    }

    static func map(_ event: GitLabFeedEvent, repository: CodeRepository) -> CodeFeedEvent? {
        guard let date = CodeHostDate.parse(event.createdAt) else { return nil }
        let web = CodeHostWebURL.sanitized(repository.webURL)
        let action = event.actionName ?? ""
        func make(_ kind: CodeFeedEventKind, subject: String?, excerpt: String?, target: CodeFeedTarget, url: URL?) -> CodeFeedEvent {
            CodeFeedEvent(id: "\(repository.externalId).\(event.id)", kind: kind, actor: event.author?.username ?? event.authorUsername,
                          actorAvatarURL: CodeHostWebURL.parse(event.author?.avatarURL), repositoryPath: repository.fullPath,
                          subject: subject, excerpt: excerpt, date: date, target: target, webURL: url)
        }
        if let push = event.pushData, action.hasPrefix("pushed") {
            guard push.action != "removed", let ref = push.ref else { return nil }
            if push.refType == "tag" {
                return make(.tagCreated, subject: ref, excerpt: nil, target: .release(tag: ref), url: web?.appendingPathComponent("-/tags/\(ref)"))
            }
            let reference = CodePushReference(branch: ref, beforeSHA: push.commitFrom, headSHA: push.commitTo, actor: event.author?.username,
                                              date: date, commitCount: push.commitCount)
            return make(push.action == "created" && push.commitFrom == nil ? .branchCreated : .push, subject: ref, excerpt: push.commitTitle,
                        target: .push(reference), url: web?.appendingPathComponent("-/commits/\(ref)"))
        }
        switch (action, event.targetType) {
        case ("opened", "MergeRequest"?), ("accepted", "MergeRequest"?), ("closed", "MergeRequest"?), ("approved", "MergeRequest"?):
            guard let iid = event.targetIid else { return nil }
            let kind: CodeFeedEventKind = action == "opened" ? .pullRequestOpened
                : action == "accepted" ? .pullRequestMerged
                : action == "approved" ? .pullRequestReview : .pullRequestClosed
            return make(kind, subject: "!\(iid)", excerpt: event.targetTitle, target: .pullRequest(number: iid),
                        url: web?.appendingPathComponent("-/merge_requests/\(iid)"))
        case ("opened", "Issue"?), ("closed", "Issue"?):
            guard let iid = event.targetIid else { return nil }
            return make(action == "opened" ? .issueOpened : .issueClosed, subject: "#\(iid)", excerpt: event.targetTitle,
                        target: .issue(number: iid), url: web?.appendingPathComponent("-/issues/\(iid)"))
        case ("commented on", _):
            guard let note = event.note, note.system != true, let iid = note.noteableIid else { return nil }
            let commentId = note.id.map(String.init)
            let excerpt = note.body.map { CodeComment.excerpt($0).replacingOccurrences(of: "\n", with: " ") }
            switch note.noteableType {
            case "MergeRequest"?:
                return make(.pullRequestComment, subject: "!\(iid)", excerpt: excerpt, target: .pullRequest(number: iid, commentId: commentId),
                            url: web?.appendingPathComponent("-/merge_requests/\(iid)"))
            case "Issue"?:
                return make(.issueComment, subject: "#\(iid)", excerpt: excerpt, target: .issue(number: iid, commentId: commentId),
                            url: web?.appendingPathComponent("-/issues/\(iid)"))
            default:
                return nil
            }
        default:
            return nil
        }
    }

    // MARK: - Inbox

    /// Unread is the pending To-Dos, Participating the pending ones whose
    /// reason involves the user, All pending and done.
    func inbox(filter: CodeInboxFilter, viewer: CodeHostUser?, repositories: [CodeRepository]) async throws -> [CodeInboxItem] {
        var query = [("per_page", "50")]
        if filter != .all { query.append(("state", "pending")) }
        let (todos, _) = try await client.get([GitLabTodo].self, from: try url("/todos", query: query))
        let items = todos.compactMap(Self.map)
        return filter == .participating ? items.filter(filter.matches) : items
    }

    static func reason(_ action: String?) -> CodeInboxReason {
        switch action {
        case "review_requested"?:                   return .reviewRequested
        case "build_failed"?:                       return .ciFailed
        case "mentioned"?, "directly_addressed"?:   return .mention
        case "assigned"?:                           return .assigned
        case "approval_required"?:                  return .approvalRequired
        case "unmergeable"?:                        return .stateChange
        case "review_submitted"?:                   return .comment
        default:                                    return .other
        }
    }

    static func map(_ todo: GitLabTodo) -> CodeInboxItem? {
        guard let repositoryPath = todo.project?.pathWithNamespace else { return nil }
        let reason = Self.reason(todo.actionName)
        let iid = todo.target?.iid
        let kind: CodeInboxSubjectKind
        let target: CodeFeedTarget
        switch todo.targetType {
        case "MergeRequest"?:
            guard let iid else { return nil }
            kind = .pullRequest
            target = reason == .ciFailed ? .run(runId: nil) : .pullRequest(number: iid, opensReview: reason == .reviewRequested)
        case "Issue"?:
            guard let iid else { return nil }
            kind = .issue
            target = .issue(number: iid)
        case "Commit"?:
            guard let sha = todo.target?.id else { return nil }
            kind = reason == .ciFailed ? .run : .commit
            target = reason == .ciFailed ? .run(runId: nil) : .commit(sha: sha)
        default:
            kind = .other
            target = CodeHostWebURL.parse(todo.targetURL).map(CodeFeedTarget.web) ?? .repository(path: repositoryPath)
        }
        return CodeInboxItem(id: String(todo.id), repositoryPath: repositoryPath, title: todo.target?.title ?? todo.body ?? "",
                             reason: reason, subjectKind: kind, isUnread: todo.state == "pending",
                             updatedAt: CodeHostDate.parse(todo.updatedAt) ?? CodeHostDate.parse(todo.createdAt),
                             target: target, webURL: CodeHostWebURL.parse(todo.targetURL))
    }

    // MARK: - Push

    /// `repository/compare?from=&to=`; a new branch (no `from`) lists the
    /// head's last commits instead.
    func pushDetail(_ reference: CodePushReference, in repository: CodeRepository) async throws -> CodePushDetail {
        guard let head = reference.headSHA else { throw CodeHostError.notFound }
        let base = "/projects/\(repository.externalId)/repository"
        let web = CodeHostWebURL.sanitized(repository.webURL)
        if let before = reference.beforeSHA, !before.isEmpty, !before.allSatisfy({ $0 == "0" }) {
            let (comparison, _) = try await client.get(GitLabPushComparison.self, from: try url("\(base)/compare", query: [
                ("from", before), ("to", head)
            ]))
            let commits = comparison.commits.map(Self.map).sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
            return CodePushDetail(reference: reference, commits: Array(commits.prefix(CodeDiscoveryLimits.pushCommits)),
                                  totalCommits: comparison.commits.count, changedFiles: comparison.diffs?.count,
                                  compareURL: CodeHostWebURL.parse(comparison.webURL)
                                    ?? web?.appendingPathComponent("-/compare/\(before)...\(head)"))
        }
        let count = min(max(reference.commitCount ?? 1, 1), CodeDiscoveryLimits.pushCommits)
        let (commits, _) = try await client.get([GitLabCommit].self, from: try url("\(base)/commits", query: [
            ("ref_name", head), ("per_page", String(count))
        ]))
        return CodePushDetail(reference: reference, commits: commits.map(Self.map), totalCommits: reference.commitCount ?? commits.count,
                              compareURL: web?.appendingPathComponent("-/commits/\(reference.branch)"))
    }
}

// MARK: - Wire types

/// A project event with what the feed reads beyond Today's `GitLabEvent`:
/// the push range, the note's body, the avatar.
struct GitLabFeedEvent: Decodable {
    struct Author: Decodable {
        let username: String?
        let avatarURL: String?

        enum CodingKeys: String, CodingKey {
            case username
            case avatarURL = "avatar_url"
        }
    }
    struct PushData: Decodable {
        let commitCount: Int?
        let action: String?
        let refType: String?
        let ref: String?
        let commitTitle: String?
        let commitFrom: String?
        let commitTo: String?

        enum CodingKeys: String, CodingKey {
            case action, ref
            case commitCount = "commit_count"
            case refType = "ref_type"
            case commitTitle = "commit_title"
            case commitFrom = "commit_from"
            case commitTo = "commit_to"
        }
    }
    struct Note: Decodable {
        let id: Int?
        let body: String?
        let noteableType: String?
        let noteableIid: Int?
        let system: Bool?

        enum CodingKeys: String, CodingKey {
            case id, body, system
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

struct GitLabTodo: Decodable {
    struct Project: Decodable {
        let pathWithNamespace: String?

        enum CodingKeys: String, CodingKey {
            case pathWithNamespace = "path_with_namespace"
        }
    }
    struct Target: Decodable {
        /// A number for issues and merge requests, the SHA for a commit.
        let id: String?
        let iid: Int?
        let title: String?

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if let text = try? container.decodeIfPresent(String.self, forKey: .id) {
                id = text
            } else {
                id = (try? container.decodeIfPresent(Int.self, forKey: .id)).map { String($0) }
            }
            iid = try? container.decodeIfPresent(Int.self, forKey: .iid)
            title = try? container.decodeIfPresent(String.self, forKey: .title)
        }

        enum CodingKeys: String, CodingKey {
            case id, iid, title
        }
    }

    let id: Int
    let actionName: String?
    let targetType: String?
    let target: Target?
    let targetURL: String?
    let body: String?
    /// "pending" or "done".
    let state: String?
    let project: Project?
    let createdAt: String?
    let updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case id, target, body, state, project
        case actionName = "action_name"
        case targetType = "target_type"
        case targetURL = "target_url"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

struct GitLabPushComparison: Decodable {
    struct Diff: Decodable {
        let newPath: String?

        enum CodingKeys: String, CodingKey {
            case newPath = "new_path"
        }
    }

    let commits: [GitLabCommit]
    let diffs: [Diff]?
    let webURL: String?

    enum CodingKeys: String, CodingKey {
        case commits, diffs
        case webURL = "web_url"
    }
}
