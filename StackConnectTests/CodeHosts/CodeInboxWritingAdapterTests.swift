import XCTest
@testable import StackConnect

/// The inbox writes and the feed's lookups of the live adapters (plan
/// `code-repositories-and-feed.md`, phase 6): GitHub mark read / read all /
/// mute, GitLab To-Do done / all done, Azure DevOps without a read state,
/// the 403 mapping, repository lookups by path on the three hosts and the
/// GitHub release by id; plus the polite polling of GitHub's feed reads
/// (`ETag` / `If-None-Match` / 304 and `X-Poll-Interval`). Over stubbed
/// transports, no network.
final class CodeInboxWritingAdapterTests: XCTestCase {

    private var transport: StubCodeHostTransport!

    override func setUp() {
        super.setUp()
        transport = StubCodeHostTransport()
    }

    override func tearDown() {
        transport = nil
        super.tearDown()
    }

    private func item(_ id: String, host: CodeHostKind = .github) -> CodeInboxItem {
        CodeInboxItem(id: id, repositoryPath: "octo/hello", title: "Bump", reason: .reviewRequested, subjectKind: .pullRequest,
                      isUnread: true, updatedAt: nil, target: .pullRequest(number: 1), webURL: nil)
    }

    private func object(of request: URLRequest?) throws -> [String: Any] {
        let data = try XCTUnwrap(request?.httpBody, "no body")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    // MARK: - Capabilities

    func testOnlyGitHubAndGitLabWriteTheInboxAndOnlyGitHubMutes() {
        let factory = LiveCodeHostProviderFactory()
        for host in [CodeHostKind.github, .gitlab, .azureDevOps] {
            let credentials = CodeHostCredentials(host: host, token: "t", instanceURL: URL(string: "https://gitlab.example.com"), organization: "org")
            XCTAssertEqual(factory.makeCapability((any CodeInboxWriting).self, credentials: credentials) != nil, host != .azureDevOps, "\(host)")
            XCTAssertEqual(factory.makeCapability((any CodeInboxMuting).self, credentials: credentials) != nil, host == .github, "\(host)")
            XCTAssertNotNil(factory.makeCapability((any CodeRepositoryLookup).self, credentials: credentials), "\(host)")
            XCTAssertEqual(host.inboxHasReadState, host != .azureDevOps)
            XCTAssertEqual(host.supportsInboxMute, host == .github)
        }
    }

    // MARK: - GitHub

    private var github: GitHubCodeHostProvider {
        var provider = GitHubCodeHostProvider(token: "ghp_secret", transport: transport)
        provider.pollingCache = CodeHostPollingCache()
        return provider
    }

    func testGitHubMarkReadPatchesTheThread() async throws {
        transport.on("/notifications/threads/42", method: "PATCH", status: 205, body: "")

        try await github.markRead(item("42"))

        let request = try XCTUnwrap(transport.requests(to: "/notifications/threads/42").first)
        XCTAssertEqual(request.httpMethod, "PATCH")
        XCTAssertNil(request.httpBody)
    }

    func testGitHubReadAllPutsNotificationsWithLastReadAt() async throws {
        transport.on("/notifications", method: "PUT", status: 202, body: "{\"message\":\"queued\"}")

        try await github.markAllRead()

        let request = try XCTUnwrap(transport.requests(to: "/notifications").first)
        XCTAssertEqual(request.httpMethod, "PUT")
        let sent = try object(of: request)
        XCTAssertEqual(sent["read"] as? Bool, true)
        let lastReadAt = try XCTUnwrap(sent["last_read_at"] as? String)
        XCTAssertNotNil(CodeHostDate.parse(lastReadAt), "An ISO 8601 time")
    }

    func testGitHubMuteIgnoresTheThreadSubscription() async throws {
        transport.on("/notifications/threads/42/subscription", method: "PUT", body: "{\"ignored\":true}")

        try await github.mute(item("42"))

        let request = try XCTUnwrap(transport.requests(to: "/notifications/threads/42/subscription").first)
        XCTAssertEqual(request.httpMethod, "PUT")
        XCTAssertEqual(try object(of: request)["ignored"] as? Bool, true)
    }

    func testGitHubWriteRefusedIsMissingScope() async {
        transport.on("/notifications/threads/42", method: "PATCH", status: 403, body: "{\"message\":\"Resource not accessible\"}")

        do {
            try await github.markRead(item("42"))
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? CodeHostError, .missingScope)
        }
    }

