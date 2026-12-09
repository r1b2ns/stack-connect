import XCTest
@testable import StackConnect

/// Tag selection (plan `code-navigation.md`, 2026-12-09): the Tags screen's
/// listing on GitHub, GitLab and Azure DevOps with stubbed HTTP, the reads of
/// a tag (Azure DevOps needs `versionType=tag` and `refs/tags/`; GitHub and
/// GitLab take the tag's name), tag ordering and old caches still decoding.
final class CodeTagBrowsingTests: XCTestCase {

    private var transport: StubCodeHostTransport!

    override func setUp() {
        super.setUp()
        transport = StubCodeHostTransport()
    }

    override func tearDown() {
        transport = nil
        super.tearDown()
    }

    // MARK: - GitHub

    private let github = CodeHostFixtures.repository(path: "octocat/hello")

    private func gitHubProvider() -> GitHubCodeHostProvider {
        GitHubCodeHostProvider(token: "ghp_secret", transport: transport)
    }

    func testGitHubTagsReadTheirCommitsAndReleasesHighestVersionFirst() async throws {
        transport.on("/repos/octocat/hello/tags", body: """
        [{"name":"v2.9.0","commit":{"sha":"sha-290"}},{"name":"v2.10.0","commit":{"sha":"sha-2100"}},{"name":"nightly","commit":{"sha":"sha-n"}}]
        """)
        transport.on("/repos/octocat/hello/commits", query: "sha=sha-2100", body: """
        [{"sha":"sha-2100","author":{"login":"octocat"},"commit":{"message":"chore(release): 2.10.0\\n\\nNotes","author":{"name":"The Octocat","date":"2026-12-07T10:00:00Z"}}}]
        """)
        transport.on("/repos/octocat/hello/commits", query: "sha=sha-290", body: """
        [{"sha":"sha-290","commit":{"message":"chore(release): 2.9.0","author":{"name":"Mona","date":"2026-11-07T10:00:00Z"}}}]
        """)
        transport.on("/repos/octocat/hello/commits", query: "sha=sha-n", status: 404, body: #"{"message":"Not Found"}"#)
        transport.on("/repos/octocat/hello/releases", body: """
        [{"tag_name":"v2.10.0","draft":false},{"tag_name":"nightly","draft":true}]
        """)

        let tags = try await gitHubProvider().tagList(in: github)

        XCTAssertEqual(tags.map(\.name), ["v2.10.0", "v2.9.0", "nightly"], "Dated newest first, then the undated")
        let newest = tags[0]
        XCTAssertEqual(newest.commitSHA, "sha-2100")
        XCTAssertEqual(newest.commitTitle, "chore(release): 2.10.0")
        XCTAssertEqual(newest.commitAuthor, "The Octocat")
        XCTAssertEqual(newest.date, CodeHostDate.parse("2026-12-07T10:00:00Z"))
        XCTAssertEqual(newest.hasRelease, true)
        XCTAssertEqual(newest.webURL?.absoluteString, "https://example.com/octocat/hello/releases/tag/v2.10.0")
        XCTAssertEqual(tags[1].hasRelease, false)
        XCTAssertEqual(tags[1].webURL?.absoluteString, "https://example.com/octocat/hello/tree/v2.9.0")
        XCTAssertEqual(tags[2].hasRelease, false, "A draft release doesn't count")
        XCTAssertNil(tags[2].date, "Its commit couldn't be read")
        XCTAssertEqual(transport.requests(to: "/repos/octocat/hello/tags").first?.queryValue("per_page"), "100")
    }

    func testGitHubTagsWithoutReleasesSayUnknown() async throws {
        transport.on("/repos/octocat/hello/tags", body: #"[{"name":"v1.0.0","commit":{"sha":"s1"}}]"#)
        transport.on("/repos/octocat/hello/commits", body: #"[]"#)
        transport.on("/repos/octocat/hello/releases", status: 500, body: "{}")

        let tags = try await gitHubProvider().tagList(in: github)

        XCTAssertEqual(tags.map(\.name), ["v1.0.0"])
        XCTAssertNil(tags[0].hasRelease, "The releases listing failed: unknown")
    }

    func testGitHubReadsATagWhereItReadsABranch() async throws {
        transport.on("/repos/octocat/hello/commits", body: #"[]"#)
        transport.on("/repos/octocat/hello/actions/runs", body: #"{"total_count":0,"workflow_runs":[]}"#)
        let sut = gitHubProvider()

        _ = try await sut.commits(in: github, ref: .tag("v2.6.0"), cursor: nil)
        _ = try await sut.latestPipelineRun(in: github, ref: .tag("v2.6.0"))
        _ = try await sut.pipelineRuns(in: github, filter: CodeRunFilter(ref: .tag("v2.6.0")), cursor: nil)

        XCTAssertEqual(transport.requests(to: "/repos/octocat/hello/commits").first?.queryValue("sha"), "v2.6.0")
        XCTAssertEqual(transport.requests(to: "/repos/octocat/hello/actions/runs").map { $0.queryValue("branch") }, ["v2.6.0", "v2.6.0"])
    }

    // MARK: - GitLab

    private let gitlab = CodeHostFixtures.repository(.gitlab, path: "northwind/mobile/app", id: "42")

    private func gitLabProvider() -> GitLabCodeHostProvider {
        GitLabCodeHostProvider(token: "glpat-secret", instanceURL: URL(string: "https://gitlab.example.com")!, transport: transport)
    }

    func testGitLabTagsCarryTheirCommitMessageAndRelease() async throws {
        transport.on("/api/v4/projects/42/repository/tags", body: """
        [{"name":"v2.5.0","message":"","release":null,
          "commit":{"id":"c250","title":"fix: sync","author_name":"Avery","committed_date":"2026-11-01T10:00:00Z"}},
         {"name":"v2.6.0","message":"Release 2.6.0\\n","release":{"tag_name":"v2.6.0","description":"Notes"},
          "commit":{"id":"c260","title":"chore(release): 2.6.0","author_name":"Mateus","committed_date":"2026-12-01T10:00:00Z"}}]
        """)

        let tags = try await gitLabProvider().tagList(in: gitlab)

        XCTAssertEqual(tags.map(\.name), ["v2.6.0", "v2.5.0"], "Newest first")
        let release = tags[0]
        XCTAssertEqual(release.commitSHA, "c260")
        XCTAssertEqual(release.commitTitle, "chore(release): 2.6.0")
        XCTAssertEqual(release.commitAuthor, "Mateus")
        XCTAssertEqual(release.message, "Release 2.6.0")
        XCTAssertEqual(release.hasRelease, true)
        XCTAssertEqual(release.webURL?.absoluteString, "https://example.com/northwind/mobile/app/-/releases/v2.6.0")
        XCTAssertNil(tags[1].message, "A lightweight tag has no message")
        XCTAssertEqual(tags[1].hasRelease, false)
        XCTAssertEqual(tags[1].webURL?.absoluteString, "https://example.com/northwind/mobile/app/-/tags/v2.5.0")
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.queryValue("order_by"), "updated")
        XCTAssertEqual(request.queryValue("sort"), "desc")
    }

    func testGitLabReadsATagWhereItReadsABranch() async throws {
        transport.on("/api/v4/projects/42/repository/commits", body: #"[]"#)
        transport.on("/api/v4/projects/42/pipelines", body: #"[]"#)
        let sut = gitLabProvider()

        _ = try await sut.commits(in: gitlab, ref: .tag("v2.6.0"), cursor: nil)
        _ = try await sut.commitStatuses(for: ["c260"], ref: .tag("v2.6.0"), in: gitlab)

        XCTAssertEqual(transport.requests(to: "/api/v4/projects/42/repository/commits").first?.queryValue("ref_name"), "v2.6.0")
        XCTAssertEqual(transport.requests(to: "/api/v4/projects/42/pipelines").first?.queryValue("ref"), "v2.6.0")
    }

    // MARK: - Azure DevOps

    private let azure = CodeRepository(host: .azureDevOps, externalId: "repo-1", fullPath: "northwind/Mobile/Trailhead", name: "Trailhead",
                                       defaultBranch: "main", webURL: URL(string: "https://dev.azure.com/northwind/Mobile/_git/Trailhead"),
                                       visibility: .private, lastActivityAt: nil, summary: nil)
    private let base = "/northwind/Mobile/_apis/git/repositories/repo-1"
    private let builds = "/northwind/Mobile/_apis/build/builds"

    private func azureProvider() -> AzureDevOpsCodeHostProvider {
        AzureDevOpsCodeHostProvider(token: "azdo-secret", organization: "northwind", transport: transport)
    }

    func testAzureTagsPeelAnnotatedTagsAndReadTheirCommits() async throws {
        transport.on("\(base)/refs", body: """
        {"value":[{"name":"refs/tags/v2.5.0","objectId":"c250"},
                  {"name":"refs/tags/v2.6.0","objectId":"tagobject-260","peeledObjectId":"c260"}]}
        """)
        transport.on("\(base)/commits/c260", body: """
        {"commitId":"c260","comment":"chore(release): 2.6.0\\nmore","author":{"name":"Jordan Avery","date":"2026-12-01T10:00:00Z"}}
        """)
        transport.on("\(base)/commits/c250", status: 404, body: "{}")

        let tags = try await azureProvider().tagList(in: azure)

        XCTAssertEqual(tags.map(\.name), ["v2.6.0", "v2.5.0"])
        XCTAssertEqual(tags[0].commitSHA, "c260", "An annotated tag points at its peeled commit")
        XCTAssertEqual(tags[0].commitTitle, "chore(release): 2.6.0")
        XCTAssertEqual(tags[0].commitAuthor, "Jordan Avery")
        XCTAssertNotNil(tags[0].date)
        XCTAssertNil(tags[0].hasRelease, "Azure DevOps has no releases to tell")
        XCTAssertEqual(tags[0].webURL?.absoluteString, "https://dev.azure.com/northwind/Mobile/_git/Trailhead?version=GTv2.6.0")
        XCTAssertEqual(tags[1].commitSHA, "c250", "A lightweight tag's object is the commit")
        XCTAssertNil(tags[1].date)
        let request = try XCTUnwrap(transport.requests(to: "\(base)/refs").first)
        XCTAssertEqual(request.queryValue("filter"), "tags/")
        XCTAssertEqual(request.queryValue("peelTags"), "true")
    }

    func testAzureReadsATagsCommitsWithTheTagVersionType() async throws {
        transport.on("\(base)/commits", body: #"{"value":[{"commitId":"c1","comment":"one"}]}"#)

        let page = try await azureProvider().commits(in: azure, ref: .tag("v2.6.0"), cursor: nil)

        XCTAssertEqual(page.items.map(\.sha), ["c1"])
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.queryValue("searchCriteria.itemVersion.version"), "v2.6.0")
        XCTAssertEqual(request.queryValue("searchCriteria.itemVersion.versionType"), "tag")
    }

    func testAzureReadsATagsBuildsOnItsTagRef() async throws {
        transport.on(builds, body: """
        {"value":[{"id":7,"status":"completed","result":"succeeded","sourceBranch":"refs/tags/v2.6.0","sourceVersion":"c260","definition":{"id":5,"name":"CI"}}]}
        """)
        let sut = azureProvider()

        let latest = try await sut.latestPipelineRun(in: azure, ref: .tag("v2.6.0"))
        _ = try await sut.pipelineRuns(in: azure, filter: CodeRunFilter(ref: .tag("v2.6.0")), cursor: nil)
        let statuses = try await sut.commitStatuses(for: ["c260"], ref: .tag("v2.6.0"), in: azure)

        XCTAssertEqual(latest?.id, "7")
        XCTAssertEqual(statuses, ["c260": .succeeded])
        XCTAssertEqual(transport.requests(to: builds).map { $0.queryValue("branchName") },
                       ["refs/tags/v2.6.0", "refs/tags/v2.6.0", "refs/tags/v2.6.0"])
    }

    func testAzureBranchReadsStayOnBranchRefs() async throws {
        transport.on("\(base)/commits", body: #"{"value":[]}"#)
        transport.on(builds, body: #"{"value":[]}"#)
        let sut = azureProvider()

        _ = try await sut.commits(in: azure, branch: "main", cursor: nil)
        _ = try await sut.latestPipelineRun(in: azure, branch: nil)
        _ = try await sut.pipelineRuns(in: azure, filter: CodeRunFilter(branch: "feature/x"), cursor: nil)

        XCTAssertEqual(transport.requests(to: "\(base)/commits").first?.queryValue("searchCriteria.itemVersion.versionType"), "branch")
        XCTAssertEqual(transport.requests(to: builds).map { $0.queryValue("branchName") }, ["refs/heads/main", "refs/heads/feature/x"])
    }

    // MARK: - Model

    func testUndatedTagsSortByVersionHighestFirstAfterTheDatedOnes() {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let tags = CodeTag.sorted([
            CodeTag(name: "v2.9.0"), CodeTag(name: "v2.10.0"), CodeTag(name: "build-1234"),
            CodeTag(name: "old", date: now.addingTimeInterval(-86_400)), CodeTag(name: "new", date: now)
        ])

        XCTAssertEqual(tags.map(\.name), ["new", "old", "v2.10.0", "v2.9.0", "build-1234"])
    }

    func testATagStoredBeforeTheTagsScreenStillDecodes() throws {
        let stored = Data(#"{"name":"v1.0","commitSHA":"abc"}"#.utf8)

        let tag = try JSONDecoder().decode(CodeTag.self, from: stored)

        XCTAssertEqual(tag.name, "v1.0")
        XCTAssertEqual(tag.commitSHA, "abc")
        XCTAssertNil(tag.hasRelease)
        XCTAssertNil(tag.commitTitle)
        XCTAssertNil(tag.webURL)
    }

    func testRefNames() {
        XCTAssertEqual(CodeRef.branch("main").fullName, "refs/heads/main")
        XCTAssertEqual(CodeRef.tag("v2.6.0").fullName, "refs/tags/v2.6.0")
        XCTAssertEqual(CodeRef.tag("v2.6.0").branchName, nil)
        XCTAssertEqual(CodeRunFilter(ref: .tag("v2.6.0")).ref, .tag("v2.6.0"))
        XCTAssertEqual(CodeRunsScope(ref: .tag("v2.6.0")).ref, .tag("v2.6.0"))
        XCTAssertEqual(CodeRunFilter(branch: "main").refKind, .branch)
    }
}
