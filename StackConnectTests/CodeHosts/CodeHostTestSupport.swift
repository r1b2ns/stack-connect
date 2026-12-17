import Foundation
@testable import StackConnect

// MARK: - HTTP stub

/// A `CodeHostHTTPTransport` answering from fixtures, keyed by URL path (the
/// first route whose path matches, optionally with a query fragment), and
/// recording every request. No network.
final class StubCodeHostTransport: CodeHostHTTPTransport, @unchecked Sendable {

    struct Route {
        let path: String
        /// Matched only when the request's query contains it.
        let queryContains: String?
        /// Matched only for this HTTP method (any when `nil`).
        var method: String? = nil
        let status: Int
        let headers: [String: String]
        let body: String
        /// Matched only when the request's body contains it.
        var bodyContains: String? = nil
    }

    private let lock = NSLock()
    private var routes: [Route] = []
    private var _requests: [URLRequest] = []

    var requests: [URLRequest] {
        lock.withLock { _requests }
    }

    func on(_ path: String, query: String? = nil, method: String? = nil, status: Int = 200, headers: [String: String] = [:], body: String,
            bodyContains: String? = nil) {
        lock.withLock {
            routes.append(Route(path: path, queryContains: query, method: method, status: status, headers: headers, body: body,
                                bodyContains: bodyContains))
        }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url else { throw URLError(.badURL) }
        let route: Route? = lock.withLock {
            _requests.append(request)
            return routes.first { route in
                guard url.path == route.path else { return false }
                if let method = route.method, method != (request.httpMethod ?? "GET") { return false }
                if let fragment = route.bodyContains {
                    let sent = request.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""
                    guard sent.contains(fragment) else { return false }
                }
                guard let fragment = route.queryContains else { return true }
                return (url.query ?? "").removingPercentEncoding?.contains(fragment) ?? false
            }
        }
        guard let route else {
            throw URLError(.fileDoesNotExist)
        }
        var headers = route.headers
        if headers["Content-Type"] == nil { headers["Content-Type"] = "application/json; charset=utf-8" }
        let response = HTTPURLResponse(url: url, statusCode: route.status, httpVersion: "HTTP/1.1", headerFields: headers)!
        return (Data(route.body.utf8), response)
    }

    /// Every request whose path is `path`.
    func requests(to path: String) -> [URLRequest] {
        requests.filter { $0.url?.path == path }
    }
}

/// A transport that fails every request with `error`.
struct FailingCodeHostTransport: CodeHostHTTPTransport {
    let error: Error

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        throw error
    }
}

extension URLRequest {
    func queryValue(_ name: String) -> String? {
        guard let url, let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        return components.queryItems?.first { $0.name == name }?.value
    }
}

// MARK: - Provider mock

/// `CodeHostProviding` with scripted answers and call counts.
final class MockCodeHostProvider: CodeHostProviding, CodeClosedPullRequestReading, @unchecked Sendable {

    let host: CodeHostKind
    var user: Result<CodeHostUser, CodeHostError>
    var repositoriesResult: Result<[CodeRepository], CodeHostError> = .success([])
    var runs: [String: Result<CodePipelineRun?, CodeHostError>] = [:]
    var pullRequests: [String: Result<[CodePullRequest], CodeHostError>] = [:]
    var tagsResult: Result<[CodeTag], CodeHostError> = .success([])
    /// Keyed by `"<since>...<until>"` (empty for `nil`); missing ⇒ no commits.
    var commitsByRange: [String: Result<[CodeCommit], CodeHostError>] = [:]
    /// Overrides the count derived from `pullRequests` (e.g. a "100+").
    var pullRequestCounts: [String: Result<CodePullRequestCount, CodeHostError>] = [:]
    /// Each `latestPipelineRun` waits this long first (concurrency tests).
    var runDelayNanoseconds: UInt64 = 0
    private(set) var repositoriesCalls = 0
    private(set) var runCalls = 0
    private let lock = NSLock()
    private var _inFlightRuns = 0
    private var _maxInFlightRuns = 0
    private var _pullRequestCountCalls = 0
    private var _openPullRequestsCalls = 0
    /// The most `latestPipelineRun` calls running at once.
    var maxInFlightRuns: Int { lock.withLock { _maxInFlightRuns } }
    var pullRequestCountCalls: Int { lock.withLock { _pullRequestCountCalls } }
    var openPullRequestsCalls: Int { lock.withLock { _openPullRequestsCalls } }
    private(set) var tagsCalls = 0
    private(set) var commitsCalls: [String] = []
    private var _runRefs: [CodeRef?] = []
    /// The ref of every `latestPipelineRun(in:ref:)` call, in order.
    var runRefs: [CodeRef?] { lock.withLock { _runRefs } }

    init(host: CodeHostKind, user: Result<CodeHostUser, CodeHostError> = .success(CodeHostUser(login: "octocat", displayName: "The Octocat"))) {
        self.host = host
        self.user = user
    }

    func currentUser() async throws -> CodeHostUser {
        try user.get()
    }

    func repositories() async throws -> [CodeRepository] {
        repositoriesCalls += 1
        return try repositoriesResult.get()
    }

