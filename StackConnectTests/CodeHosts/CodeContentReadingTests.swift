import XCTest
@testable import StackConnect

/// The code browser's reads (repository home's Code row): request paths,
/// decoding and sorting per host over a stubbed transport, how a file's
/// bytes are classified, and the fake data mode's tree.
final class CodeContentReadingTests: XCTestCase {

    private var transport: StubCodeHostTransport!

    override func setUp() {
        super.setUp()
        transport = StubCodeHostTransport()
    }

    override func tearDown() {
        transport = nil
        super.tearDown()
    }

    // MARK: - Model

    func testEntriesSortFoldersFirstThenByNameLikeFinder() {
        let entries = [
            CodeTreeEntry(name: "file10.txt", path: "file10.txt", kind: .file),
            CodeTreeEntry(name: "Sources", path: "Sources", kind: .directory),
            CodeTreeEntry(name: "file2.txt", path: "file2.txt", kind: .file),
            CodeTreeEntry(name: ".github", path: ".github", kind: .directory),
            CodeTreeEntry(name: "README.md", path: "README.md", kind: .file)
        ]

        XCTAssertEqual(CodeTreeEntry.sorted(entries).map(\.name), [".github", "Sources", "file2.txt", "file10.txt", "README.md"])
    }

    func testPathsAreNormalizedAndNamed() {
        XCTAssertEqual(CodeTreeEntry.normalized("/docs/guide/"), "docs/guide")
        XCTAssertEqual(CodeTreeEntry.normalized("/"), "")
        XCTAssertEqual(CodeTreeEntry.name(of: "Sources/App/App.swift"), "App.swift")
        XCTAssertEqual(CodeHostHTTPClient.pathSegments("/My Docs/a#b.md"), "My%20Docs/a%23b.md")
    }

