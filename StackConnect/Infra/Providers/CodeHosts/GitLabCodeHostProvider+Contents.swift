import Foundation

/// GitLab's code browser: `GET /projects/{id}/repository/tree?path=&ref=`
/// (paged) and `GET /projects/{id}/repository/files/{path}/raw?ref=`.
extension GitLabCodeHostProvider: CodeRepositoryContentReading {

    func directory(at path: String, ref: CodeRef, in repository: CodeRepository) async throws -> [CodeTreeEntry] {
        let normalized = CodeTreeEntry.normalized(path)
        var query = [("ref", ref.name), ("per_page", "100")]
        if !normalized.isEmpty { query.append(("path", normalized)) }
        var limited = client
        limited.maxPages = CodeHostContentLimits.treePages
        let items = try await Self.allPages([GitLabTreeItem].self,
                                            from: try url("/projects/\(repository.externalId)/repository/tree", query: query),
                                            client: limited)
        let web = CodeHostWebURL.sanitized(repository.webURL)
        return CodeTreeEntry.sorted(items.compactMap { $0.entry(web: web, ref: ref) })
    }

    func file(at path: String, ref: CodeRef, in repository: CodeRepository) async throws -> CodeFileContent {
        let normalized = CodeTreeEntry.normalized(path)
        let data = try await fileData(at: normalized, ref: ref, in: repository)
        let web = Self.webURL(of: normalized, kind: .file, ref: ref, repositoryWeb: CodeHostWebURL.sanitized(repository.webURL))
        return CodeFileContent(path: normalized, body: CodeFileContent.body(of: data), webURL: web)
    }

    func fileData(at path: String, ref: CodeRef, in repository: CodeRepository) async throws -> Data {
        let (data, _) = try await client.get(try url(
            "/projects/\(repository.externalId)/repository/files/\(CodeHostHTTPClient.segment(CodeTreeEntry.normalized(path)))/raw",
            query: [("ref", ref.name)]
        ))
        return data
    }

    /// "…/-/tree/main/docs" for a folder, "…/-/blob/main/docs/a.md" else.
    static func webURL(of path: String, kind: CodeTreeEntry.Kind, ref: CodeRef, repositoryWeb: URL?) -> URL? {
        guard let repositoryWeb else { return nil }
        let mode = kind == .directory ? "tree" : "blob"
        return repositoryWeb.appendingPathComponent("-/\(mode)/\(ref.name)/\(path)")
    }
}

// MARK: - Wire types

/// An entry of `GET repository/tree`: `tree`, `blob` or `commit` (a
/// submodule); mode 120000 is a symbolic link.
struct GitLabTreeItem: Decodable {
    let name: String?
    let path: String?
    let type: String?
    let mode: String?

    func entry(web: URL?, ref: CodeRef) -> CodeTreeEntry? {
        guard let path, !path.isEmpty else { return nil }
        let kind: CodeTreeEntry.Kind
        switch type {
        case "tree":   kind = .directory
        case "commit": kind = .submodule
        default:       kind = mode == "120000" ? .symlink : .file
        }
        let normalized = CodeTreeEntry.normalized(path)
        return CodeTreeEntry(name: name ?? CodeTreeEntry.name(of: normalized), path: normalized, kind: kind,
                             webURL: GitLabCodeHostProvider.webURL(of: normalized, kind: kind, ref: ref, repositoryWeb: web))
    }
}
