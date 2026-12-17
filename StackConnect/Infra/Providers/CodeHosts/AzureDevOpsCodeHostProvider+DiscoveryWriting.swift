import Foundation

/// Azure DevOps REST 7.1 discovery writes (plan `code-repositories-and-feed.md`,
/// phase 4): only forks. A fork stays inside the organization, in one of its
/// projects (`GET _apis/projects`): `POST {project}/_apis/git/repositories`
/// with `parentRepository`. Azure DevOps has no stars and no watching
/// (`CodeHostKind.supports(.star)` / `.watch` are `false`, so the home never
/// asks): `setStarred` / `setWatching` refuse with `.actionRejected`.
///
/// A fork takes "Code: Read, write & manage"; a token without it gets 401 / 403,
/// read as `.missingScope`.
extension AzureDevOpsCodeHostProvider: CodeRepositoryDiscoveryWriting {

    func setStarred(_ starred: Bool, repository: CodeRepository) async throws {
        throw CodeHostError.actionRejected
    }

    func setWatching(_ watching: Bool, repository: CodeRepository) async throws {
        throw CodeHostError.actionRejected
    }

    /// The organization's projects, by name; the repository's own project
    /// marked (a fork there needs another name).
    func forkDestinations(for repository: CodeRepository) async throws -> [CodeForkDestination] {
        let (data, response) = try await client.get(try url("/_apis/projects", query: [("$top", "200"), ("api-version", Self.apiVersion)]))
        try Self.requireJSON(data, response: response)
        let projects = try CodeHostHTTPClient.decode(AzureList<AzureProject>.self, from: data).value
        let source = Self.projectName(of: repository)?.lowercased()
        return projects.compactMap { project -> CodeForkDestination? in
            guard let id = project.id, let name = project.name else { return nil }
            return CodeForkDestination(id: id, name: name, kind: .project, isSource: name.lowercased() == source)
        }
        .sorted { lhs, rhs in
            // The repository's own project first, then by name.
            if lhs.isSource != rhs.isSource { return lhs.isSource }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    /// Reads the parent's project id, then `POST {namespace}/_apis/git/
    /// repositories` with `name` (the parent's when `nil`), `project` and
    /// `parentRepository`. `namespace` is the destination project's id
    /// (required). Azure DevOps has no "default branch only".
    func fork(_ repository: CodeRepository, into namespace: String?, name: String?, defaultBranchOnly: Bool) async throws -> CodeRepository {
        guard let namespace, !namespace.isEmpty else { throw CodeHostError.actionRejected }
        let parentURL = try url(repositoryPath(repository), query: [("api-version", Self.apiVersion)])
        let (parentData, parentResponse) = try await client.get(parentURL)
        try Self.requireJSON(parentData, response: parentResponse)
        let parent = try CodeHostHTTPClient.decode(AzureRepository.self, from: parentData)
        guard let parentProject = parent.project?.id else { throw CodeHostError.invalidResponse }

        let body = AzureForkBody(
            name: name ?? repository.name,
            project: AzureForkBody.Reference(id: namespace),
            parentRepository: AzureForkBody.Parent(id: repository.externalId, project: AzureForkBody.Reference(id: parentProject))
        )
        let createURL = try url("/\(CodeHostHTTPClient.segment(namespace))/_apis/git/repositories",
                                query: [("api-version", Self.apiVersion)])
        let data = try await forkWrite(.post, createURL, body: body)
        let created = try CodeHostHTTPClient.decode(AzureRepository.self, from: data)
        return Self.map(created, organization: organization)
    }

    /// `GET git/repositories/{id}`: 200 once it exists.
    func forkReadiness(of fork: CodeRepository) async throws -> CodeForkReadiness {
        do {
            let (data, response) = try await client.get(try url("/_apis/git/repositories/\(CodeHostHTTPClient.segment(fork.externalId))",
                                                                query: [("api-version", Self.apiVersion)]))
            try Self.requireJSON(data, response: response)
            let repository = try CodeHostHTTPClient.decode(AzureRepository.self, from: data)
            return .ready(Self.map(repository, organization: organization))
        } catch CodeHostError.notFound {
            return .creating
        }
    }

    /// "Mobile" of "organization/Mobile/repository".
    static func projectName(of repository: CodeRepository) -> String? {
        let components = repository.fullPath.split(separator: "/", omittingEmptySubsequences: false)
        return components.count >= 3 ? String(components[1]) : nil
    }

    /// A write whose 401 means a token without the write scope.
    private func forkWrite(_ method: CodeHostHTTPClient.WriteMethod, _ url: URL, body: some Encodable) async throws -> Data {
        do {
            let (data, response) = try await client.write(method, url, body: body)
            try Self.requireWriteAnswer(data, response: response)
            return data
        } catch CodeHostError.invalidToken {
            throw CodeHostError.missingScope
        }
    }
}

// MARK: - Wire types

/// `GitRepositoryCreateOptions` of a fork.
struct AzureForkBody: Encodable {
    struct Reference: Encodable {
        let id: String
    }
    struct Parent: Encodable {
        let id: String
        let project: Reference
    }

    let name: String
    let project: Reference
    let parentRepository: Parent
}