    func testGitHubLooksUpARepositoryAndAReleaseById() async throws {
        transport.on("/repos/trail-dev/trailhead-ios", body: """
        {"id":9,"name":"trailhead-ios","full_name":"trail-dev/trailhead-ios","default_branch":"main","private":false,
         "html_url":"https://github.com/trail-dev/trailhead-ios"}
        """)
        transport.on("/repos/octo/hello/releases/123", body: """
        {"id":123,"tag_name":"2.3.1","name":"Patch","body":"Notes","html_url":"https://github.com/octo/hello/releases/tag/2.3.1"}
        """)

        let repository = try await github.repository(path: "trail-dev/trailhead-ios")
        let release = try await github.release(id: "123", in: CodeHostFixtures.repository(.github, path: "octo/hello"))

        XCTAssertEqual(repository.fullPath, "trail-dev/trailhead-ios")
        XCTAssertEqual(release?.tagName, "2.3.1")
    }

    // MARK: - GitHub polling

    /// Answers in order, recording each request.
    private final class SequencedTransport: CodeHostHTTPTransport, @unchecked Sendable {
        struct Answer {
            let status: Int
            let headers: [String: String]
            let body: String
        }

        private let lock = NSLock()
        private var answers: [Answer]
        private var _requests: [URLRequest] = []
        var requests: [URLRequest] { lock.withLock { _requests } }

