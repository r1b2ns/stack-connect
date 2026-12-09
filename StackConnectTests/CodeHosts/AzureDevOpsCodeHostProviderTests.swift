import XCTest
@testable import StackConnect

/// Azure DevOps REST 7.1 adapter: Basic auth with an empty user name, the
/// organization check, repositories across projects, builds, pull requests,
/// tags with continuation tokens and commits between tags.
final class AzureDevOpsCodeHostProviderTests: XCTestCase {

    private var transport: StubCodeHostTransport!
    private var sut: AzureDevOpsCodeHostProvider!

    override func setUp() {
        super.setUp()
        transport = StubCodeHostTransport()
        sut = AzureDevOpsCodeHostProvider(token: "azdo-secret", organization: "northwind", transport: transport)
    }

    override func tearDown() {
        transport = nil
        sut = nil
        super.tearDown()
    }

    private func repository(project: String = "Mobile", name: String = "Trailhead") -> CodeRepository {
        CodeRepository(host: .azureDevOps, externalId: "repo-1", fullPath: "northwind/\(project)/\(name)", name: name,
                       defaultBranch: "main", webURL: URL(string: "https://dev.azure.com/northwind/Mobile/_git/Trailhead"),
                       visibility: .private, lastActivityAt: nil, summary: nil)
    }

    // MARK: - Validation

