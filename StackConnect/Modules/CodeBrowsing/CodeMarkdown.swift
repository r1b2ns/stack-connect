import Foundation
import StackProtocols

/// Resolves the links and images of a Markdown file of a repository (its
/// README) the way the host's own page does: relative paths against the
/// file's folder at the shown branch or tag; links to the host's web page of
/// that file, images to the file itself (read through the API, so private
/// repositories work); absolute addresses as they are (shields.io badges as
/// PNG).
struct CodeMarkdownResolver: StackMarkdownResolving {

    let repository: CodeRepository
    /// The branch or tag shown; the default branch when `nil`.
    let ref: CodeRef?
    /// The file's folder from the repository root ("" for a root README).
    let directory: String

    init(repository: CodeRepository, ref: CodeRef?, documentPath: String) {
        self.repository = repository
        self.ref = ref
        let normalized = CodeTreeEntry.normalized(documentPath)
        let components = normalized.split(separator: "/")
        directory = components.dropLast().joined(separator: "/")
    }

    private var resolvedRef: CodeRef { ref ?? .branch(repository.defaultBranch ?? "main") }

    func link(_ destination: String) -> URL? {
        if StackMarkdownAddress.isAnchor(destination) { return nil }
        if let absolute = StackMarkdownAddress.absolute(destination) { return CodeHostWebURL.sanitized(absolute) }
        guard let path = StackMarkdownAddress.repositoryPath(destination, from: directory) else { return nil }
        return Self.webURL(of: path, ref: resolvedRef, repository: repository)
    }

    func image(_ source: String) -> StackMarkdownImageSource? {
        if let absolute = StackMarkdownAddress.absolute(source) {
            guard let safe = CodeHostWebURL.sanitized(absolute) else { return nil }
            return .remote(StackMarkdownAddress.rasterized(Self.rawGitHubBlob(safe)))
        }
        return StackMarkdownAddress.repositoryPath(source, from: directory).map { .repository(path: $0) }
    }

    /// The web page of the file at `path` in `ref`.
    static func webURL(of path: String, ref: CodeRef, repository: CodeRepository) -> URL? {
        let web = CodeHostWebURL.sanitized(repository.webURL)
        switch repository.host {
        case .github:
            return web?.appendingPathComponent("blob/\(ref.name)/\(path)")
        case .gitlab:
            return GitLabCodeHostProvider.webURL(of: path, kind: .file, ref: ref, repositoryWeb: web)
        case .azureDevOps:
            return AzureDevOpsCodeHostProvider.webURL(of: path, ref: ref, repositoryWeb: web)
        }
    }

    /// "https://github.com/o/r/blob/main/a.png" → ".../raw/main/a.png": the
    /// image itself rather than its HTML page.
    static func rawGitHubBlob(_ url: URL) -> URL {
        guard url.host()?.lowercased() == "github.com" else { return url }
        let parts = url.path.split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count > 4, parts[2] == "blob",
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        var rewritten = parts
        rewritten[2] = "raw"
        components.path = "/" + rewritten.joined(separator: "/")
        return components.url ?? url
    }
}

extension StackMarkdownImageLoader {

    /// Loads a repository's README images: relative ones through the
    /// account's content API at `ref` (`CodeRepositoryContentReading`),
    /// absolute ones over the network. Remote images only when the
    /// account's credentials are gone.
    @MainActor
    static func repository(_ repository: CodeRepository, ref: CodeRef?, account: AccountModel,
                           keychain: KeyStorable = KeychainStorable.shared,
                           providers: (any CodeHostProviderMaking)? = nil) -> StackMarkdownImageLoader {
        let factory = providers ?? BackendEnvironment.codeHostProviders
        guard let reader = factory.makeCapability((any CodeRepositoryContentReading).self, for: account, keychain: keychain) else {
            return .shared
        }
        let resolvedRef = ref ?? .branch(repository.defaultBranch ?? "main")
        return StackMarkdownImageLoader(repositoryData: { path in
            try await reader.fileData(at: path, ref: resolvedRef, in: repository)
        })
    }
}
