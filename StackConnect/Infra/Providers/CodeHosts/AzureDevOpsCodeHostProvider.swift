import Foundation

/// Azure DevOps REST 7.1 with a personal access token (Basic auth, empty user
/// name), in one organization (`https://dev.azure.com/{organization}`). Read
/// only: Git repositories of every project, builds, pull requests, tags and
/// commits. A repository's path is "organization/project/repository".
struct AzureDevOpsCodeHostProvider: CodeHostProviding {

    static let apiVersion = "7.1"

    let host: CodeHostKind = .azureDevOps
    let organization: String
    /// `https://dev.azure.com/{organization}`.
    private let organizationURL: URL
    private let client: CodeHostHTTPClient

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
            return CodeHostUser(login: organization, displayName: nil)
        } catch CodeHostError.notFound {
            throw CodeHostError.organizationNotFound
        }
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
        var query = [
            ("repositoryId", repository.externalId),
            ("repositoryType", "TfsGit"),
            ("$top", "1"),
            ("queryOrder", "queueTimeDescending"),
            ("api-version", Self.apiVersion)
        ]
        if let branch = branch ?? repository.defaultBranch {
            query.append(("branchName", "refs/heads/\(branch)"))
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

    // MARK: - URLs

    /// `/{project}`, read from the repository's path
    /// ("organization/project/repository").
    private func projectPath(_ repository: CodeRepository) -> String {
        let components = repository.fullPath.split(separator: "/", omittingEmptySubsequences: false)
        let project = components.count >= 3 ? String(components[1]) : repository.namespace
        return "/" + CodeHostHTTPClient.segment(project)
    }

    private func url(_ path: String, query: [(String, String)] = []) throws -> URL {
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
            webURL: CodeHostWebURL.parse(build.links?.web?.href)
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
            targetBranch: pull.targetRefName?.removingPrefix("refs/heads/")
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
    struct Definition: Decodable { let name: String? }
    struct Links: Decodable {
        struct Link: Decodable { let href: String? }
        let web: Link?
    }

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

    enum CodingKeys: String, CodingKey {
        case id, buildNumber, status, result, queueTime, startTime, finishTime, sourceBranch, sourceVersion, definition
        case links = "_links"
    }
}

struct AzurePullRequest: Decodable {
    struct Identity: Decodable { let displayName: String? }

    let pullRequestId: Int
    let title: String
    let createdBy: Identity?
    let creationDate: String?
    let isDraft: Bool?
    let sourceRefName: String?
    let targetRefName: String?
}

struct AzureRef: Decodable {
    let name: String
    let objectId: String?
    let peeledObjectId: String?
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
