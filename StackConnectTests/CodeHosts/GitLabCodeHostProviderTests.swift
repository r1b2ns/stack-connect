import XCTest
@testable import StackConnect

/// GitLab REST v4 adapter: `PRIVATE-TOKEN`, gitlab.com and self-managed
/// instances, nested group paths, `Link` and `X-Next-Page` pagination,
/// pipeline details, merge requests, tags and token / instance errors.
final class GitLabCodeHostProviderTests: XCTestCase {

    private var transport: StubCodeHostTransport!

    override func setUp() {
        super.setUp()
        transport = StubCodeHostTransport()
    }

    override func tearDown() {
        transport = nil
        super.tearDown()
    }

    private func makeSUT(instance: String = "https://gitlab.com") -> GitLabCodeHostProvider {
        GitLabCodeHostProvider(token: "glpat-secret", instanceURL: URL(string: instance)!, transport: transport)
    }

    private let project = #"""
    {"id":42,"name":"trailhead-android","path_with_namespace":"northwind/mobile/trailhead-android",
     "default_branch":"main","web_url":"https://gitlab.com/northwind/mobile/trailhead-android",
     "visibility":"internal","last_activity_at":"2026-12-01T10:00:00.123Z","description":"Android app"}
    """#

    // MARK: - Validation

    func testCurrentUserSendsThePrivateTokenToGitLabDotCom() async throws {
        transport.on("/api/v4/user", body: #"{"username":"mateus","name":"Mateus R"}"#)

        let user = try await makeSUT().currentUser()

        XCTAssertEqual(user, CodeHostUser(login: "mateus", displayName: "Mateus R"))
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://gitlab.com/api/v4/user")
        XCTAssertEqual(request.value(forHTTPHeaderField: "PRIVATE-TOKEN"), "glpat-secret")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
    }

    func testASelfManagedInstanceKeepsItsPath() async throws {
        transport.on("/gitlab/api/v4/user", body: #"{"username":"mateus"}"#)

        _ = try await makeSUT(instance: "https://git.example.com/gitlab").currentUser()

        XCTAssertEqual(transport.requests.first?.url?.absoluteString, "https://git.example.com/gitlab/api/v4/user")
    }

    func testAnUnacceptedTokenIsInvalidToken() async {
        transport.on("/api/v4/user", status: 401, body: #"{"message":"401 Unauthorized"}"#)

        await XCTAssertThrowsCodeHostError(try await makeSUT().currentUser(), .invalidToken)
    }

    func testANotFoundAnswerMeansNoGitLabAtThatAddress() async {
        transport.on("/api/v4/user", status: 404, body: "{}")

        await XCTAssertThrowsCodeHostError(try await makeSUT().currentUser(), .instanceNotFound)
    }

    func testANonJSONAnswerMeansNoGitLabAtThatAddress() async {
        transport.on("/api/v4/user", headers: ["Content-Type": "text/html"], body: "<html>Welcome</html>")

        await XCTAssertThrowsCodeHostError(try await makeSUT().currentUser(), .instanceNotFound)
    }

    func testAnUnreachableHostMeansNoGitLabAtThatAddress() async {
        let sut = GitLabCodeHostProvider(token: "t", instanceURL: URL(string: "https://nowhere.example")!,
                                         transport: FailingCodeHostTransport(error: URLError(.cannotFindHost)))

        await XCTAssertThrowsCodeHostError(try await sut.currentUser(), .instanceNotFound)
    }

    func testARateLimitReadsGitLabsResetHeader() async {
        let reset = Int(Date().timeIntervalSince1970) + 120
        transport.on("/api/v4/user", status: 429, headers: ["RateLimit-Reset": "\(reset)"], body: "{}")

        do {
            _ = try await makeSUT().currentUser()
            XCTFail("Expected a rate limit")
        } catch let CodeHostError.rateLimited(retryAfter) {
            XCTAssertEqual(retryAfter ?? 0, 120, accuracy: 5)
        } catch {
            XCTFail("Unexpected \(error)")
        }
    }

    // MARK: - Projects

    func testProjectsMapNestedPathsAndVisibility() async throws {
        transport.on("/api/v4/projects", body: "[\(project)]")

        let repositories = try await makeSUT().repositories()

        let repository = try XCTUnwrap(repositories.first)
        XCTAssertEqual(repository.host, .gitlab)
        XCTAssertEqual(repository.externalId, "42")
        XCTAssertEqual(repository.fullPath, "northwind/mobile/trailhead-android")
        XCTAssertEqual(repository.namespace, "northwind/mobile")
        XCTAssertEqual(repository.name, "trailhead-android")
        XCTAssertEqual(repository.defaultBranch, "main")
        XCTAssertEqual(repository.visibility, .internal)
        XCTAssertEqual(repository.summary, "Android app")
        XCTAssertNotNil(repository.lastActivityAt)
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.queryValue("membership"), "true")
        XCTAssertEqual(request.queryValue("archived"), "false")
        XCTAssertEqual(request.queryValue("order_by"), "last_activity_at")
        XCTAssertEqual(request.queryValue("per_page"), "100")
    }

    func testProjectsFollowTheLinkHeader() async throws {
        transport.on("/api/v4/projects", query: "page=2", body: "[\(project.replacingOccurrences(of: "\"id\":42", with: "\"id\":43"))]")
        transport.on("/api/v4/projects", headers: ["Link": #"<https://gitlab.com/api/v4/projects?page=2&per_page=100>; rel="next""#], body: "[\(project)]")

        let repositories = try await makeSUT().repositories()

        XCTAssertEqual(repositories.map(\.externalId), ["42", "43"])
        XCTAssertEqual(transport.requests.count, 2)
    }

    func testProjectsFallBackToXNextPage() async throws {
        transport.on("/api/v4/projects", query: "page=2", body: "[\(project.replacingOccurrences(of: "\"id\":42", with: "\"id\":43"))]")
        transport.on("/api/v4/projects", headers: ["X-Next-Page": "2"], body: "[\(project)]")

        let repositories = try await makeSUT().repositories()

        XCTAssertEqual(repositories.map(\.externalId), ["42", "43"])
        XCTAssertEqual(transport.requests.last?.queryValue("page"), "2")
        XCTAssertEqual(transport.requests.last?.queryValue("membership"), "true", "keeps the other parameters")
    }

    func testAnEmptyXNextPageEndsThePagination() {
        let url = URL(string: "https://gitlab.com/api/v4/projects?per_page=100")!
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["X-Next-Page": ""])!

        XCTAssertNil(GitLabCodeHostProvider.nextPageURL(after: url, response: response))
    }

    // MARK: - Pipelines

    func testTheLatestPipelineReadsItsDetailForTimes() async throws {
        transport.on("/api/v4/projects/42/pipelines/901", body: #"""
        {"id":901,"ref":"main","sha":"abc","status":"failed","web_url":"https://gitlab.com/p/-/pipelines/901",
         "created_at":"2026-12-01T10:00:00Z","started_at":"2026-12-01T10:01:00Z","finished_at":"2026-12-01T10:09:00Z"}
        """#)
        transport.on("/api/v4/projects/42/pipelines", body: #"[{"id":901,"ref":"main","sha":"abc","status":"failed"}]"#)
        let repository = CodeHostFixtures.repository(.gitlab, path: "northwind/mobile/trailhead-android", id: "42")

        let run = try await makeSUT().latestPipelineRun(in: repository, branch: nil)

        let unwrapped = try XCTUnwrap(run)
        XCTAssertEqual(unwrapped.id, "901")
        XCTAssertEqual(unwrapped.status, .failed)
        XCTAssertEqual(unwrapped.branch, "main")
        XCTAssertNotNil(unwrapped.startedAt)
        XCTAssertNotNil(unwrapped.finishedAt)
        let list = try XCTUnwrap(transport.requests(to: "/api/v4/projects/42/pipelines").first)
        XCTAssertEqual(list.queryValue("ref"), "main")
        XCTAssertEqual(list.queryValue("per_page"), "1")
    }

    func testNoPipelineIsNil() async throws {
        transport.on("/api/v4/projects/42/pipelines", body: "[]")

        let run = try await makeSUT().latestPipelineRun(in: CodeHostFixtures.repository(.gitlab, id: "42"), branch: "develop")

        XCTAssertNil(run)
        XCTAssertEqual(transport.requests.first?.queryValue("ref"), "develop")
    }

    func testPipelineStatusesMap() {
        func status(_ raw: String) -> CodePipelineStatus {
            GitLabCodeHostProvider.map(GitLabPipeline(id: 1, name: nil, ref: nil, sha: nil, status: raw, webURL: nil,
                                                       createdAt: nil, startedAt: nil, finishedAt: nil)).status
        }
        XCTAssertEqual(status("success"), .succeeded)
        XCTAssertEqual(status("failed"), .failed)
        XCTAssertEqual(status("running"), .running)
        XCTAssertEqual(status("pending"), .queued)
        XCTAssertEqual(status("canceled"), .cancelled)
    }

    // MARK: - Merge requests, tags

    func testOpenMergeRequestsMapDraftsAndBranches() async throws {
        transport.on("/api/v4/projects/42/merge_requests", body: #"""
        [{"iid":7,"title":"Draft: Material 3","author":{"username":"mateus"},"created_at":"2026-12-01T10:00:00Z",
          "web_url":"https://gitlab.com/p/-/merge_requests/7","draft":true,"source_branch":"m3","target_branch":"main"},
         {"iid":8,"title":"Fix","web_url":"https://gitlab.com/p/-/merge_requests/8","work_in_progress":false}]
        """#)

        let pulls = try await makeSUT().openPullRequests(in: CodeHostFixtures.repository(.gitlab, id: "42"))

        XCTAssertEqual(pulls.map(\.number), [7, 8])
        XCTAssertEqual(pulls.first?.isDraft, true)
        XCTAssertEqual(pulls.first?.author, "mateus")
        XCTAssertEqual(pulls.first?.sourceBranch, "m3")
        XCTAssertEqual(pulls.last?.isDraft, false)
        XCTAssertEqual(transport.requests.first?.queryValue("state"), "opened")
    }

    func testTagsCarryTheirCommitDate() async throws {
        transport.on("/api/v4/projects/42/repository/tags", body: #"""
        [{"name":"v3.1.0","commit":{"id":"abc","committed_date":"2026-11-20T08:00:00.000+01:00"}}]
        """#)

        let tags = try await makeSUT().tags(in: CodeHostFixtures.repository(.gitlab, id: "42"))

        XCTAssertEqual(tags.map(\.name), ["v3.1.0"])
        XCTAssertEqual(tags.first?.commitSHA, "abc")
        XCTAssertNotNil(tags.first?.date)
    }

    func testCommitsBetweenTagsUseCompare() async throws {
        transport.on("/api/v4/projects/42/repository/compare", body: #"""
        {"commits":[{"id":"1","title":"First"},{"id":"2","title":"Second"}]}
        """#)

        let commits = try await makeSUT().commits(in: CodeHostFixtures.repository(.gitlab, id: "42"), since: "v1", until: "v2")

        XCTAssertEqual(commits.map(\.sha), ["2", "1"], "newest first")
        XCTAssertEqual(transport.requests.first?.queryValue("from"), "v1")
        XCTAssertEqual(transport.requests.first?.queryValue("to"), "v2")
    }
}
