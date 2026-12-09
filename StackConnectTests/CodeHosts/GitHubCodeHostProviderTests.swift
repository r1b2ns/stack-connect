import XCTest
@testable import StackConnect

/// GitHub REST v3 adapter: request building (auth, API version, queries),
/// decoding fixtures, `Link` pagination, rate limits and token errors.
final class GitHubCodeHostProviderTests: XCTestCase {

    private var transport: StubCodeHostTransport!
    private var sut: GitHubCodeHostProvider!

    override func setUp() {
        super.setUp()
        transport = StubCodeHostTransport()
        sut = GitHubCodeHostProvider(token: "ghp_secret", transport: transport)
    }

    override func tearDown() {
        transport = nil
        sut = nil
        super.tearDown()
    }

    // MARK: - Validation

    func testCurrentUserSendsTheBearerTokenAndApiVersion() async throws {
        transport.on("/user", body: #"{"login":"octocat","name":"The Octocat","id":1}"#)

        let user = try await sut.currentUser()

        XCTAssertEqual(user, CodeHostUser(login: "octocat", displayName: "The Octocat"))
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://api.github.com/user")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer ghp_secret")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-GitHub-Api-Version"), "2022-11-28")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/vnd.github+json")
        XCTAssertEqual(request.httpMethod, "GET")
    }

    func testAnUnacceptedTokenIsInvalidToken() async {
        transport.on("/user", status: 401, body: #"{"message":"Bad credentials"}"#)

        await XCTAssertThrowsCodeHostError(try await sut.currentUser(), .invalidToken)
    }

    func testAForbiddenAnswerWithRequestsLeftIsAMissingScope() async {
        transport.on("/user", status: 403, headers: ["X-RateLimit-Remaining": "4999"], body: #"{"message":"Resource not accessible by personal access token"}"#)

        await XCTAssertThrowsCodeHostError(try await sut.currentUser(), .missingScope)
    }

    func testAForbiddenAnswerWithNoRequestsLeftIsARateLimitUntilTheReset() async {
        let reset = Int(Date().timeIntervalSince1970) + 600
        transport.on("/user", status: 403, headers: ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "\(reset)"], body: "{}")

        do {
            _ = try await sut.currentUser()
            XCTFail("Expected a rate limit")
        } catch let CodeHostError.rateLimited(retryAfter) {
            let wait = try? XCTUnwrap(retryAfter)
            XCTAssertEqual(wait ?? 0, 600, accuracy: 5)
        } catch {
            XCTFail("Unexpected \(error)")
        }
    }

    func testASecondaryRateLimitHonorsRetryAfter() async {
        transport.on("/user", status: 429, headers: ["Retry-After": "90"], body: "{}")

        await XCTAssertThrowsCodeHostError(try await sut.currentUser(), .rateLimited(retryAfter: 90))
    }

    func testARateLimitMessageSaysHowLongToWait() {
        let message = CodeHostError.rateLimited(retryAfter: 150).message(host: .github)
        XCTAssertTrue(message.contains("GitHub"))
        XCTAssertTrue(message.contains("3"), "150 s rounds up to 3 min: \(message)")
    }

    // MARK: - Repositories

    func testRepositoriesFollowTheLinkHeaderAndSkipArchivedOnes() async throws {
        transport.on("/user/repos", query: "page=2", body: """
        [{"id":3,"name":"tools","full_name":"octo-org/tools","private":false,"visibility":"public","default_branch":"develop","html_url":"https://github.com/octo-org/tools","pushed_at":"2026-11-01T10:00:00Z","archived":false}]
        """)
        transport.on("/user/repos", headers: ["Link": #"<https://api.github.com/user/repos?per_page=100&page=2>; rel="next", <https://api.github.com/user/repos?per_page=100&page=2>; rel="last""#], body: """
        [{"id":1,"name":"hello","full_name":"octocat/hello","private":true,"visibility":"private","default_branch":"main","html_url":"https://github.com/octocat/hello","pushed_at":"2026-12-01T10:00:00Z","description":"Hi","archived":false},
         {"id":2,"name":"old","full_name":"octocat/old","private":true,"default_branch":"main","archived":true}]
        """)

        let repositories = try await sut.repositories()

        XCTAssertEqual(repositories.map(\.fullPath), ["octocat/hello", "octo-org/tools"])
        let first = repositories[0]
        XCTAssertEqual(first.host, .github)
        XCTAssertEqual(first.externalId, "1")
        XCTAssertEqual(first.name, "hello")
        XCTAssertEqual(first.namespace, "octocat")
        XCTAssertEqual(first.defaultBranch, "main")
        XCTAssertEqual(first.visibility, .private)
        XCTAssertEqual(first.summary, "Hi")
        XCTAssertEqual(first.webURL?.absoluteString, "https://github.com/octocat/hello")
        XCTAssertEqual(first.lastActivityAt, ISO8601DateFormatter().date(from: "2026-12-01T10:00:00Z"))
        XCTAssertEqual(repositories[1].visibility, .public)
        XCTAssertEqual(repositories[1].defaultBranch, "develop")
        XCTAssertEqual(transport.requests(to: "/user/repos").count, 2)
        XCTAssertEqual(transport.requests.first?.queryValue("per_page"), "100")
    }

    // MARK: - Actions

    func testLatestRunAsksForTheDefaultBranchAndMapsACompletedSuccess() async throws {
        transport.on("/repos/octocat/hello/actions/runs", body: """
        {"total_count":1,"workflow_runs":[{"id":99,"name":"CI","head_branch":"main","head_sha":"abc","status":"completed","conclusion":"success",
          "run_started_at":"2026-12-01T10:00:00Z","created_at":"2026-12-01T09:59:00Z","updated_at":"2026-12-01T10:05:00Z","html_url":"https://github.com/octocat/hello/actions/runs/99"}]}
        """)

        let run = try await sut.latestPipelineRun(in: CodeHostFixtures.repository(path: "octocat/hello"), branch: nil)

        XCTAssertEqual(transport.requests.first?.queryValue("branch"), "main")
        XCTAssertEqual(transport.requests.first?.queryValue("per_page"), "1")
        XCTAssertEqual(run?.id, "99")
        XCTAssertEqual(run?.state, .completed)
        XCTAssertEqual(run?.conclusion, .succeeded)
        XCTAssertEqual(run?.status, .succeeded)
        XCTAssertEqual(run?.name, "CI")
        XCTAssertEqual(run?.startedAt, ISO8601DateFormatter().date(from: "2026-12-01T10:00:00Z"))
        XCTAssertEqual(run?.finishedAt, ISO8601DateFormatter().date(from: "2026-12-01T10:05:00Z"))
        XCTAssertEqual(run?.webURL?.absoluteString, "https://github.com/octocat/hello/actions/runs/99")
    }

    func testRunStatesMap() {
        func run(_ status: String, _ conclusion: String?) -> CodePipelineStatus {
            GitHubCodeHostProvider.map(GitHubWorkflowRun(id: 1, name: nil, headBranch: nil, headSHA: nil, status: status, conclusion: conclusion,
                                                         runStartedAt: nil, createdAt: nil, updatedAt: nil, htmlURL: nil)).status
        }
        XCTAssertEqual(run("in_progress", nil), .running)
        XCTAssertEqual(run("queued", nil), .queued)
        XCTAssertEqual(run("completed", "failure"), .failed)
        XCTAssertEqual(run("completed", "timed_out"), .failed)
        XCTAssertEqual(run("completed", "cancelled"), .cancelled)
        XCTAssertEqual(run("completed", "skipped"), .skipped)
        XCTAssertEqual(run("completed", "action_required"), .neutral)
    }

    func testNoRunIsNil() async throws {
        transport.on("/repos/octocat/hello/actions/runs", body: #"{"total_count":0,"workflow_runs":[]}"#)

        let run = try await sut.latestPipelineRun(in: CodeHostFixtures.repository(path: "octocat/hello"), branch: "release")

        XCTAssertNil(run)
        XCTAssertEqual(transport.requests.first?.queryValue("branch"), "release")
    }

    // MARK: - Pull requests, tags, commits

    func testOpenPullRequestsDecodeDraftsAndAuthors() async throws {
        transport.on("/repos/octocat/hello/pulls", body: """
        [{"number":42,"title":"Add widget","user":{"login":"hubot"},"created_at":"2026-12-02T08:00:00Z","html_url":"https://github.com/octocat/hello/pull/42","draft":true,"head":{"ref":"feature"},"base":{"ref":"main"}},
         {"number":41,"title":"Fix","user":null,"html_url":"https://github.com/octocat/hello/pull/41"}]
        """)

        let pulls = try await sut.openPullRequests(in: CodeHostFixtures.repository(path: "octocat/hello"))

        XCTAssertEqual(transport.requests.first?.queryValue("state"), "open")
        XCTAssertEqual(pulls.map(\.number), [42, 41])
        XCTAssertEqual(pulls[0].author, "hubot")
        XCTAssertTrue(pulls[0].isDraft)
        XCTAssertEqual(pulls[0].sourceBranch, "feature")
        XCTAssertEqual(pulls[0].targetBranch, "main")
        XCTAssertFalse(pulls[1].isDraft)
        XCTAssertNil(pulls[1].author)
    }

    func testTagsKeepTheirCommit() async throws {
        transport.on("/repos/octocat/hello/tags", body: #"[{"name":"v1.2.0","commit":{"sha":"c0ffee"}},{"name":"v1.1.0","commit":{"sha":"beef"}}]"#)

        let tags = try await sut.tags(in: CodeHostFixtures.repository(path: "octocat/hello"))

        XCTAssertEqual(tags, [CodeTag(name: "v1.2.0", commitSHA: "c0ffee", date: nil), CodeTag(name: "v1.1.0", commitSHA: "beef", date: nil)])
    }

    func testCommitsBetweenTagsUseCompareNewestFirst() async throws {
        transport.on("/repos/octocat/hello/compare/v1.1.0...v1.2.0", body: """
        {"commits":[{"sha":"a1","commit":{"message":"First\\n\\nBody","author":{"name":"Ada","date":"2026-11-01T00:00:00Z"}},"html_url":"https://github.com/c/a1"},
                    {"sha":"b2","commit":{"message":"Second","author":{"name":"Bob","date":"2026-11-02T00:00:00Z"}}}]}
        """)

        let commits = try await sut.commits(in: CodeHostFixtures.repository(path: "octocat/hello"), since: "v1.1.0", until: "v1.2.0")

        XCTAssertEqual(commits.map(\.sha), ["b2", "a1"])
        XCTAssertEqual(commits.last?.title, "First")
        XCTAssertEqual(commits.last?.author, "Ada")
    }

    func testCommitsWithoutASinceTagListTheBranch() async throws {
        transport.on("/repos/octocat/hello/commits", body: #"[{"sha":"z9","commit":{"message":"Latest","author":{"name":"Zoe"}}}]"#)

        let commits = try await sut.commits(in: CodeHostFixtures.repository(path: "octocat/hello"), since: nil, until: nil)

        XCTAssertEqual(commits.map(\.sha), ["z9"])
        XCTAssertEqual(transport.requests.first?.queryValue("sha"), "main")
    }

    func testAnUnreadableAnswerIsInvalidResponse() async {
        transport.on("/user", body: "<html>nope</html>")

        await XCTAssertThrowsCodeHostError(try await sut.currentUser(), .invalidResponse)
    }

    func testOfflineIsMappedFromURLError() async {
        let offline = GitHubCodeHostProvider(token: "t", transport: FailingCodeHostTransport(error: URLError(.notConnectedToInternet)))

        await XCTAssertThrowsCodeHostError(try await offline.currentUser(), .offline)
    }
}

// MARK: - Assertion

func XCTAssertThrowsCodeHostError<T>(
    _ expression: @autoclosure () async throws -> T,
    _ expected: CodeHostError,
    file: StaticString = #filePath,
    line: UInt = #line
) async {
    do {
        _ = try await expression()
        XCTFail("Expected \(expected), nothing was thrown", file: file, line: line)
    } catch let error as CodeHostError {
        XCTAssertEqual(error, expected, file: file, line: line)
    } catch {
        XCTFail("Expected \(expected), got \(error)", file: file, line: line)
    }
}
