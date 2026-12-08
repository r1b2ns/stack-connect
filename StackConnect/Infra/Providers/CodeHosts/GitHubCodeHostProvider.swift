import Foundation

/// GitHub REST v3 with a fine-grained personal access token (Bearer). Read
/// only: repository metadata, Actions workflow runs, pull requests, tags and
/// commits. GitHub Enterprise Server works with its `/api/v3` base URL.
struct GitHubCodeHostProvider: CodeHostProviding {

    static let defaultBaseURL = URL(string: "https://api.github.com")!

    let host: CodeHostKind = .github
    private let baseURL: URL
    private let client: CodeHostHTTPClient

    init(token: String, baseURL: URL = GitHubCodeHostProvider.defaultBaseURL, transport: CodeHostHTTPTransport = URLSessionCodeHostTransport()) {
        self.baseURL = baseURL
        self.client = CodeHostHTTPClient(
            host: .github,
            transport: transport,
            headers: [
                "Authorization": "Bearer \(token)",
                "Accept": "application/vnd.github+json",
                "X-GitHub-Api-Version": "2022-11-28"
            ]
        )
    }

    init(baseURL: URL, client: CodeHostHTTPClient) {
        self.baseURL = baseURL
        self.client = client
    }

    // MARK: - CodeHostProviding

    func currentUser() async throws -> CodeHostUser {
        let (user, _) = try await client.get(GitHubUser.self, from: try url("/user"))
        return CodeHostUser(login: user.login, displayName: user.name)
    }

    func repositories() async throws -> [CodeRepository] {
        let url = try url("/user/repos", query: [
            ("per_page", "100"),
            ("sort", "pushed"),
            ("affiliation", "owner,collaborator,organization_member")
        ])
        return try await client.getAllPages([GitHubRepository].self, from: url)
            .filter { $0.archived != true }
            .map(Self.map)
    }

    func latestPipelineRun(in repository: CodeRepository, branch: String?) async throws -> CodePipelineRun? {
        var query = [("per_page", "1")]
        if let branch = branch ?? repository.defaultBranch {
            query.append(("branch", branch))
        }
        let (runs, _) = try await client.get(GitHubWorkflowRuns.self, from: try url("/repos/\(repository.fullPath)/actions/runs", query: query))
        return runs.workflowRuns.first.map(Self.map)
    }

    func openPullRequests(in repository: CodeRepository) async throws -> [CodePullRequest] {
        let url = try url("/repos/\(repository.fullPath)/pulls", query: [("state", "open"), ("per_page", "100")])
        return try await client.getAllPages([GitHubPullRequest].self, from: url).map(Self.map)
    }

    /// One page of `per_page=100`: a `Link: rel="next"` (or a full page)
    /// makes it "100+".
    func openPullRequestCount(in repository: CodeRepository) async throws -> CodePullRequestCount {
        let url = try url("/repos/\(repository.fullPath)/pulls", query: [
            ("state", "open"),
            ("per_page", String(CodePullRequestCount.pageSize))
        ])
        let (page, response) = try await client.get([GitHubPullRequest].self, from: url)
        return .page(count: page.count, hasNextPage: CodeHostHTTPClient.nextPageURL(response) != nil)
    }

    func tags(in repository: CodeRepository) async throws -> [CodeTag] {
        let url = try url("/repos/\(repository.fullPath)/tags", query: [("per_page", "100")])
        var limited = client
        limited.maxPages = 3
        return try await limited.getAllPages([GitHubTag].self, from: url)
            .map { CodeTag(name: $0.name, commitSHA: $0.commit?.sha, date: nil) }
    }

    func commits(in repository: CodeRepository, since sinceTag: String?, until untilTag: String?) async throws -> [CodeCommit] {
        let head = untilTag ?? repository.defaultBranch ?? "HEAD"
        if let sinceTag {
            let path = "/repos/\(repository.fullPath)/compare/\(CodeHostHTTPClient.segment(sinceTag))...\(CodeHostHTTPClient.segment(head))"
            let (comparison, _) = try await client.get(GitHubComparison.self, from: try url(path, query: [("per_page", "100")]))
            // Compare lists oldest first.
            return comparison.commits.map(Self.map).reversed()
        }
        let (commits, _) = try await client.get([GitHubCommit].self, from: try url("/repos/\(repository.fullPath)/commits", query: [("sha", head), ("per_page", "30")]))
        return commits.map(Self.map)
    }

    // MARK: - URLs

    private func url(_ path: String, query: [(String, String)] = []) throws -> URL {
        guard let url = CodeHostHTTPClient.url(baseURL, path: path, query: query) else { throw CodeHostError.invalidResponse }
        return url
    }

    // MARK: - Mapping

    static func map(_ repository: GitHubRepository) -> CodeRepository {
        let visibility: CodeRepositoryVisibility
        switch repository.visibility {
        case "public"?:   visibility = .public
        case "internal"?: visibility = .internal
        case "private"?:  visibility = .private
        default:          visibility = repository.isPrivate == false ? .public : .private
        }
        return CodeRepository(
            host: .github,
            externalId: String(repository.id),
            fullPath: repository.fullName,
            name: repository.name,
            defaultBranch: repository.defaultBranch,
            webURL: CodeHostWebURL.parse(repository.htmlURL),
            visibility: visibility,
            lastActivityAt: CodeHostDate.parse(repository.pushedAt) ?? CodeHostDate.parse(repository.updatedAt),
            summary: repository.description
        )
    }

