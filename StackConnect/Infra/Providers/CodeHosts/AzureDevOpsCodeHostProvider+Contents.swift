import Foundation

/// Azure DevOps' code browser: `GET {repository}/items?scopePath=&
/// recursionLevel=OneLevel` for a folder and `GET {repository}/items?path=&
/// $format=octetStream` for a file, at a branch (`GB`) or tag (`GT`).
extension AzureDevOpsCodeHostProvider: CodeRepositoryContentReading {

    func directory(at path: String, ref: CodeRef, in repository: CodeRepository) async throws -> [CodeTreeEntry] {
        let scope = "/" + CodeTreeEntry.normalized(path)
        let (data, response) = try await client.get(try url(repositoryPath(repository) + "/items", query: [
            ("scopePath", scope),
            ("recursionLevel", "OneLevel")
        ] + Self.versionQuery(ref) + [("api-version", Self.apiVersion)]))
        try Self.requireJSON(data, response: response)
        let items = try CodeHostHTTPClient.decode(AzureItemList.self, from: data).value
        let web = CodeHostWebURL.sanitized(repository.webURL)
        // The listing starts with the folder itself.
        return CodeTreeEntry.sorted(items.compactMap { item in
            guard let entry = item.entry(web: web, ref: ref), "/" + entry.path != scope else { return nil }
            return entry
        })
    }

    func file(at path: String, ref: CodeRef, in repository: CodeRepository) async throws -> CodeFileContent {
        let normalized = CodeTreeEntry.normalized(path)
        let data = try await fileData(at: normalized, ref: ref, in: repository)
        let web = Self.webURL(of: normalized, ref: ref, repositoryWeb: CodeHostWebURL.sanitized(repository.webURL))
        return CodeFileContent(path: normalized, body: CodeFileContent.body(of: data), webURL: web)
    }

    func fileData(at path: String, ref: CodeRef, in repository: CodeRepository) async throws -> Data {
        let (data, response) = try await client.get(try url(repositoryPath(repository) + "/items", query: [
            ("path", "/" + CodeTreeEntry.normalized(path)),
            ("$format", "octetStream")
        ] + Self.versionQuery(ref) + [("api-version", Self.apiVersion)]))
        try Self.requireJSON(data, response: response)
        return data
    }

    static func versionQuery(_ ref: CodeRef) -> [(String, String)] {
        [("versionDescriptor.version", ref.name), ("versionDescriptor.versionType", ref.isTag ? "tag" : "branch")]
    }

    /// "…/_git/Repo?path=/docs/a.md&version=GBmain" (`GT` for a tag).
    static func webURL(of path: String, ref: CodeRef, repositoryWeb: URL?) -> URL? {
        guard let repositoryWeb, var components = URLComponents(url: repositoryWeb, resolvingAgainstBaseURL: false) else { return nil }
        components.queryItems = [URLQueryItem(name: "path", value: "/" + path),
                                 URLQueryItem(name: "version", value: (ref.isTag ? "GT" : "GB") + ref.name)]
        return components.url
    }
}

// MARK: - Wire types

/// `GET items?recursionLevel=OneLevel`.
struct AzureItemList: Decodable {
    struct Item: Decodable {
        let path: String?
        let gitObjectType: String?
        let isFolder: Bool?
        let isSymLink: Bool?

        func entry(web: URL?, ref: CodeRef) -> CodeTreeEntry? {
            guard let path else { return nil }
            let normalized = CodeTreeEntry.normalized(path)
            let kind: CodeTreeEntry.Kind
            if isFolder == true || gitObjectType == "tree" {
                kind = .directory
            } else if gitObjectType == "commit" {
                kind = .submodule
            } else {
                kind = isSymLink == true ? .symlink : .file
            }
            return CodeTreeEntry(name: CodeTreeEntry.name(of: normalized), path: normalized, kind: kind,
                                 webURL: AzureDevOpsCodeHostProvider.webURL(of: normalized, ref: ref, repositoryWeb: web))
        }
    }

    let value: [Item]
}