    func latestPipelineRun(in repository: CodeRepository, ref: CodeRef?) async throws -> CodePipelineRun? {
        lock.withLock { _runRefs.append(ref) }
        return try await latestPipelineRun(in: repository, branch: ref?.name)
    }

    func latestPipelineRun(in repository: CodeRepository, branch: String?) async throws -> CodePipelineRun? {
        lock.withLock {
            runCalls += 1
            _inFlightRuns += 1
            _maxInFlightRuns = max(_maxInFlightRuns, _inFlightRuns)
        }
        defer { lock.withLock { _inFlightRuns -= 1 } }
        if runDelayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: runDelayNanoseconds)
        }
        return try (runs[repository.id] ?? .success(nil)).get()
    }

    func openPullRequests(in repository: CodeRepository) async throws -> [CodePullRequest] {
        lock.withLock { _openPullRequestsCalls += 1 }
        return try (pullRequests[repository.id] ?? .success([])).get()
    }

    /// The Closed chip's list, by repository id; missing ⇒ the read fails
    /// (no Closed chip).
    var closedPullRequests: [String: Result<[CodePullRequest], CodeHostError>] = [:]

    func recentlyClosedPullRequests(in repository: CodeRepository) async throws -> [CodePullRequest] {
        try (closedPullRequests[repository.id] ?? .failure(.notFound)).get()
    }

    func openPullRequestCount(in repository: CodeRepository) async throws -> CodePullRequestCount {
        lock.withLock { _pullRequestCountCalls += 1 }
        if let count = pullRequestCounts[repository.id] { return try count.get() }
        return .page(count: try (pullRequests[repository.id] ?? .success([])).get().count)
    }

    func tags(in repository: CodeRepository) async throws -> [CodeTag] {
        tagsCalls += 1
        return try tagsResult.get()
    }

    func commits(in repository: CodeRepository, since sinceTag: String?, until untilTag: String?) async throws -> [CodeCommit] {
        let key = "\(sinceTag ?? "")...\(untilTag ?? "")"
        commitsCalls.append(key)
        return try (commitsByRange[key] ?? .success([])).get()
    }

    // MARK: Discovery (conformances in `CodeRepositoryExtrasTestSupport.swift`)

    var extrasResult: Result<CodeRepositoryExtras, CodeHostError> = .success(.empty)
    var readmeResult: Result<CodeReadme?, CodeHostError> = .success(nil)
    /// Keyed by cursor (`""` for the first page); missing ⇒ an empty last page.
    var releasePages: [String: Result<CodePage<CodeRelease>, CodeHostError>] = [:]
    /// The answer of every `release(tag:in:)` call.
    var releaseByTagResult: Result<CodeRelease?, CodeHostError> = .success(nil)
    var contributorsResult: Result<[CodeContributor], CodeHostError> = .success([])
    var starredResult: Result<[CodeDiscoveredRepository], CodeHostError> = .success([])
    var watchedResult: Result<[CodeDiscoveredRepository], CodeHostError> = .success([])
    /// Keyed by `"<query>|<sort>|<cursor>"` (empty cursor for the first
    /// page); missing ⇒ an empty last page.
    var searchPages: [String: Result<CodePage<CodeDiscoveredRepository>, CodeHostError>] = [:]
    /// Each search waits this long first (cancellation tests).
    var searchDelayNanoseconds: UInt64 = 0
    private var _watchedKnown: [[CodeRepository]] = []
    /// The `known` repositories of every `watchedRepositories(among:)` call.
    var watchedKnown: [[CodeRepository]] { lock.withLock { _watchedKnown } }

    func recordWatchedKnown(_ known: [CodeRepository]) {
        lock.withLock { _watchedKnown.append(known) }
    }
    /// `repository(path:)` answers, keyed by path; missing ⇒ `.notFound`
    /// (as if the provider had no lookup).
    var lookupResults: [String: Result<CodeRepository, CodeHostError>] = [:]
    private var _discoveryCalls: [String] = []
    /// "extras", "readme", "lookup:<path>", "releases@<cursor>", "release:<tag>", "contributors",
    /// "starred", "watched", "search:<query>|<sort>|<cursor>", in order.
    var discoveryCalls: [String] { lock.withLock { _discoveryCalls } }

    func recordDiscoveryCall(_ call: String) {
        lock.withLock { _discoveryCalls.append(call) }
    }

    // MARK: Today

    /// Keyed by `CodeRepository.id`; missing ⇒ no runs.
    var recentRuns: [String: Result<[CodePipelineRun], CodeHostError>] = [:]
    /// Keyed by run id; missing ⇒ `nil` (gone).
    var runsById: [String: Result<CodePipelineRun?, CodeHostError>] = [:]
    /// Keyed by run id; missing ⇒ no jobs.
    var jobsByRun: [String: Result<[CodePipelineJob], CodeHostError>] = [:]
    /// Keyed by job id; missing ⇒ no log.
    var excerpts: [String: Result<String?, CodeHostError>] = [:]
    private var _recentRunsCalls: [String] = []
    private var _runByIdCalls: [String] = []
    private var _jobsCalls: [String] = []
    private var _excerptCalls: [String] = []
    var recentRunsCalls: [String] { lock.withLock { _recentRunsCalls } }
    var runByIdCalls: [String] { lock.withLock { _runByIdCalls } }
    var jobsCalls: [String] { lock.withLock { _jobsCalls } }
    var excerptCalls: [String] { lock.withLock { _excerptCalls } }
    private(set) var lastRecentRunsSince: Date?

    func recentPipelineRuns(in repository: CodeRepository, since: Date) async throws -> [CodePipelineRun] {
        lock.withLock {
            _recentRunsCalls.append(repository.id)
            lastRecentRunsSince = since
        }
        return try (recentRuns[repository.id] ?? .success([])).get()
    }

    func pipelineRun(id: String, in repository: CodeRepository) async throws -> CodePipelineRun? {
        lock.withLock { _runByIdCalls.append(id) }
        return try (runsById[id] ?? .success(nil)).get()
    }

    func pipelineJobs(of run: CodePipelineRun, in repository: CodeRepository) async throws -> [CodePipelineJob] {
        lock.withLock { _jobsCalls.append(run.id) }
        return try (jobsByRun[run.id] ?? .success([])).get()
    }

    func failingLogExcerpt(of job: CodePipelineJob, in repository: CodeRepository) async throws -> String? {
        lock.withLock { _excerptCalls.append(job.id) }
        return try (excerpts[job.id] ?? .success(nil)).get()
    }

    // MARK: Today, activity

    /// Keyed by `CodeRepository.id`; missing ⇒ none.
    var commentsByRepository: [String: Result<[CodeComment], CodeHostError>] = [:]
    /// Keyed by `CodeRepository.id`; missing ⇒ none.
    var eventsByRepository: [String: Result<[CodeActivityEvent], CodeHostError>] = [:]
    private var _commentsSince: [String: Date] = [:]
    private var _eventsSince: [String: Date] = [:]
    private var _commentsPullRequests: [String: [Int]] = [:]
    /// The `since` of the last call, by repository id.
    var commentsSince: [String: Date] { lock.withLock { _commentsSince } }
    var eventsSince: [String: Date] { lock.withLock { _eventsSince } }
    /// The pull request numbers handed to the last comments call, by
    /// repository id.
    var commentsPullRequests: [String: [Int]] { lock.withLock { _commentsPullRequests } }

    func pullRequestComments(in repository: CodeRepository, since: Date, pullRequests: [CodePullRequest]) async throws -> [CodeComment] {
        lock.withLock {
            _commentsSince[repository.id] = since
            _commentsPullRequests[repository.id] = pullRequests.map(\.number)
        }
        return try (commentsByRepository[repository.id] ?? .success([])).get()
    }

    func activity(in repository: CodeRepository, since: Date) async throws -> [CodeActivityEvent] {
        lock.withLock { _eventsSince[repository.id] = since }
        return try (eventsByRepository[repository.id] ?? .success([])).get()
    }
}

