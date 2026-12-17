import Foundation

/// Azure DevOps REST 7.1 feed (plan `code-repositories-and-feed.md`): no
/// Activity feed. The inbox is **Pending**, built from what waits for the
/// viewer in the projects of the account's repositories: pull requests
/// waiting for their vote, their own active pull requests, work items
/// assigned to them, their failed builds of the last week. There is no read
/// state: an item leaves when the viewer acts. A push's commits come from
/// `git/repositories/{id}/pushes/{pushId}`.
extension AzureDevOpsCodeHostProvider: CodeInboxReading, CodePushReading {

    /// Failed builds younger than this are pending.
    static let pendingBuildWindow: TimeInterval = 7 * 24 * 3600

    // MARK: - Inbox

    /// Each project of `repositories` (the first `pendingProjects`) is read
    /// four ways, best effort; throws only when every call failed. `viewer`'s
    /// identity id is read when missing.
    func inbox(filter: CodeInboxFilter, viewer: CodeHostUser?, repositories: [CodeRepository]) async throws -> [CodeInboxItem] {
        var projects: [String: CodeRepository] = [:]
        var order: [String] = []
        for repository in repositories where repository.host == .azureDevOps {
            let key = projectPath(repository).lowercased()
            if projects[key] == nil {
                projects[key] = repository
                order.append(key)
            }
        }
        let picked = order.prefix(CodeDiscoveryLimits.pendingProjects).compactMap { projects[$0] }
        guard !picked.isEmpty else { return [] }
        let viewerId: String?
        if let id = viewer?.id {
            viewerId = id
        } else {
            viewerId = await authenticatedUserId()
        }

        let results = await withTaskGroup(of: Result<[CodeInboxItem], Error>.self) { group in
            for repository in picked {
                if let viewerId {
                    group.addTask { await Self.capture { try await self.pendingReviews(in: repository, viewerId: viewerId) } }
                    group.addTask { await Self.capture { try await self.ownPullRequests(in: repository, viewerId: viewerId) } }
                    group.addTask { await Self.capture { try await self.failedBuilds(in: repository, viewerId: viewerId) } }
                }
                group.addTask { await Self.capture { try await self.assignedWorkItems(in: repository) } }
            }
            var results: [Result<[CodeInboxItem], Error>] = []
            for await result in group { results.append(result) }
            return results
        }
        let successes = results.compactMap { try? $0.get() }
        if successes.isEmpty, let failure = results.lazy.compactMap({ result -> Error? in
            if case .failure(let error) = result { return error }
            return nil
        }).first {
            throw failure
        }
        return successes.flatMap { $0 }
            .filter(filter.matches)
            .sorted { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }
    }

    private static func capture(_ work: @Sendable () async throws -> [CodeInboxItem]) async -> Result<[CodeInboxItem], Error> {
        do {
            return .success(try await work())
        } catch {
            return .failure(error)
        }
    }

    /// "organization/project": where a project-wide item (a work item) lives.
    static func projectFullPath(of repository: CodeRepository) -> String {
        repository.fullPath.split(separator: "/").prefix(2).joined(separator: "/")
    }

    private func pullRequests(in repository: CodeRepository, criteria: (String, String)) async throws -> [AzurePendingPullRequest] {
        let (data, response) = try await client.get(try url(projectPath(repository) + "/_apis/git/pullrequests", query: [
            criteria, ("searchCriteria.status", "active"), ("$top", "50"), ("api-version", Self.apiVersion)
        ]))
        try Self.requireJSON(data, response: response)
        return try CodeHostHTTPClient.decode(AzureList<CodeHostLossy<AzurePendingPullRequest>>.self, from: data).value.compactMap(\.value)
    }

    /// Active pull requests where the viewer is a reviewer who hasn't voted.
    func pendingReviews(in repository: CodeRepository, viewerId: String) async throws -> [CodeInboxItem] {
        try await pullRequests(in: repository, criteria: ("searchCriteria.reviewerId", viewerId))
            .filter { pull in
                pull.isDraft != true && (pull.reviewers ?? []).contains { $0.id?.caseInsensitiveCompare(viewerId) == .orderedSame && ($0.vote ?? 0) == 0 }
            }
            .map { Self.inboxItem($0, reason: .reviewRequested, repository: repository) }
    }

    /// The viewer's own active pull requests.
    func ownPullRequests(in repository: CodeRepository, viewerId: String) async throws -> [CodeInboxItem] {
        try await pullRequests(in: repository, criteria: ("searchCriteria.creatorId", viewerId))
            .map { Self.inboxItem($0, reason: .author, repository: repository) }
    }

    static func inboxItem(_ pull: AzurePendingPullRequest, reason: CodeInboxReason, repository: CodeRepository) -> CodeInboxItem {
        let project = projectFullPath(of: repository)
        let path = pull.repository?.name.map { "\(project)/\($0)" } ?? repository.fullPath
        let web = CodeHostWebURL.sanitized(repository.webURL).flatMap { base -> URL? in
            guard let name = pull.repository?.name, let range = base.absoluteString.range(of: "/_git/") else {
                return base.appendingPathComponent("pullrequest/\(pull.pullRequestId)")
            }
            let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
            return URL(string: String(base.absoluteString[..<range.lowerBound]) + "/_git/\(encoded)/pullrequest/\(pull.pullRequestId)")
        }
        return CodeInboxItem(id: "pr.\(pull.pullRequestId).\(reason.rawValue)", repositoryPath: path, title: pull.title, reason: reason,
                             subjectKind: .pullRequest, isUnread: true, updatedAt: CodeHostDate.parse(pull.creationDate),
                             target: .pullRequest(number: pull.pullRequestId, opensReview: reason == .reviewRequested),
                             webURL: web, canMarkRead: false)
    }

