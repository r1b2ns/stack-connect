import Foundation
@testable import StackConnect

// MARK: - Discovery reads of the mock provider

/// The repository home extras' reads (plan `code-repositories-and-feed.md`,
/// phase 2) on `MockCodeHostProvider`, so `makeCapability` hands it out
/// whatever its host: the screens must check `CodeHostKind.supports(_:)`
/// themselves (the Azure DevOps tests count on it).
extension MockCodeHostProvider: CodeRepositoryInsightsReading, CodeReadmeReading, CodeReleaseReading, CodeContributorReading {

    func repositoryExtras(of repository: CodeRepository) async throws -> CodeRepositoryExtras {
        recordDiscoveryCall("extras")
        return try extrasResult.get()
    }

    func readme(of repository: CodeRepository, ref: String?) async throws -> CodeReadme? {
        recordDiscoveryCall("readme")
        return try readmeResult.get()
    }

    func releases(in repository: CodeRepository, cursor: String?) async throws -> CodePage<CodeRelease> {
        recordDiscoveryCall("releases@\(cursor ?? "")")
        return try (releasePages[cursor ?? ""] ?? .success(.empty)).get()
    }

    func release(tag: String, in repository: CodeRepository) async throws -> CodeRelease? {
        recordDiscoveryCall("release:\(tag)")
        return try releaseByTagResult.get()
    }

    func contributors(in repository: CodeRepository) async throws -> [CodeContributor] {
        recordDiscoveryCall("contributors")
        return try contributorsResult.get()
    }
}

// MARK: - Fixtures

enum CodeExtrasFixtures {

    static func release(_ tag: String, latest: Bool = false, prerelease: Bool = false, draft: Bool = false,
                        body: String? = "Fixes", assets: [CodeReleaseAsset] = []) -> CodeRelease {
        CodeRelease(id: "rel-\(tag)", tagName: tag, name: nil, body: body, author: "octocat",
                    publishedAt: Date(timeIntervalSince1970: 1_700_000_000), isPrerelease: prerelease, isDraft: draft,
                    isLatest: latest, commitSHA: "abcdef1234567", assets: assets,
                    webURL: URL(string: "https://github.com/octo/hello/releases/tag/\(tag)"))
    }

    static func releases(_ range: Range<Int>) -> [CodeRelease] {
        range.map { release("v1.\($0).0") }
    }

    static func contributor(_ login: String, _ commits: Int) -> CodeContributor {
        CodeContributor(login: login, displayName: nil, contributions: commits, avatarURL: nil,
                        webURL: URL(string: "https://github.com/\(login)"))
    }

    static let readme = CodeReadme(path: "README.md", text: "# Hello\n\nA repository.",
                                   webURL: URL(string: "https://github.com/octo/hello/blob/main/README.md"))
}