        init(_ answers: [Answer]) {
            self.answers = answers
        }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let answer: Answer? = lock.withLock {
                _requests.append(request)
                return answers.isEmpty ? nil : answers.removeFirst()
            }
            guard let answer, let url = request.url else { throw URLError(.fileDoesNotExist) }
            var headers = answer.headers
            headers["Content-Type"] = "application/json"
            let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: headers)!
            return (Data(answer.body.utf8), response)
        }
    }

    private final class Clock: @unchecked Sendable {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
    }

    private let notifications = """
    [{"id":"1","unread":true,"reason":"review_requested","updated_at":"2027-01-15T10:00:00Z",
      "subject":{"title":"Bump","url":"https://api.github.com/repos/octo/hello/pulls/7","type":"PullRequest"},
      "repository":{"full_name":"octo/hello","html_url":"https://github.com/octo/hello"}}]
    """

    private func polledGitHub(_ transport: SequencedTransport, clock: Clock, cache: CodeHostPollingCache) -> GitHubCodeHostProvider {
        var client = CodeHostHTTPClient(host: .github, transport: transport, headers: ["Authorization": "Bearer ghp_secret"])
        client.now = { clock.now }
        var provider = GitHubCodeHostProvider(baseURL: GitHubCodeHostProvider.defaultBaseURL, client: client)
        provider.pollingCache = cache
        return provider
    }

    func testGitHubInboxHonorsThePollIntervalAndTheETag() async throws {
        let transport = SequencedTransport([
            .init(status: 200, headers: ["ETag": "W/\"abc\"", "X-Poll-Interval": "60"], body: notifications),
            .init(status: 304, headers: ["X-Poll-Interval": "120"], body: "")
        ])
        let clock = Clock()
        let sut = polledGitHub(transport, clock: clock, cache: CodeHostPollingCache())

        let first = try await sut.inbox(filter: .unread, viewer: nil, repositories: [])
        XCTAssertEqual(first.map(\.id), ["1"])
        XCTAssertNil(transport.requests.first?.value(forHTTPHeaderField: "If-None-Match"), "No ETag yet")

        clock.now += 30
        let early = try await sut.inbox(filter: .unread, viewer: nil, repositories: [])
        XCTAssertEqual(early.map(\.id), ["1"], "The cached answer")
        XCTAssertEqual(transport.requests.count, 1, "No call before X-Poll-Interval has passed")

        clock.now += 31
        let revalidated = try await sut.inbox(filter: .unread, viewer: nil, repositories: [])
        XCTAssertEqual(revalidated.map(\.id), ["1"], "A 304 returns the cached body")
        XCTAssertEqual(transport.requests.count, 2)
        XCTAssertEqual(transport.requests.last?.value(forHTTPHeaderField: "If-None-Match"), "W/\"abc\"")

        clock.now += 90
        _ = try? await sut.inbox(filter: .unread, viewer: nil, repositories: [])
        XCTAssertEqual(transport.requests.count, 2, "The 304's longer interval (120 s) holds")
    }

    func testAWriteForgetsThePolledAnswers() async throws {
        let transport = SequencedTransport([
            .init(status: 200, headers: ["ETag": "\"a\"", "X-Poll-Interval": "60"], body: notifications),
            .init(status: 205, headers: [:], body: ""),
            .init(status: 200, headers: ["ETag": "\"b\""], body: "[]")
        ])
        let clock = Clock()
        let sut = polledGitHub(transport, clock: clock, cache: CodeHostPollingCache())

        _ = try await sut.inbox(filter: .unread, viewer: nil, repositories: [])
        try await sut.markRead(item("1"))
        let after = try await sut.inbox(filter: .unread, viewer: nil, repositories: [])

        XCTAssertEqual(after, [], "Read again despite the poll interval")
        XCTAssertEqual(transport.requests.count, 3)
        XCTAssertNil(transport.requests.last?.value(forHTTPHeaderField: "If-None-Match"), "The old ETag is gone")
    }

    func testGitHubActivityIsPolledToo() async throws {
        let transport = SequencedTransport([
            .init(status: 200, headers: ["ETag": "\"e\"", "X-Poll-Interval": "60"], body: "[]")
        ])
        let clock = Clock()
        let sut = polledGitHub(transport, clock: clock, cache: CodeHostPollingCache())

        _ = try await sut.activityFeed(viewer: CodeHostUser(login: "octocat"), repositories: [])
        _ = try await sut.activityFeed(viewer: CodeHostUser(login: "octocat"), repositories: [])

        XCTAssertEqual(transport.requests.count, 1)
        XCTAssertEqual(transport.requests.first?.url?.path, "/users/octocat/received_events")
    }

    func testThePollingCacheKeysByTokenNeverStoringIt() {
        let url = URL(string: "https://api.github.com/notifications")!
        let first = CodeHostPollingCache.key(for: url, headers: ["Authorization": "Bearer one"])
        let second = CodeHostPollingCache.key(for: url, headers: ["Authorization": "Bearer two"])

        XCTAssertNotEqual(first, second)
        XCTAssertFalse(first.contains("one"), "Only a digest of the token")
    }

    // MARK: - GitLab

    private var gitlab: GitLabCodeHostProvider {
        GitLabCodeHostProvider(token: "glpat", instanceURL: URL(string: "https://gitlab.example.com")!, transport: transport)
    }

    func testGitLabMarksOneToDoDone() async throws {
        transport.on("/api/v4/todos/7/mark_as_done", method: "POST", status: 201, body: "{\"id\":7,\"state\":\"done\"}")

        try await gitlab.markRead(item("7", host: .gitlab))

        XCTAssertEqual(transport.requests(to: "/api/v4/todos/7/mark_as_done").first?.httpMethod, "POST")
    }

    func testGitLabMarksEveryToDoDone() async throws {
        transport.on("/api/v4/todos/mark_as_done", method: "POST", status: 204, body: "")

        try await gitlab.markAllRead()

        XCTAssertEqual(transport.requests(to: "/api/v4/todos/mark_as_done").first?.httpMethod, "POST")
    }

    func testGitLabReadOnlyTokenIsMissingScope() async {
        transport.on("/api/v4/todos/mark_as_done", method: "POST", status: 403, body: "{\"error\":\"insufficient_scope\"}")

        do {
            try await gitlab.markAllRead()
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? CodeHostError, .missingScope)
        }
    }

    func testGitLabLooksUpAProjectByItsEncodedPath() async throws {
        transport.on("/api/v4/projects/group/sub/name", body: """
        {"id":5,"name":"name","path_with_namespace":"group/sub/name","default_branch":"main","visibility":"public"}
        """)

        let repository = try await gitlab.repository(path: "group/sub/name")

        XCTAssertEqual(repository.externalId, "5")
        let url = try XCTUnwrap(transport.requests.first?.url?.absoluteString)
        XCTAssertTrue(url.hasSuffix("/projects/group%2Fsub%2Fname"), url)
    }

    // MARK: - Azure DevOps

    func testAzureDevOpsLooksUpARepositoryOfAProject() async throws {
        transport.on("/org/Mobile/_apis/git/repositories/Trailhead", body: """
        {"id":"r1","name":"Trailhead","project":{"name":"Mobile"},"defaultBranch":"refs/heads/main"}
        """)
        let sut = AzureDevOpsCodeHostProvider(token: "pat", organization: "org", transport: transport)

        let repository = try await sut.repository(path: "org/Mobile/Trailhead")

        XCTAssertEqual(repository.fullPath, "org/Mobile/Trailhead")
        XCTAssertEqual(repository.externalId, "r1")
    }
}