/// Hands out `provider` and records the credentials it was asked for.
final class MockCodeHostProviderFactory: CodeHostProviderMaking, @unchecked Sendable {
    let provider: MockCodeHostProvider
    private(set) var requestedCredentials: [CodeHostCredentials] = []

    init(provider: MockCodeHostProvider) {
        self.provider = provider
    }

    func makeProvider(credentials: CodeHostCredentials) -> any CodeHostProviding {
        requestedCredentials.append(credentials)
        return provider
    }
}

// MARK: - Fixtures

enum CodeHostFixtures {

    static func repository(_ host: CodeHostKind = .github, path: String = "octo/hello", id: String = "1",
                           branch: String? = "main", visibility: CodeRepositoryVisibility = .private) -> CodeRepository {
        CodeRepository(
            host: host,
            externalId: id,
            fullPath: path,
            name: String(path.split(separator: "/").last ?? ""),
            defaultBranch: branch,
            webURL: URL(string: "https://example.com/\(path)"),
            visibility: visibility,
            lastActivityAt: Date(timeIntervalSince1970: 1_700_000_000),
            summary: nil
        )
    }

    static func run(_ status: CodePipelineConclusion? = .succeeded, state: CodePipelineState = .completed) -> CodePipelineRun {
        CodePipelineRun(id: "run-1", name: "CI", branch: "main", commitSHA: "abc", state: state, conclusion: status,
                        rawStatus: status?.rawValue ?? state.rawValue, startedAt: nil, finishedAt: nil,
                        webURL: URL(string: "https://example.com/run/1"))
    }

    static func pull(_ number: Int, draft: Bool = false) -> CodePullRequest {
        CodePullRequest(number: number, title: "PR \(number)", author: "octocat", createdAt: nil,
                        webURL: URL(string: "https://example.com/pull/\(number)"), isDraft: draft,
                        sourceBranch: "feature", targetBranch: "main")
    }

    static func account(_ provider: ProviderType = .github, id: String = "code.1", scope: [String]? = nil) -> AccountModel {
        AccountModel(id: id, name: "Octo", providerType: provider, appsBundles: scope, authMethod: .accessToken)
    }
}
