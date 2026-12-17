import Foundation

/// GitLab REST v4 issues (plan `code-repositories-and-feed.md`): the list
/// (`/projects/:id/issues`, labels with their colors), one issue
/// (`/issues/:iid`) and its notes (`/issues/:iid/notes`, system notes left
/// out). Child tasks live in the GraphQL work items API: not read
/// (`subIssues` stays empty).
extension GitLabCodeHostProvider: CodeIssueReading {

    func issues(in repository: CodeRepository, filter: CodeIssueFilter, viewer: CodeHostUser?, cursor: String?) async throws -> CodePage<CodeIssue> {
        let page = GitHubCodeHostProvider.page(cursor)
        var query = [
            ("state", filter.state == .closed ? "closed" : "opened"),
            ("order_by", "updated_at"),
            ("sort", "desc"),
            ("with_labels_details", "true"),
            ("per_page", String(CodeDiscoveryLimits.pageSize)),
            ("page", String(page))
        ]
        switch filter {
        case .assignedToMe:
            guard let login = viewer?.login else { return .empty }
            query.append(("assignee_username", login))
        case .mine:
            guard let login = viewer?.login else { return .empty }
            query.append(("author_username", login))
        case .open, .closed, .active, .new, .resolved:
            // Azure DevOps chips: GitHub and GitLab only list by state.
            break
        }
        let (issues, response) = try await client.get([GitLabIssue].self, from: try url("/projects/\(repository.externalId)/issues", query: query))
        return CodePage(items: issues.map(Self.map), nextCursor: Self.hasNextPage(response) ? String(page + 1) : nil)
    }

    func issueDetail(number: Int, in repository: CodeRepository) async throws -> CodeIssue {
        let (issue, _) = try await client.get(GitLabIssue.self, from: try url("/projects/\(repository.externalId)/issues/\(number)"))
        return Self.map(issue)
    }

    func issueComments(number: Int, in repository: CodeRepository) async throws -> [CodeIssueComment] {
        var limited = client
        limited.maxPages = 3
        let notes = try await Self.allPages([GitLabNote].self, from: try url(
            "/projects/\(repository.externalId)/issues/\(number)/notes",
            query: [("sort", "asc"), ("order_by", "created_at"), ("per_page", "100")]
        ), client: limited)
        let web = CodeHostWebURL.sanitized(repository.webURL)
        return notes.filter { $0.system != true }.map { note in
            CodeIssueComment(id: String(note.id), author: note.author?.username, body: note.body ?? "",
                             createdAt: CodeHostDate.parse(note.createdAt),
                             webURL: web?.appendingPathComponent("-/issues/\(number)").appendingFragment("note_\(note.id)"))
        }
    }

    static func map(_ issue: GitLabIssue) -> CodeIssue {
        let progress = issue.taskCompletionStatus.flatMap { status -> CodeTaskProgress? in
            guard let count = status.count, count > 0 else { return nil }
            return CodeTaskProgress(completed: status.completedCount ?? 0, total: count)
        }
        return CodeIssue(
            number: issue.iid,
            title: issue.title,
            state: issue.state == "closed" ? .closed : .open,
            author: issue.author?.username,
            labels: (issue.labels ?? []).map { CodeLabel(name: $0.name, colorHex: $0.color) },
            assignees: (issue.assignees ?? []).compactMap(\.username),
            createdAt: CodeHostDate.parse(issue.createdAt),
            updatedAt: CodeHostDate.parse(issue.updatedAt),
            closedAt: CodeHostDate.parse(issue.closedAt),
            commentCount: issue.userNotesCount,
            body: issue.description,
            hostTaskProgress: progress,
            webURL: CodeHostWebURL.parse(issue.webURL)
        )
    }
}

private extension URL {
    /// The URL with `#fragment`.
    func appendingFragment(_ fragment: String) -> URL {
        guard var components = URLComponents(url: self, resolvingAgainstBaseURL: false) else { return self }
        components.fragment = fragment
        return components.url ?? self
    }
}

// MARK: - Wire types

struct GitLabIssue: Decodable {
    struct User: Decodable { let username: String? }
    /// With `with_labels_details=true` a label is an object; without, a
    /// plain name (read either way).
    struct Label: Decodable {
        let name: String
        let color: String?

        init(from decoder: Decoder) throws {
            if let name = try? decoder.singleValueContainer().decode(String.self) {
                self.name = name
                self.color = nil
                return
            }
            let container = try decoder.container(keyedBy: CodingKeys.self)
            name = try container.decode(String.self, forKey: .name)
            color = try container.decodeIfPresent(String.self, forKey: .color)
        }

        enum CodingKeys: String, CodingKey {
            case name, color
        }
    }
    struct TaskCompletion: Decodable {
        let count: Int?
        let completedCount: Int?

        enum CodingKeys: String, CodingKey {
            case count
            case completedCount = "completed_count"
        }
    }

    let iid: Int
    let title: String
    /// "opened" or "closed".
    let state: String
    let author: User?
    let assignees: [User]?
    let labels: [Label]?
    let description: String?
    let userNotesCount: Int?
    let taskCompletionStatus: TaskCompletion?
    let webURL: String?
    let createdAt: String?
    let updatedAt: String?
    let closedAt: String?

    enum CodingKeys: String, CodingKey {
        case iid, title, state, author, assignees, labels, description
        case userNotesCount = "user_notes_count"
        case taskCompletionStatus = "task_completion_status"
        case webURL = "web_url"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case closedAt = "closed_at"
    }
}