    static func map(_ run: GitHubWorkflowRun) -> CodePipelineRun {
        let state: CodePipelineState
        switch run.status {
        case "completed":           state = .completed
        case "in_progress":         state = .running
        default:                    state = .queued   // queued, requested, waiting, pending
        }
        let conclusion: CodePipelineConclusion?
        switch run.conclusion {
        case "success"?:                              conclusion = .succeeded
        case "failure"?, "timed_out"?, "startup_failure"?: conclusion = .failed
        case "cancelled"?:                            conclusion = .cancelled
        case "skipped"?, "stale"?:                    conclusion = .skipped
        case nil:                                     conclusion = nil
        default:                                      conclusion = .neutral   // neutral, action_required
        }
        return CodePipelineRun(
            id: String(run.id),
            name: run.name,
            branch: run.headBranch,
            commitSHA: run.headSHA,
            state: state,
            conclusion: state == .completed ? (conclusion ?? .neutral) : nil,
            rawStatus: run.conclusion ?? run.status,
            startedAt: CodeHostDate.parse(run.runStartedAt) ?? CodeHostDate.parse(run.createdAt),
            finishedAt: state == .completed ? CodeHostDate.parse(run.updatedAt) : nil,
            webURL: CodeHostWebURL.parse(run.htmlURL)
        )
    }

    static func map(_ pull: GitHubPullRequest) -> CodePullRequest {
        CodePullRequest(
            number: pull.number,
            title: pull.title,
            author: pull.user?.login,
            createdAt: CodeHostDate.parse(pull.createdAt),
            webURL: CodeHostWebURL.parse(pull.htmlURL),
            isDraft: pull.draft ?? false,
            sourceBranch: pull.head?.ref,
            targetBranch: pull.base?.ref
        )
    }

    static func map(_ commit: GitHubCommit) -> CodeCommit {
        CodeCommit(
            sha: commit.sha,
            title: commit.commit.message.firstLine,
            author: commit.commit.author?.name ?? commit.author?.login,
            date: CodeHostDate.parse(commit.commit.author?.date),
            webURL: CodeHostWebURL.parse(commit.htmlURL)
        )
    }
}

// MARK: - Wire types

struct GitHubUser: Decodable {
    let login: String
    let name: String?
}

struct GitHubRepository: Decodable {
    let id: Int
    let name: String
    let fullName: String
    let isPrivate: Bool?
    let visibility: String?
    let defaultBranch: String?
    let htmlURL: String?
    let pushedAt: String?
    let updatedAt: String?
    let description: String?
    let archived: Bool?

    enum CodingKeys: String, CodingKey {
        case id, name, visibility, description, archived
        case fullName = "full_name"
        case isPrivate = "private"
        case defaultBranch = "default_branch"
        case htmlURL = "html_url"
        case pushedAt = "pushed_at"
        case updatedAt = "updated_at"
    }
}

struct GitHubWorkflowRuns: Decodable {
    let workflowRuns: [GitHubWorkflowRun]

    enum CodingKeys: String, CodingKey {
        case workflowRuns = "workflow_runs"
    }
}

struct GitHubWorkflowRun: Decodable {
    let id: Int
    let name: String?
    let headBranch: String?
    let headSHA: String?
    let status: String
    let conclusion: String?
    let runStartedAt: String?
    let createdAt: String?
    let updatedAt: String?
    let htmlURL: String?

    enum CodingKeys: String, CodingKey {
        case id, name, status, conclusion
        case headBranch = "head_branch"
        case headSHA = "head_sha"
        case runStartedAt = "run_started_at"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case htmlURL = "html_url"
    }
}

struct GitHubPullRequest: Decodable {
    struct Ref: Decodable { let ref: String? }
    struct User: Decodable { let login: String? }

    let number: Int
    let title: String
    let user: User?
    let createdAt: String?
    let htmlURL: String?
    let draft: Bool?
    let head: Ref?
    let base: Ref?

    enum CodingKeys: String, CodingKey {
        case number, title, user, draft, head, base
        case createdAt = "created_at"
        case htmlURL = "html_url"
    }
}

struct GitHubTag: Decodable {
    struct Commit: Decodable { let sha: String? }
    let name: String
    let commit: Commit?
}

struct GitHubCommit: Decodable {
    struct Detail: Decodable {
        struct Person: Decodable {
            let name: String?
            let date: String?
        }
        let message: String
        let author: Person?
    }
    struct Account: Decodable { let login: String? }

    let sha: String
    let commit: Detail
    let author: Account?
    let htmlURL: String?

    enum CodingKeys: String, CodingKey {
        case sha, commit, author
        case htmlURL = "html_url"
    }
}

struct GitHubComparison: Decodable {
    let commits: [GitHubCommit]
}

// MARK: - Helpers

extension String {
    /// The first line of a commit message.
    var firstLine: String {
        split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? self
    }
}