    func testFileBytesAreTextBinaryOrTooLarge() {
        XCTAssertEqual(CodeFileContent.body(of: Data("let a = 1\n".utf8)), .text("let a = 1\n"))
        XCTAssertEqual(CodeFileContent.body(of: Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x01])), .binary, "A NUL byte")
        XCTAssertEqual(CodeFileContent.body(of: Data([0xFF, 0xFE, 0xFD])), .binary, "Not UTF-8")
        XCTAssertEqual(CodeFileContent.body(of: Data(count: CodeFileContent.maxBytes + 1)), .tooLarge)
    }

    func testFileLinesDropTheTrailingNewlineAndCarriageReturns() {
        XCTAssertEqual(CodeFileUiState.lines(of: "a\r\nb\n"), ["a", "b"])
        XCTAssertEqual(CodeFileUiState.lines(of: "a\n\nb"), ["a", "", "b"])
        XCTAssertEqual(CodeFileUiState.lines(of: ""), [""])
    }

    func testEntrySymbols() {
        XCTAssertEqual(CodeTreeEntry(name: "Sources", path: "Sources", kind: .directory).systemImage, "folder.fill")
        XCTAssertEqual(CodeTreeEntry(name: "App.swift", path: "App.swift", kind: .file).systemImage, "swift")
        XCTAssertEqual(CodeTreeEntry(name: "README.md", path: "README.md", kind: .file).systemImage, "doc.richtext")
        XCTAssertEqual(CodeTreeEntry(name: "logo.PNG", path: "logo.PNG", kind: .file).systemImage, "photo")
        XCTAssertEqual(CodeTreeEntry(name: "LICENSE", path: "LICENSE", kind: .file).systemImage, "doc.text")
        XCTAssertEqual(CodeTreeEntry(name: "vendor", path: "vendor", kind: .submodule).systemImage, "shippingbox")
    }

    // MARK: - GitHub

    private var github: GitHubCodeHostProvider { GitHubCodeHostProvider(token: "ghp_secret", transport: transport) }
    private let githubRepository = CodeHostFixtures.repository(path: "octocat/hello")

    func testGitHubListsTheRootAtTheRef() async throws {
        transport.on("/repos/octocat/hello/contents", body: """
        [{"name":"README.md","path":"README.md","type":"file","size":120,"html_url":"https://github.com/octocat/hello/blob/dev/README.md"},
         {"name":"Sources","path":"Sources","type":"dir","size":0},
         {"name":"vendor","path":"vendor","type":"submodule"},
         {"name":"latest","path":"latest","type":"symlink","size":9}]
        """)

        let entries = try await github.directory(at: "", ref: .branch("dev"), in: githubRepository)

        XCTAssertEqual(entries.map(\.name), ["Sources", "latest", "README.md", "vendor"])
        XCTAssertEqual(entries.map(\.kind), [.directory, .symlink, .file, .submodule])
        XCTAssertEqual(entries.first(where: { $0.name == "README.md" })?.size, 120)
        XCTAssertNil(entries.first?.size, "No size on a folder")
        XCTAssertEqual(entries.first(where: { $0.name == "README.md" })?.webURL?.absoluteString,
                       "https://github.com/octocat/hello/blob/dev/README.md")
        XCTAssertEqual(transport.requests(to: "/repos/octocat/hello/contents").first?.queryValue("ref"), "dev")
    }

    func testGitHubReadsASubfolderAndDecodesAFile() async throws {
        transport.on("/repos/octocat/hello/contents/Sources/App", body: #"[{"name":"App.swift","path":"Sources/App/App.swift","type":"file","size":5}]"#)
        let content = Data("print(1)\n".utf8).base64EncodedString()
        transport.on("/repos/octocat/hello/contents/Sources/App/App.swift", body: """
        {"path":"Sources/App/App.swift","type":"file","size":9,"encoding":"base64","content":"\(content)",
         "html_url":"https://github.com/octocat/hello/blob/v1.0/Sources/App/App.swift"}
        """)

        let entries = try await github.directory(at: "/Sources/App/", ref: .branch("main"), in: githubRepository)
        let file = try await github.file(at: "Sources/App/App.swift", ref: .tag("v1.0"), in: githubRepository)

        XCTAssertEqual(entries.map(\.path), ["Sources/App/App.swift"])
        XCTAssertEqual(file.text, "print(1)\n")
        XCTAssertEqual(file.name, "App.swift")
        XCTAssertEqual(file.webURL?.absoluteString, "https://github.com/octocat/hello/blob/v1.0/Sources/App/App.swift")
        XCTAssertEqual(transport.requests(to: "/repos/octocat/hello/contents/Sources/App/App.swift").first?.queryValue("ref"), "v1.0")
    }

    func testGitHubLargeFilesAreTooLargeWithoutDecoding() async throws {
        transport.on("/repos/octocat/hello/contents/big.bin", body: """
        {"path":"big.bin","type":"file","size":\(CodeFileContent.maxBytes + 1),"encoding":"base64","content":"AAAA"}
        """)
        transport.on("/repos/octocat/hello/contents/huge.json", body: #"{"path":"huge.json","type":"file","size":5000000,"encoding":"none","content":""}"#)

        let big = try await github.file(at: "big.bin", ref: .branch("main"), in: githubRepository)
        let huge = try await github.file(at: "huge.json", ref: .branch("main"), in: githubRepository)

        XCTAssertEqual(big.body, .tooLarge)
        XCTAssertEqual(huge.body, .tooLarge)
    }

    func testGitHubMissingFolderIsNotFound() async {
        transport.on("/repos/octocat/hello/contents/nope", status: 404, body: #"{"message":"Not Found"}"#)

        do {
            _ = try await github.directory(at: "nope", ref: .branch("main"), in: githubRepository)
            XCTFail("Expected not found")
        } catch {
            XCTAssertEqual(CodeHostError.from(error), .notFound)
        }
    }

    // MARK: - GitLab

    private var gitlab: GitLabCodeHostProvider {
        GitLabCodeHostProvider(token: "glpat-secret", instanceURL: URL(string: "https://gitlab.example.com")!, transport: transport)
    }
    private let gitlabRepository = CodeHostFixtures.repository(.gitlab, path: "northwind/mobile/app", id: "42")

    func testGitLabListsTheTreeWithKindsAndWebLinks() async throws {
        transport.on("/api/v4/projects/42/repository/tree", body: """
        [{"name":"guide.md","path":"docs/guide.md","type":"blob","mode":"100644"},
         {"name":"img","path":"docs/img","type":"tree","mode":"040000"},
         {"name":"current","path":"docs/current","type":"blob","mode":"120000"},
         {"name":"lib","path":"docs/lib","type":"commit","mode":"160000"}]
        """)

        let entries = try await gitlab.directory(at: "docs", ref: .branch("main"), in: gitlabRepository)

        XCTAssertEqual(entries.map(\.name), ["img", "current", "guide.md", "lib"])
        XCTAssertEqual(entries.map(\.kind), [.directory, .symlink, .file, .submodule])
        XCTAssertEqual(entries.first?.webURL?.absoluteString, "https://example.com/northwind/mobile/app/-/tree/main/docs/img")
        let request = try XCTUnwrap(transport.requests(to: "/api/v4/projects/42/repository/tree").first)
        XCTAssertEqual(request.queryValue("path"), "docs")
        XCTAssertEqual(request.queryValue("ref"), "main")
        XCTAssertEqual(request.queryValue("per_page"), "100")
    }

    func testGitLabRootSendsNoPath() async throws {
        transport.on("/api/v4/projects/42/repository/tree", body: "[]")

        let entries = try await gitlab.directory(at: "", ref: .tag("v2"), in: gitlabRepository)

        XCTAssertTrue(entries.isEmpty)
        let request = try XCTUnwrap(transport.requests(to: "/api/v4/projects/42/repository/tree").first)
        XCTAssertNil(request.queryValue("path"))
        XCTAssertEqual(request.queryValue("ref"), "v2")
    }

    func testGitLabReadsARawFileAndTellsBinary() async throws {
        transport.on("/api/v4/projects/42/repository/files/docs/guide.md/raw", body: "# Guide\n")
        transport.on("/api/v4/projects/42/repository/files/docs/logo.png/raw", body: "\u{89}PNG\u{0}\u{0}")

        let text = try await gitlab.file(at: "docs/guide.md", ref: .branch("main"), in: gitlabRepository)
        let image = try await gitlab.file(at: "docs/logo.png", ref: .branch("main"), in: gitlabRepository)

        XCTAssertEqual(text.text, "# Guide\n")
        XCTAssertEqual(text.webURL?.absoluteString, "https://example.com/northwind/mobile/app/-/blob/main/docs/guide.md")
        XCTAssertEqual(image.body, .binary)
        XCTAssertEqual(transport.requests(to: "/api/v4/projects/42/repository/files/docs/guide.md/raw").first?.queryValue("ref"), "main")
    }

    // MARK: - Azure DevOps

    private var azure: AzureDevOpsCodeHostProvider {
        AzureDevOpsCodeHostProvider(token: "azdo-secret", organization: "northwind", transport: transport)
    }
    private let azureRepository = CodeRepository(host: .azureDevOps, externalId: "repo-1", fullPath: "northwind/Mobile/Trailhead", name: "Trailhead",
                                                 defaultBranch: "main", webURL: URL(string: "https://dev.azure.com/northwind/Mobile/_git/Trailhead"),
                                                 visibility: .private, lastActivityAt: nil, summary: nil)
    private let azureItems = "/northwind/Mobile/_apis/git/repositories/repo-1/items"

    func testAzureListsOneLevelWithoutTheFolderItself() async throws {
        transport.on(azureItems, body: """
        {"value":[{"path":"/src","gitObjectType":"tree","isFolder":true},
                  {"path":"/src/App.cs","gitObjectType":"blob"},
                  {"path":"/src/Models","gitObjectType":"tree","isFolder":true}]}
        """)

        let entries = try await azure.directory(at: "src", ref: .tag("v1"), in: azureRepository)

        XCTAssertEqual(entries.map(\.path), ["src/Models", "src/App.cs"])
        XCTAssertEqual(entries.last?.webURL?.absoluteString,
                       "https://dev.azure.com/northwind/Mobile/_git/Trailhead?path=/src/App.cs&version=GTv1")
        let request = try XCTUnwrap(transport.requests(to: azureItems).first)
        XCTAssertEqual(request.queryValue("scopePath"), "/src")
        XCTAssertEqual(request.queryValue("recursionLevel"), "OneLevel")
        XCTAssertEqual(request.queryValue("versionDescriptor.versionType"), "tag")
        XCTAssertEqual(request.queryValue("versionDescriptor.version"), "v1")
    }

    func testAzureRootListingSkipsTheRootItem() async throws {
        transport.on(azureItems, body: #"{"value":[{"path":"/","gitObjectType":"tree","isFolder":true},{"path":"/README.md","gitObjectType":"blob"}]}"#)

        let entries = try await azure.directory(at: "", ref: .branch("main"), in: azureRepository)

        XCTAssertEqual(entries.map(\.path), ["README.md"])
        XCTAssertEqual(transport.requests(to: azureItems).first?.queryValue("scopePath"), "/")
    }

    func testAzureReadsAFileAsBytes() async throws {
        transport.on(azureItems, headers: ["Content-Type": "application/octet-stream"], body: "namespace App;\n")

        let file = try await azure.file(at: "/src/App.cs", ref: .branch("main"), in: azureRepository)

        XCTAssertEqual(file.text, "namespace App;\n")
        XCTAssertEqual(file.path, "src/App.cs")
        let request = try XCTUnwrap(transport.requests(to: azureItems).first)
        XCTAssertEqual(request.queryValue("path"), "/src/App.cs")
        XCTAssertEqual(request.queryValue("$format"), "octetStream")
        XCTAssertEqual(request.queryValue("versionDescriptor.versionType"), "branch")
    }

    // MARK: - Fake data

    func testTheFakeTreeHasFoldersFilesAndABinaryImage() async throws {
        let clock = FakeClock(now: Date(timeIntervalSince1970: 1_796_000_000))
        for host in CodeHostKind.allCases {
            let repository = try XCTUnwrap(FakeCodeHostCatalog.repositories(for: host, clock: clock).first?.repository)
            let sut = FakeCodeHostProvider(host: host, clock: clock)

            let root = try await sut.directory(at: "", ref: .branch("main"), in: repository)
            let assets = try await sut.directory(at: "Assets", ref: .branch("main"), in: repository)
            let readme = try await sut.file(at: "README.md", ref: .branch("main"), in: repository)
            let logo = try await sut.file(at: "Assets/logo.png", ref: .branch("main"), in: repository)

            XCTAssertEqual(root.first?.name, ".github", "\(host): folders first")
            XCTAssertTrue(root.contains { $0.name == "Sources" && $0.isDirectory }, "\(host)")
            XCTAssertTrue(root.contains { $0.name == "Package.swift" && !$0.isDirectory }, "\(host)")
            XCTAssertEqual(assets.map(\.path), ["Assets/logo.png"], "\(host)")
            XCTAssertTrue(readme.text?.contains("# \(repository.name)") ?? false, "\(host)")
            XCTAssertEqual(logo.body, .binary, "\(host)")
        }
    }
}