    func testValidationReadsOneProjectWithBasicAuth() async throws {
        transport.on("/northwind/_apis/projects", body: #"{"count":1,"value":[{"id":"p1","name":"Mobile"}]}"#)

        let user = try await sut.currentUser()

        XCTAssertEqual(user.login, "northwind")
        let request = try XCTUnwrap(transport.requests.first)
        let expected = "Basic " + Data(":azdo-secret".utf8).base64EncodedString()
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), expected)
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-TFS-FedAuthRedirect"), "Suppress")
        XCTAssertEqual(request.queryValue("$top"), "1")
        XCTAssertEqual(request.queryValue("api-version"), "7.1")
        XCTAssertTrue(request.url?.absoluteString.hasPrefix("https://dev.azure.com/northwind/_apis/projects") ?? false)
    }

    func testAnUnknownOrganizationIsOrganizationNotFound() async {
        transport.on("/northwind/_apis/projects", status: 404, body: "{}")

        await XCTAssertThrowsCodeHostError(try await sut.currentUser(), .organizationNotFound)
    }

    func testTheSignInPageIsAnInvalidToken() async {
        transport.on("/northwind/_apis/projects", status: 203, headers: ["Content-Type": "text/html"], body: "<html></html>")

        await XCTAssertThrowsCodeHostError(try await sut.currentUser(), .invalidToken)
    }

    func testAnUnacceptedTokenIsInvalidToken() async {
        transport.on("/northwind/_apis/projects", status: 401, body: "")

        await XCTAssertThrowsCodeHostError(try await sut.currentUser(), .invalidToken)
    }

    // MARK: - Repositories

    func testRepositoriesSpanProjectsSkipDisabledAndSortByActivity() async throws {
        transport.on("/northwind/_apis/git/repositories", body: #"""
        {"value":[
          {"id":"r1","name":"Old","defaultBranch":"refs/heads/main","webUrl":"https://dev.azure.com/northwind/Web/_git/Old",
           "project":{"name":"Web","visibility":"private","lastUpdateTime":"2026-01-01T00:00:00Z"}},
          {"id":"r2","name":"Trailhead","defaultBranch":"refs/heads/develop","webUrl":"https://dev.azure.com/northwind/Mobile/_git/Trailhead",
           "project":{"name":"Mobile","visibility":"public","lastUpdateTime":"2026-12-01T00:00:00.1234567Z"}},
          {"id":"r3","name":"Gone","isDisabled":true,"project":{"name":"Mobile"}}
        ]}
        """#)

        let repositories = try await sut.repositories()

        XCTAssertEqual(repositories.map(\.fullPath), ["northwind/Mobile/Trailhead", "northwind/Web/Old"])
        XCTAssertEqual(repositories.first?.defaultBranch, "develop")
        XCTAssertEqual(repositories.first?.visibility, .public)
        XCTAssertEqual(repositories.first?.externalId, "r2")
        XCTAssertNotNil(repositories.first?.lastActivityAt, "seven fractional digits parse")
    }

    // MARK: - Builds

    func testTheLatestBuildIsReadInTheRepositorysProject() async throws {
        transport.on("/northwind/Mosaic Notes/_apis/build/builds", body: #"""
        {"value":[{"id":77,"buildNumber":"20261201.3","status":"completed","result":"succeeded",
          "startTime":"2026-12-01T10:00:00Z","finishTime":"2026-12-01T10:05:00Z","sourceBranch":"refs/heads/main",
          "sourceVersion":"abc","definition":{"name":"Mosaic-CI"},"_links":{"web":{"href":"https://dev.azure.com/b/77"}}}]}
        """#)

        let run = try await sut.latestPipelineRun(in: repository(project: "Mosaic Notes", name: "Mosaic Notes"), branch: nil)

        let unwrapped = try XCTUnwrap(run)
        XCTAssertEqual(unwrapped.name, "Mosaic-CI")
        XCTAssertEqual(unwrapped.status, .succeeded)
        XCTAssertEqual(unwrapped.branch, "main")
        XCTAssertEqual(unwrapped.webURL?.absoluteString, "https://dev.azure.com/b/77")
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertTrue(request.url?.absoluteString.contains("/northwind/Mosaic%20Notes/_apis/build/builds") ?? false)
        XCTAssertEqual(request.queryValue("repositoryId"), "repo-1")
        XCTAssertEqual(request.queryValue("branchName"), "refs/heads/main")
        XCTAssertEqual(request.queryValue("$top"), "1")
    }

    func testBuildStatesMap() {
        func status(_ state: String, _ result: String?) -> CodePipelineStatus {
            AzureDevOpsCodeHostProvider.map(AzureBuild(id: 1, buildNumber: nil, status: state, result: result, queueTime: nil,
                                                       startTime: nil, finishTime: nil, sourceBranch: nil, sourceVersion: nil,
                                                       definition: nil, links: nil)).status
        }
        XCTAssertEqual(status("completed", "failed"), .failed)
        XCTAssertEqual(status("completed", "canceled"), .cancelled)
        XCTAssertEqual(status("inProgress", nil), .running)
        XCTAssertEqual(status("notStarted", nil), .queued)
    }

    // MARK: - Pull requests, tags, commits

    func testPullRequestsLinkToTheRepositoryPage() async throws {
        transport.on("/northwind/Mobile/_apis/git/repositories/repo-1/pullrequests", body: #"""
        {"value":[{"pullRequestId":12,"title":"Release notes","createdBy":{"displayName":"Jordan Avery"},
          "isDraft":false,"sourceRefName":"refs/heads/notes","targetRefName":"refs/heads/main"}]}
        """#)

        let pulls = try await sut.openPullRequests(in: repository())

        let pull = try XCTUnwrap(pulls.first)
        XCTAssertEqual(pull.number, 12)
        XCTAssertEqual(pull.author, "Jordan Avery")
        XCTAssertEqual(pull.sourceBranch, "notes")
        XCTAssertEqual(pull.webURL?.absoluteString, "https://dev.azure.com/northwind/Mobile/_git/Trailhead/pullrequest/12")
        XCTAssertEqual(transport.requests.first?.queryValue("searchCriteria.status"), "active")
    }

    func testTagsFollowTheContinuationToken() async throws {
        transport.on("/northwind/Mobile/_apis/git/repositories/repo-1/refs", query: "continuationToken=next",
                     body: #"{"value":[{"name":"refs/tags/v1.0","objectId":"t1"}]}"#)
        transport.on("/northwind/Mobile/_apis/git/repositories/repo-1/refs", headers: ["x-ms-continuationtoken": "next"],
                     body: #"{"value":[{"name":"refs/tags/v2.0","objectId":"t2","peeledObjectId":"c2"}]}"#)

        let tags = try await sut.tags(in: repository())

        XCTAssertEqual(tags.map(\.name), ["v2.0", "v1.0"])
        XCTAssertEqual(tags.first?.commitSHA, "c2", "an annotated tag's commit")
        XCTAssertEqual(tags.last?.commitSHA, "t1")
        XCTAssertEqual(transport.requests.count, 2)
    }

    func testCommitsBetweenTagsUseCompareVersion() async throws {
        transport.on("/northwind/Mobile/_apis/git/repositories/repo-1/commits", body: #"""
        {"value":[{"commitId":"c1","comment":"Fix crash\n\nDetails","author":{"name":"Jordan","date":"2026-12-01T10:00:00Z"}}]}
        """#)

        let commits = try await sut.commits(in: repository(), since: "v1.0", until: "v2.0")

        XCTAssertEqual(commits.first?.title, "Fix crash")
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.queryValue("searchCriteria.itemVersion.version"), "v2.0")
        XCTAssertEqual(request.queryValue("searchCriteria.compareVersion.version"), "v1.0")
        XCTAssertEqual(request.queryValue("searchCriteria.compareVersion.versionType"), "tag")
    }
}