    /// Open work items assigned to the viewer in the project.
    func assignedWorkItems(in repository: CodeRepository) async throws -> [CodeInboxItem] {
        let ids = try await workItemIds(Self.workItemQuery(.assignedToMe), project: projectPath(repository))
        let items = try await workItems(ids: Array(ids.prefix(50)), project: projectPath(repository))
        let project = Self.projectFullPath(of: repository)
        return items.map { item in
            CodeInboxItem(id: "workitem.\(item.id)", repositoryPath: project, title: item.fields.title ?? "", reason: .assigned,
                          subjectKind: .issue, isUnread: true, updatedAt: CodeHostDate.parse(item.fields.changedDate),
                          target: .issue(number: item.id), webURL: Self.workItemWebURL(item.id, repository: repository),
                          canMarkRead: false)
        }
    }

    /// The viewer's failed builds of the last `pendingBuildWindow`.
    func failedBuilds(in repository: CodeRepository, viewerId: String) async throws -> [CodeInboxItem] {
        let since = GitHubCodeHostProvider.isoDate(Date().addingTimeInterval(-Self.pendingBuildWindow))
        let (data, response) = try await client.get(try url(projectPath(repository) + "/_apis/build/builds", query: [
            ("requestedFor", viewerId), ("resultFilter", "failed"), ("minTime", since),
            ("queryOrder", "finishTimeDescending"), ("$top", "20"), ("api-version", Self.apiVersion)
        ]))
        try Self.requireJSON(data, response: response)
        let builds = try CodeHostHTTPClient.decode(AzureList<CodeHostLossy<AzurePendingBuild>>.self, from: data).value.compactMap(\.value)
        let project = Self.projectFullPath(of: repository)
        return builds.map { build in
            let path = build.repository?.name.map { "\(project)/\($0)" } ?? project
            let title = [build.definition?.name, build.buildNumber.map { "#\($0)" }].compactMap { $0 }.joined(separator: " ")
            return CodeInboxItem(id: "build.\(build.id)", repositoryPath: path, title: title, reason: .ciFailed, subjectKind: .run,
                                 isUnread: true, updatedAt: CodeHostDate.parse(build.finishTime),
                                 target: .run(runId: String(build.id)), webURL: CodeHostWebURL.parse(build.links?.web?.href),
                                 canMarkRead: false)
        }
    }

    // MARK: - Push

    /// The push by id with up to `pushCommits` commits (`includeCommits`).
    func pushDetail(_ reference: CodePushReference, in repository: CodeRepository) async throws -> CodePushDetail {
        guard let pushId = reference.pushId else { throw CodeHostError.notFound }
        let (data, response) = try await client.get(try url(repositoryPath(repository) + "/pushes/\(CodeHostHTTPClient.segment(pushId))", query: [
            ("includeCommits", String(CodeDiscoveryLimits.pushCommits)), ("includeRefUpdates", "true"), ("api-version", Self.apiVersion)
        ]))
        try Self.requireJSON(data, response: response)
        let push = try CodeHostHTTPClient.decode(AzurePushDetail.self, from: data)
        let web = CodeHostWebURL.sanitized(repository.webURL)
        let commits = (push.commits ?? []).map { commit in
            CodeCommit(sha: commit.commitId, title: commit.comment?.firstLine ?? "", author: commit.author?.name,
                       date: CodeHostDate.parse(commit.author?.date), webURL: web?.appendingPathComponent("commit/\(commit.commitId)"))
        }
        var resolved = reference
        if let update = push.refUpdates?.first(where: { $0.name?.hasPrefix("refs/heads/") == true }) ?? push.refUpdates?.first {
            resolved.branch = update.name?.removingPrefix("refs/heads/") ?? reference.branch
            resolved.beforeSHA = update.oldObjectId ?? reference.beforeSHA
            resolved.headSHA = update.newObjectId ?? reference.headSHA
        }
        resolved.actor = push.pushedBy?.displayName ?? reference.actor
        resolved.date = CodeHostDate.parse(push.date) ?? reference.date
        return CodePushDetail(reference: resolved, commits: commits, totalCommits: commits.count,
                              compareURL: web.flatMap { URL(string: "\($0.absoluteString)/pushes/\(pushId)") })
    }
}

// MARK: - Wire types

struct AzurePendingPullRequest: Decodable {
    struct Reviewer: Decodable {
        let id: String?
        let vote: Int?
    }
    struct Repository: Decodable { let name: String? }

    let pullRequestId: Int
    let title: String
    let creationDate: String?
    let isDraft: Bool?
    let reviewers: [Reviewer]?
    let repository: Repository?
}

struct AzurePendingBuild: Decodable {
    struct Definition: Decodable { let name: String? }
    struct Repository: Decodable { let name: String? }
    struct Links: Decodable {
        struct Link: Decodable { let href: String? }
        let web: Link?
    }

    let id: Int
    let buildNumber: String?
    let finishTime: String?
    let definition: Definition?
    let repository: Repository?
    let links: Links?

    enum CodingKeys: String, CodingKey {
        case id, buildNumber, finishTime, definition, repository
        case links = "_links"
    }
}

struct AzurePushDetail: Decodable {
    struct Identity: Decodable { let displayName: String? }
    struct RefUpdate: Decodable {
        let name: String?
        let oldObjectId: String?
        let newObjectId: String?
    }
    struct Commit: Decodable {
        struct Person: Decodable {
            let name: String?
            let date: String?
        }
        let commitId: String
        let comment: String?
        let author: Person?
    }

    let pushId: Int?
    let date: String?
    let pushedBy: Identity?
    let refUpdates: [RefUpdate]?
    let commits: [Commit]?
}
