import Foundation

/// The code browser (repository home's "Code" row): a repository's files at
/// a branch or tag, one directory at a time, and one file's content. Read
/// only, loaded on demand, never stored. The three live adapters
/// (`*+Contents.swift`) and the fake data mode conform.
///
/// Every method throws `CodeHostError`.
protocol CodeRepositoryContentReading: Sendable {

    /// The entries of the directory at `path` ("" for the root) in `ref`,
    /// folders first (`CodeTreeEntry.sorted`).
    func directory(at path: String, ref: CodeRef, in repository: CodeRepository) async throws -> [CodeTreeEntry]

    /// The file at `path` in `ref`: its text, or binary / too large
    /// (`CodeFileContent.body(of:)`); a file the host says is over
    /// `CodeFileContent.maxBytes` isn't downloaded.
    func file(at path: String, ref: CodeRef, in repository: CodeRepository) async throws -> CodeFileContent

    /// The raw bytes of the file at `path` in `ref` (a README's image),
    /// through the authenticated API so private repositories work.
    func fileData(at path: String, ref: CodeRef, in repository: CodeRepository) async throws -> Data
}

/// The caps every content adapter shares.
enum CodeHostContentLimits {
    /// GitLab: pages of 100 tree entries read at most.
    static let treePages = 10
}

extension CodeHostHTTPClient {

    /// `path` percent-encoded one segment at a time, slashes kept
    /// ("Sources/My App/a.swift" → "Sources/My%20App/a.swift").
    static func pathSegments(_ path: String) -> String {
        CodeTreeEntry.normalized(path)
            .split(separator: "/", omittingEmptySubsequences: true)
            .map { segment(String($0)) }
            .joined(separator: "/")
    }
}
