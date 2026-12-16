import XCTest
@testable import StackConnect

/// A README's relative links and images per host (`CodeMarkdownResolver`):
/// links open the host's page of the file at the ref, images load the file
/// through the content API; the providers' raw reads (`fileData`).
final class CodeMarkdownResolverTests: XCTestCase {

    private let github = CodeHostFixtures.repository(.github, path: "octo/hello", branch: "main")
    private let gitlab = CodeHostFixtures.repository(.gitlab, path: "northwind/mobile/app", id: "42", branch: "main")
    private let azure = CodeRepository(host: .azureDevOps, externalId: "repo-1", fullPath: "northwind/Mobile/Trailhead", name: "Trailhead",
                                       defaultBranch: "main", webURL: URL(string: "https://dev.azure.com/northwind/Mobile/_git/Trailhead"),
                                       visibility: .private, lastActivityAt: nil, summary: nil)

    func testGitHubLinksAndImagesFromANestedReadme() {
        let resolver = CodeMarkdownResolver(repository: github, ref: .branch("dev"), documentPath: "docs/README.md")

        XCTAssertEqual(resolver.link("guide.md")?.absoluteString, "https://example.com/octo/hello/blob/dev/docs/guide.md")
        XCTAssertEqual(resolver.link("../LICENSE")?.absoluteString, "https://example.com/octo/hello/blob/dev/LICENSE")
        XCTAssertNil(resolver.link("#usage"))
        XCTAssertEqual(resolver.image("img/shot.png"), .repository(path: "docs/img/shot.png"))
        XCTAssertEqual(resolver.link("https://swift.org")?.absoluteString, "https://swift.org")
    }

    func testTheDefaultBranchWhenNoRef() {
        let resolver = CodeMarkdownResolver(repository: github, ref: nil, documentPath: "README.md")

        XCTAssertEqual(resolver.link("CHANGELOG.md")?.absoluteString, "https://example.com/octo/hello/blob/main/CHANGELOG.md")
        XCTAssertEqual(resolver.image("/assets/logo.png"), .repository(path: "assets/logo.png"))
    }

    func testGitHubBlobImagesLoadTheRawFile() {
        let resolver = CodeMarkdownResolver(repository: github, ref: nil, documentPath: "README.md")

        XCTAssertEqual(resolver.image("https://github.com/octo/hello/blob/main/docs/a.png"),
                       .remote(URL(string: "https://github.com/octo/hello/raw/main/docs/a.png")!))
        XCTAssertEqual(resolver.image("https://github.com/octo/hello"), .remote(URL(string: "https://github.com/octo/hello")!))
    }

    func testGitLabAndAzureLinks() {
        let lab = CodeMarkdownResolver(repository: gitlab, ref: .tag("v2"), documentPath: "README.md")
        let devops = CodeMarkdownResolver(repository: azure, ref: .branch("main"), documentPath: "README.md")

        XCTAssertEqual(lab.link("docs/a.md")?.absoluteString, "https://example.com/northwind/mobile/app/-/blob/v2/docs/a.md")
        XCTAssertEqual(devops.link("docs/a.md")?.absoluteString,
                       "https://dev.azure.com/northwind/Mobile/_git/Trailhead?path=/docs/a.md&version=GBmain")
        XCTAssertEqual(devops.image("docs/a.png"), .repository(path: "docs/a.png"))
    }

    // MARK: - Raw file reads

    func testProvidersReadRawBytes() async throws {
        let transport = StubCodeHostTransport()
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        transport.on("/repos/octo/hello/contents/docs/a.png", body: """
        {"path":"docs/a.png","type":"file","size":4,"encoding":"base64","content":"\(png.base64EncodedString())"}
        """)
        transport.on("/api/v4/projects/42/repository/files/docs/a.png/raw", body: "raw")
        transport.on("/northwind/Mobile/_apis/git/repositories/repo-1/items", headers: ["Content-Type": "application/octet-stream"], body: "bytes")

        let fromGitHub = try await GitHubCodeHostProvider(token: "t", transport: transport)
            .fileData(at: "docs/a.png", ref: .branch("main"), in: github)
        let fromGitLab = try await GitLabCodeHostProvider(token: "t", instanceURL: URL(string: "https://gitlab.example.com")!, transport: transport)
            .fileData(at: "docs/a.png", ref: .branch("main"), in: gitlab)
        let fromAzure = try await AzureDevOpsCodeHostProvider(token: "t", organization: "northwind", transport: transport)
            .fileData(at: "docs/a.png", ref: .branch("main"), in: azure)

        XCTAssertEqual(fromGitHub, png)
        XCTAssertEqual(fromGitLab, Data("raw".utf8))
        XCTAssertEqual(fromAzure, Data("bytes".utf8))
    }

    func testTheFakeTreeServesTheReadmeScreenshot() async throws {
        let clock = FakeClock(now: Date(timeIntervalSince1970: 1_796_000_000))
        let repository = try XCTUnwrap(FakeCodeHostCatalog.repositories(for: .github, clock: clock).first?.repository)

        let data = try await FakeCodeHostProvider(host: .github, clock: clock).fileData(at: "docs/screenshot.png", ref: .branch("main"), in: repository)

        XCTAssertNotNil(UIImage(data: data))
        let readme = FakeCodeDiscoveryCatalog.readme(for: repository)
        let document = StackMarkdownDocument(markdown: readme.text,
                                             resolver: CodeMarkdownResolver(repository: repository, ref: nil, documentPath: readme.path))
        let sources = document.blocks.flatMap { block -> [StackMarkdownImageSource] in
            guard case .paragraph(let segments) = block else { return [] }
            return segments.flatMap { segment -> [StackMarkdownImageSource] in
                if case .images(let images) = segment { return images.map(\.source) }
                return []
            }
        }
        XCTAssertTrue(sources.contains(.repository(path: "docs/screenshot.png")), "\(sources)")
    }
}
