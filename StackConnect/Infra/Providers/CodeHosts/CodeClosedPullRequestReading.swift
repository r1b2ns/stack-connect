import Foundation

/// The pull / merge requests merged or closed lately: the pull request
/// list's Closed chip (prototype `PullRequests.dc.html`). One page, newest
/// first, with `closure` and `closedAt` set. A separate capability so
/// `CodeHostProviding` (and its mocks) stays as it was.
protocol CodeClosedPullRequestReading: Sendable {
    func recentlyClosedPullRequests(in repository: CodeRepository) async throws -> [CodePullRequest]
}

enum CodeClosedPullRequestLimits {
    /// One page of this many.
    static let pageSize = 30
}

// MARK: - GitHub

/// `GET /repos/{owner}/{repo}/pulls?state=closed&sort=updated`: merged when
/// `merged_at` is set.
extension GitHubCodeHostProvider: CodeClosedPullRequestReading {

    func recentlyClosedPullRequests(in repository: CodeRepository) async throws -> [CodePullRequest] {
        let url = try url("/repos/\(repository.fullPath)/pulls", query: [
            ("state", "closed"),
            ("sort", "updated"),
            ("direction", "desc"),
            ("per_page", String(CodeClosedPullRequestLimits.pageSize))
        ])
        let (pulls, _) = try await client.get([GitHubPullRequest].self, from: url)
        return pulls.map(Self.mapClosed)
    }

    static func mapClosed(_ pull: GitHubPullRequest) -> CodePullRequest {
        var mapped = map(pull)
        mapped.closure = pull.mergedAt == nil ? .closed : .merged
        mapped.closedAt = CodeHostDate.parse(pull.mergedAt ?? pull.closedAt)
        mapped.requestedReviewers = []
        return mapped
    }
}

// MARK: - GitLab

/// `GET /projects/:id/merge_requests?state=all&order_by=updated_at`, keeping
/// the merged and closed ones (GitLab can't ask for both states at once).
extension GitLabCodeHostProvider: CodeClosedPullRequestReading {

    func recentlyClosedPullRequests(in repository: CodeRepository) async throws -> [CodePullRequest] {
        let url = try url("/projects/\(repository.externalId)/merge_requests", query: [
            ("state", "all"),
            ("order_by", "updated_at"),
            ("sort", "desc"),
            ("per_page", String(CodeClosedPullRequestLimits.pageSize))
        ])
        let (requests, _) = try await client.get([GitLabMergeRequest].self, from: url)
        return requests.compactMap(Self.mapClosed)
    }

    /// `nil` for an open (or locked) merge request.
    static func mapClosed(_ request: GitLabMergeRequest) -> CodePullRequest? {
        let closure: CodePullRequestClosure
        switch request.state {
        case "merged": closure = .merged
        case "closed": closure = .closed
        default:       return nil
        }
        var mapped = map(request)
        mapped.closure = closure
        mapped.closedAt = CodeHostDate.parse(closure == .merged ? request.mergedAt : request.closedAt)
        mapped.requestedReviewers = []
        return mapped
    }
}

// MARK: - Azure DevOps

/// `GET …/pullrequests?searchCriteria.status=completed` and `=abandoned`
/// side by side, newest close first.
extension AzureDevOpsCodeHostProvider: CodeClosedPullRequestReading {

    func recentlyClosedPullRequests(in repository: CodeRepository) async throws -> [CodePullRequest] {
        async let completed = closedPullRequests(status: "completed", in: repository)
        async let abandoned = closedPullRequests(status: "abandoned", in: repository)
        let all = try await completed + abandoned
        let sorted = all.sorted { ($0.closedAt ?? .distantPast) > ($1.closedAt ?? .distantPast) }
        return Array(sorted.prefix(CodeClosedPullRequestLimits.pageSize))
    }

    private func closedPullRequests(status: String, in repository: CodeRepository) async throws -> [CodePullRequest] {
        let path = projectPath(repository) + "/_apis/git/repositories/\(repository.externalId)/pullrequests"
        let (list, _) = try await client.get(AzureList<AzurePullRequest>.self, from: try url(path, query: [
            ("searchCriteria.status", status),
            ("$top", String(CodeClosedPullRequestLimits.pageSize)),
            ("api-version", Self.apiVersion)
        ]))
        return list.value.map { Self.mapClosed($0, repositoryURL: repository.webURL) }
    }

    static func mapClosed(_ pull: AzurePullRequest, repositoryURL: URL?) -> CodePullRequest {
        var mapped = map(pull, repositoryURL: repositoryURL)
        mapped.closure = pull.status == "completed" ? .merged : .closed
        mapped.closedAt = CodeHostDate.parse(pull.closedDate)
        mapped.requestedReviewers = []
        return mapped
    }
}
