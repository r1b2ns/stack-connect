import Foundation

/// GitHub REST v3 issues (plan `code-repositories-and-feed.md`): the list
/// (`/repos/{r}/issues`, pull requests filtered out), one issue with its
/// sub-issues (`/issues/{n}`, `/issues/{n}/sub_issues`) and its comments
/// (`/issues/{n}/comments`).
extension GitHubCodeHostProvider: CodeIssueReading {

    /// `state`, `assignee` / `creator` = the viewer's login, newest update
    /// first, `page` as the cursor. A page may hold fewer than 30 issues:
    /// GitHub counts the pull requests it leaves out.
    func issues(in repository: CodeRepository, filter: CodeIssueFilter, viewer: CodeHostUser?, cursor: String?) async throws -> CodePage<CodeIssue> {
        let page = Self.page(cursor)
        var query = [
            ("state", filter.state == .closed ? "closed" : "open"),
            ("sort", "updated"),
            ("direction", "desc"),
            ("per_page", String(CodeDiscoveryLimits.pageSize)),
            ("page", String(page))
        ]
        switch filter {
        case .assignedToMe:
            guard let login = viewer?.login else { return .empty }
            query.append(("assignee", login))
        case .mine:
            guard let login = viewer?.login else { return .empty }
            query.append(("creator", login))
        case .open, .closed, .active, .new, .resolved:
            // Azure DevOps chips: GitHub and GitLab only list by state.
            break
        }
        let (issues, response) = try await client.get([GitHubIssue].self, from: try url("/repos/\(repository.fullPath)/issues", query: query))
        let hasNext = CodeHostHTTPClient.nextPageURL(response) != nil
        return CodePage(items: issues.filter { $0.pullRequest == nil }.map(Self.map), nextCursor: hasNext ? String(page + 1) : nil)
    }

    /// The issue, and its sub-issues when it has some (best effort).
    func issueDetail(number: Int, in repository: CodeRepository) async throws -> CodeIssue {
        let path = "/repos/\(repository.fullPath)/issues/\(number)"
        let (issue, _) = try await client.get(GitHubIssue.self, from: try url(path))
        guard issue.pullRequest == nil else { throw CodeHostError.notFound }
        var mapped = Self.map(issue)
        if (issue.subIssuesSummary?.total ?? 0) > 0,
           let (subIssues, _) = try? await client.get([GitHubIssue].self, from: try url("\(path)/sub_issues", query: [("per_page", "50")])) {
            mapped.subIssues = subIssues.map { sub in
                CodeIssueReference(number: sub.number, title: sub.title, state: sub.state == "closed" ? .closed : .open,
                                   webURL: CodeHostWebURL.parse(sub.htmlURL))
            }
        }
        return mapped
    }

    func issueComments(number: Int, in repository: CodeRepository) async throws -> [CodeIssueComment] {
        var limited = client
        limited.maxPages = 3
        let comments = try await limited.getAllPages([GitHubIssueComment].self, from: try url(
            "/repos/\(repository.fullPath)/issues/\(number)/comments", query: [("per_page", "100")]
        ))
        return comments.map { comment in
            CodeIssueComment(id: String(comment.id), author: comment.user?.login, body: comment.body ?? "",
                             createdAt: CodeHostDate.parse(comment.createdAt), webURL: CodeHostWebURL.parse(comment.htmlURL))
        }
    }

    static func map(_ issue: GitHubIssue) -> CodeIssue {
        let closeReason: CodeIssueCloseReason?
        switch issue.stateReason {
        case "completed"?:   closeReason = .completed
        case "not_planned"?: closeReason = .notPlanned
        case "duplicate"?:   closeReason = .duplicate
        default:             closeReason = nil
        }
        let summary = issue.subIssuesSummary.flatMap { summary -> CodeTaskProgress? in
            guard let total = summary.total, total > 0 else { return nil }
            return CodeTaskProgress(completed: summary.completed ?? 0, total: total)
        }
        return CodeIssue(
            number: issue.number,
            title: issue.title,
            state: issue.state == "closed" ? .closed : .open,
            closeReason: closeReason,
            author: issue.user?.login,
            labels: (issue.labels ?? []).compactMap { label in label.name.map { CodeLabel(name: $0, colorHex: label.color) } },
            assignees: (issue.assignees ?? []).compactMap(\.login),
            createdAt: CodeHostDate.parse(issue.createdAt),
            updatedAt: CodeHostDate.parse(issue.updatedAt),
            closedAt: CodeHostDate.parse(issue.closedAt),
            commentCount: issue.comments,
            body: issue.body,
            subIssueProgress: summary,
            webURL: CodeHostWebURL.parse(issue.htmlURL)
        )
    }
}

// MARK: - Wire types

struct GitHubIssue: Decodable {
    struct User: Decodable { let login: String? }
    struct Label: Decodable {
        let name: String?
        let color: String?
    }
    /// Present (an object) when the issue is a pull request.
    struct PullRequestMarker: Decodable {}
    struct SubIssuesSummary: Decodable {
        let total: Int?
        let completed: Int?
    }

    let number: Int
    let title: String
    /// "open" or "closed".
    let state: String
    let stateReason: String?
    let user: User?
    let labels: [Label]?
    let assignees: [User]?
    let comments: Int?
    let body: String?
    let createdAt: String?
    let updatedAt: String?
    let closedAt: String?
    let htmlURL: String?
    let pullRequest: PullRequestMarker?
    let subIssuesSummary: SubIssuesSummary?

    enum CodingKeys: String, CodingKey {
        case number, title, state, user, labels, assignees, comments, body
        case stateReason = "state_reason"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case closedAt = "closed_at"
        case htmlURL = "html_url"
        case pullRequest = "pull_request"
        case subIssuesSummary = "sub_issues_summary"
    }
}
