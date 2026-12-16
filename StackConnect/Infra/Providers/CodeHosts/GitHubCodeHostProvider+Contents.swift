import Foundation

/// GitHub's code browser: `GET /repos/{owner}/{repo}/contents/{path}?ref=`
/// (an array for a directory, an object with the base64 content for a
/// file).
extension GitHubCodeHostProvider: CodeRepositoryContentReading {

    func directory(at path: String, ref: CodeRef, in repository: CodeRepository) async throws -> [CodeTreeEntry] {
        let (items, _) = try await client.get([GitHubContentItem].self, from: try contentsURL(path, ref: ref, in: repository))
        return CodeTreeEntry.sorted(items.compactMap(\.entry))
    }

    func file(at path: String, ref: CodeRef, in repository: CodeRepository) async throws -> CodeFileContent {
        let (item, _) = try await client.get(GitHubContentItem.self, from: try contentsURL(path, ref: ref, in: repository))
        let normalized = CodeTreeEntry.normalized(item.path ?? path)
        let web = CodeHostWebURL.parse(item.htmlURL)
        if let size = item.size, size > CodeFileContent.maxBytes {
            return CodeFileContent(path: normalized, body: .tooLarge, webURL: web)
        }
        // Over 1 MB GitHub sends no content ("encoding": "none").
        guard item.encoding == "base64", let content = item.content,
              let data = Data(base64Encoded: content, options: .ignoreUnknownCharacters) else {
            return CodeFileContent(path: normalized, body: item.size == 0 ? .text("") : .tooLarge, webURL: web)
        }
        return CodeFileContent(path: normalized, body: CodeFileContent.body(of: data), webURL: web)
    }

    /// Decoded from the contents' base64 (GitHub sends it up to 1 MB).
    func fileData(at path: String, ref: CodeRef, in repository: CodeRepository) async throws -> Data {
        let (item, _) = try await client.get(GitHubContentItem.self, from: try contentsURL(path, ref: ref, in: repository))
        guard item.encoding == "base64", let content = item.content,
              let data = Data(base64Encoded: content, options: .ignoreUnknownCharacters) else {
            throw CodeHostError.invalidResponse
        }
        return data
    }

    private func contentsURL(_ path: String, ref: CodeRef, in repository: CodeRepository) throws -> URL {
        let segments = CodeHostHTTPClient.pathSegments(path)
        let suffix = segments.isEmpty ? "" : "/" + segments
        return try url("/repos/\(repository.fullPath)/contents\(suffix)", query: [("ref", ref.name)])
    }
}

// MARK: - Wire types

/// An entry of `GET contents/{path}`: a directory lists these, a file is
/// one with its content.
struct GitHubContentItem: Decodable {
    let name: String?
    let path: String?
    let type: String?
    let size: Int?
    let htmlURL: String?
    let content: String?
    let encoding: String?

    enum CodingKeys: String, CodingKey {
        case name, path, type, size, content, encoding
        case htmlURL = "html_url"
    }

    var entry: CodeTreeEntry? {
        guard let path, !path.isEmpty else { return nil }
        let kind: CodeTreeEntry.Kind
        switch type {
        case "dir":       kind = .directory
        case "symlink":   kind = .symlink
        case "submodule": kind = .submodule
        default:          kind = .file
        }
        return CodeTreeEntry(name: name ?? CodeTreeEntry.name(of: path), path: CodeTreeEntry.normalized(path), kind: kind,
                             size: kind == .file ? size : nil, webURL: CodeHostWebURL.parse(htmlURL))
    }
}
