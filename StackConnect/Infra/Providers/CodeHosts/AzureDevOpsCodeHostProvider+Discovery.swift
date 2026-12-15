import Foundation

/// Azure DevOps REST 7.1 discovery (plan `code-repositories-and-feed.md`):
/// only the README (`git/repositories/{id}/items?path=/README.md`). Azure
/// DevOps has no stars, watching, global search, releases or contributors:
/// the adapter doesn't conform to those protocols
/// (`CodeHostKind.discoveryCapabilities`).
extension AzureDevOpsCodeHostProvider: CodeReadmeReading {

    func readme(of repository: CodeRepository, ref: String?) async throws -> CodeReadme? {
        let path = "/README.md"
        var query = [("path", path), ("includeContent", "true"), ("$format", "json")]
        if let ref = ref ?? repository.defaultBranch {
            query += [("versionDescriptor.version", ref), ("versionDescriptor.versionType", "branch")]
        }
        query.append(("api-version", Self.apiVersion))
        do {
            let (data, response) = try await client.get(try url(repositoryPath(repository) + "/items", query: query))
            try Self.requireJSON(data, response: response)
            let item = try CodeHostHTTPClient.decode(AzureItemContent.self, from: data)
            guard let content = item.content else { return nil }
            let web = CodeHostWebURL.sanitized(repository.webURL).flatMap { URL(string: "\($0.absoluteString)?path=\(path)") }
            return CodeReadme(path: String(path.dropFirst()), text: content, webURL: web)
        } catch CodeHostError.notFound {
            return nil
        }
    }
}

// MARK: - Wire types

/// `GET items?includeContent=true&$format=json`.
struct AzureItemContent: Decodable {
    let path: String?
    let content: String?
}

// MARK: - Lookup

/// The feed's repository lookup (Pending names repositories of the
/// organization): `GET {project}/_apis/git/repositories/{name}`.
extension AzureDevOpsCodeHostProvider: CodeRepositoryLookup {

    func repository(path: String) async throws -> CodeRepository {
        let components = path.split(separator: "/").map(String.init)
        guard components.count == 3 else { throw CodeHostError.notFound }
        let (data, response) = try await client.get(try url(
            "/\(CodeHostHTTPClient.segment(components[1]))/_apis/git/repositories/\(CodeHostHTTPClient.segment(components[2]))",
            query: [("api-version", Self.apiVersion)]
        ))
        try Self.requireJSON(data, response: response)
        return Self.map(try CodeHostHTTPClient.decode(AzureRepository.self, from: data), organization: organization)
    }
}
