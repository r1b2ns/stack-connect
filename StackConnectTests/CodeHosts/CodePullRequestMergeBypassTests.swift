import XCTest
@testable import StackConnect

/// A transport answering each method + path with its queued answers in
/// order (the last one repeats): an asynchronous merge followed until it
/// ends.
private final class SequencedCodeHostTransport: CodeHostHTTPTransport, @unchecked Sendable {

    private struct Answer {
        let status: Int
        let body: String
    }

    private let lock = NSLock()
    private var answers: [String: [Answer]] = [:]
    private var _requests: [URLRequest] = []

    var requests: [URLRequest] { lock.withLock { _requests } }

    func on(_ method: String, _ path: String, status: Int = 200, body: String) {
        lock.withLock { answers["\(method) \(path)", default: []].append(Answer(status: status, body: body)) }
    }

    func requests(_ method: String, _ path: String) -> [URLRequest] {
        requests.filter { $0.httpMethod == method && $0.url?.path == path }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url else { throw URLError(.badURL) }
        let answer: Answer? = lock.withLock {
            _requests.append(request)
            let key = "\(request.httpMethod ?? "GET") \(url.path)"
            guard var queue = answers[key], let first = queue.first else { return nil }
            if queue.count > 1 {
                queue.removeFirst()
                answers[key] = queue
            }
            return first
        }
        guard let answer else { throw URLError(.fileDoesNotExist) }
        let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json; charset=utf-8"])!
        return (Data(answer.body.utf8), response)
    }
}

/// Merging without waiting for the requirements (bypass rules): GitHub's
/// detection (GraphQL `viewerCanMergeAsAdmin`, rulesets
/// `current_user_can_bypass`) and its asynchronous merge followed until it
/// ends; Azure DevOps' `bypassPolicy` / `bypassReason`; GitLab never.
final class CodePullRequestMergeBypassAdapterTests: XCTestCase {

    private let repository = CodeHostFixtures.repository(path: "octocat/hello")
    private let mergeAsync = "/repos/octocat/hello/pulls/128/merge-async"

    private func body(of request: URLRequest?) throws -> [String: Any] {
        let data = try XCTUnwrap(request?.httpBody, "no body")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func github(_ transport: CodeHostHTTPTransport, baseURL: URL = GitHubCodeHostProvider.defaultBaseURL,
                        polls: Int = 3) -> GitHubCodeHostProvider {
        var provider = GitHubCodeHostProvider(token: "ghp_secret", baseURL: baseURL, transport: transport)
        provider.mergeStatusPollDelays = Array(repeating: .zero, count: polls)
        return provider
    }

    private func detail() -> CodePullRequestDetail {
        var detail = CodePullRequestReviewModelTests.detail()
        detail.deletesSourceBranchByDefault = false
        detail.bypassesMergeRules = true
        return detail
    }

    private func bypassOptions(_ method: CodeMergeMethod = .squash, delete: Bool = false) -> CodeMergeOptions {
        CodeMergeOptions(method: method, title: "Tags (#128)", message: "Body", deleteSourceBranch: delete, expectedHeadSHA: "head",
                         bypassRules: true)
    }

    private func mergeError(_ provider: GitHubCodeHostProvider, options: CodeMergeOptions? = nil) async -> Error? {
        do {
            try await provider.merge(detail(), options: options ?? bypassOptions(), in: repository)
            return nil
        } catch {
            return error
        }
    }

    // MARK: - GitHub merge

    func testABypassMergeGoesThroughTheAsynchronousMergeAndFollowsItUntilMerged() async throws {
        let transport = SequencedCodeHostTransport()
        transport.on("PUT", mergeAsync, status: 202, body: #"{"uuid":"req-1","status":"pending"}"#)
        transport.on("GET", "\(mergeAsync)/req-1", body: #"{"uuid":"req-1","status":"pending"}"#)
        transport.on("GET", "\(mergeAsync)/req-1", body: #"{"uuid":"req-1","status":"merged","merge_commit_oid":"abc"}"#)
        transport.on("DELETE", "/repos/octocat/hello/git/refs/heads/feature/tags", status: 204, body: "")

        try await github(transport).merge(detail(), options: bypassOptions(delete: true), in: repository)

        let sent = try body(of: transport.requests("PUT", mergeAsync).first)
        XCTAssertEqual(sent["bypass_rules"] as? Bool, true)
        XCTAssertEqual(sent["merge_action"] as? String, "direct_merge")
        XCTAssertEqual(sent["sha"] as? String, "head")
        XCTAssertEqual(sent["merge_method"] as? String, "squash")
        XCTAssertEqual(sent["commit_title"] as? String, "Tags (#128)")
        XCTAssertEqual(sent["commit_message"] as? String, "Body")
        XCTAssertEqual(transport.requests("GET", "\(mergeAsync)/req-1").count, 2, "pending, then merged")
        XCTAssertTrue(transport.requests("PUT", "/repos/octocat/hello/pulls/128/merge").isEmpty, "Never the synchronous merge")
        XCTAssertEqual(transport.requests("DELETE", "/repos/octocat/hello/git/refs/heads/feature/tags").count, 1,
                       "Merged: the branch is deleted as asked")
    }

    func testAFailedAsynchronousMergeThrowsGitHubsMessage() async {
        let transport = SequencedCodeHostTransport()
        transport.on("PUT", mergeAsync, status: 202, body: #"{"uuid":"req-2"}"#)
        transport.on("GET", "\(mergeAsync)/req-2", body: #"{"status":"pending"}"#)
        transport.on("GET", "\(mergeAsync)/req-2", body: #"{"status":"failed","message":"Repository rule violations found"}"#)

        let error = await mergeError(github(transport))

        XCTAssertEqual(error as? CodePullRequestWriteError, .actionRejected(hostMessage: "Repository rule violations found"))
        XCTAssertTrue(transport.requests("DELETE", "/repos/octocat/hello/git/refs/heads/feature/tags").isEmpty)
    }

    func testAMergeAlreadyPendingIsFollowed() async throws {
        let transport = SequencedCodeHostTransport()
        transport.on("PUT", mergeAsync, status: 409, body: #"{"message":"A merge is already pending","uuid":"req-3"}"#)
        transport.on("GET", "\(mergeAsync)/req-3", body: #"{"status":"merged"}"#)

        try await github(transport).merge(detail(), options: bypassOptions(), in: repository)

        XCTAssertEqual(transport.requests("GET", "\(mergeAsync)/req-3").count, 1)
    }

    func testAMergeStillPendingAfterTheWaitSaysItIsStillProcessing() async {
        let transport = SequencedCodeHostTransport()
        transport.on("PUT", mergeAsync, status: 202, body: #"{"uuid":"req-4"}"#)
        transport.on("GET", "\(mergeAsync)/req-4", body: #"{"status":"pending"}"#)

        let error = await mergeError(github(transport, polls: 4))

        XCTAssertEqual(error as? CodePullRequestWriteError, .mergeStillProcessing)
        XCTAssertEqual(transport.requests("GET", "\(mergeAsync)/req-4").count, 4, "Read after each delay, then given up")
    }

    func testAnEnqueuedMergeIsNotAMerge() async {
        let transport = SequencedCodeHostTransport()
        transport.on("PUT", mergeAsync, status: 202, body: #"{"uuid":"req-5"}"#)
        transport.on("GET", "\(mergeAsync)/req-5", body: #"{"status":"enqueued"}"#)

        let error = await mergeError(github(transport))

        XCTAssertEqual(error as? CodePullRequestWriteError, .mergeQueued)
    }

    func testAServerWithoutTheAsynchronousMergeIsUnsupportedWithoutFallingBack() async {
        let transport = SequencedCodeHostTransport()
        transport.on("PUT", mergeAsync, status: 404, body: #"{"message":"Not Found"}"#)
        transport.on("PUT", "/repos/octocat/hello/pulls/128/merge", body: #"{"merged":true}"#)

        let error = await mergeError(github(transport))

        XCTAssertEqual(error as? CodePullRequestWriteError, .bypassUnsupported)
        XCTAssertTrue(transport.requests("PUT", "/repos/octocat/hello/pulls/128/merge").isEmpty, "No silent synchronous merge")
    }

    func testAsynchronousMergeRefusals() async {
        for (status, expected) in [(400, CodePullRequestWriteError.actionRejected(hostMessage: "Pull request is a draft")),
                                   (422, .actionRejected(hostMessage: "Pull request is a draft"))] {
            let transport = SequencedCodeHostTransport()
            transport.on("PUT", mergeAsync, status: status, body: #"{"message":"Pull request is a draft"}"#)
            let error = await mergeError(github(transport))
            XCTAssertEqual(error as? CodePullRequestWriteError, expected, "\(status)")
        }
        let transport = SequencedCodeHostTransport()
        transport.on("PUT", mergeAsync, status: 403, body: #"{"message":"Resource not accessible by personal access token"}"#)
        let forbidden = await mergeError(github(transport))
        XCTAssertEqual(forbidden as? CodeHostError, .missingScope)
    }

    func testAnAlreadyMergedAnswerEndsAtOnce() async throws {
        let transport = SequencedCodeHostTransport()
        transport.on("PUT", mergeAsync, status: 200, body: #"{"status":"merged"}"#)

        try await github(transport).merge(detail(), options: bypassOptions(), in: repository)

        XCTAssertEqual(transport.requests.count, 1)
    }

    func testAMergeWithoutTheBypassStillUsesTheSynchronousMerge() async throws {
        let transport = SequencedCodeHostTransport()
        transport.on("PUT", "/repos/octocat/hello/pulls/128/merge", body: #"{"merged":true}"#)

        try await github(transport).merge(detail(), options: CodeMergeOptions(method: .squash, deleteSourceBranch: false,
                                                                               expectedHeadSHA: "head"), in: repository)

        XCTAssertEqual(transport.requests.map(\.url?.path), ["/repos/octocat/hello/pulls/128/merge"])
        let sent = try body(of: transport.requests.first)
        XCTAssertNil(sent["bypass_rules"])
        XCTAssertNil(sent["merge_action"])
    }

    // MARK: - GitHub detection

    private func stubBlockedPull(_ transport: StubCodeHostTransport, state: String = "blocked") {
        transport.on("/repos/octocat/hello/pulls/128", body: """
        {"number":128,"title":"t","user":{"login":"ana-lima"},"state":"open","draft":false,"merged":false,
         "head":{"ref":"feature/tags","sha":"headsha"},"base":{"ref":"main","sha":"basesha"},
         "mergeable":true,"mergeable_state":"\(state)"}
        """)
        transport.on("/repos/octocat/hello/pulls/128/reviews", body: "[]")
    }

    private func graphQL(_ value: Bool) -> String {
        #"{"data":{"repository":{"pullRequest":{"viewerCanMergeAsAdmin":\#(value)}}}}"#
    }

    func testViewerCanMergeAsAdminAllowsTheBypass() async throws {
        for value in [true, false] {
            let transport = StubCodeHostTransport()
            stubBlockedPull(transport)
            transport.on("/graphql", method: "POST", body: graphQL(value))
            transport.on("/repos/octocat/hello/rulesets", body: "[]")

            let detail = try await github(transport).pullRequestDetail(number: 128, in: repository, viewer: CodeHostUser(login: "me"))

            XCTAssertEqual(detail.viewerCanBypassMergeRules, value)
            let query = try body(of: transport.requests(to: "/graphql").first)
            XCTAssertTrue((query["query"] as? String)?.contains("viewerCanMergeAsAdmin") == true)
            let variables = try XCTUnwrap(query["variables"] as? [String: Any])
            XCTAssertEqual(variables["owner"] as? String, "octocat")
            XCTAssertEqual(variables["name"] as? String, "hello")
            XCTAssertEqual(variables["number"] as? Int, 128)
        }
    }

    func testEachRulesetBypassValue() async throws {
        let cases: [(String, String?, String, Bool)] = [
            ("always", "branch", "active", true),
            ("pull_requests_only", "branch", "active", true),
            ("exempt", nil, "active", true),
            ("never", "branch", "active", false),
            ("always", "branch", "evaluate", false),
            ("always", "tag", "active", false)
        ]
        for (bypass, target, enforcement, expected) in cases {
            let transport = StubCodeHostTransport()
            stubBlockedPull(transport)
            transport.on("/graphql", method: "POST", body: graphQL(false))
            let targetField = target.map { #","target":"\#($0)""# } ?? ""
            transport.on("/repos/octocat/hello/rulesets", query: "includes_parents=true", body: """
            [{"id":1,"enforcement":"\(enforcement)"\(targetField),"current_user_can_bypass":"\(bypass)"}]
            """)

            let detail = try await github(transport).pullRequestDetail(number: 128, in: repository, viewer: CodeHostUser(login: "me"))

            XCTAssertEqual(detail.viewerCanBypassMergeRules, expected, "\(bypass) \(target ?? "nil") \(enforcement)")
        }
    }

    func testDetectionFailuresReadAsNoBypassAndNeverFailTheDetail() async throws {
        let transport = StubCodeHostTransport()
        stubBlockedPull(transport)
        transport.on("/graphql", method: "POST", body: #"{"errors":[{"message":"Something went wrong"}]}"#)
        transport.on("/repos/octocat/hello/rulesets", status: 403, body: #"{"message":"Forbidden"}"#)

        let detail = try await github(transport).pullRequestDetail(number: 128, in: repository, viewer: CodeHostUser(login: "me"))

        XCTAssertFalse(detail.viewerCanBypassMergeRules)
        XCTAssertFalse(detail.offersMergeBypass(on: .github))

        let unreachable = StubCodeHostTransport()
        stubBlockedPull(unreachable)
        let plain = try await github(unreachable).pullRequestDetail(number: 128, in: repository, viewer: CodeHostUser(login: "me"))
        XCTAssertFalse(plain.viewerCanBypassMergeRules, "GraphQL and rulesets unanswered")
    }

    func testTheBypassIsOnlyWorkedOutForABlockedPullRequest() async throws {
        let transport = StubCodeHostTransport()
        stubBlockedPull(transport, state: "clean")
        transport.on("/graphql", method: "POST", body: graphQL(true))

        let detail = try await github(transport).pullRequestDetail(number: 128, in: repository, viewer: CodeHostUser(login: "me"))

        XCTAssertNil(detail.bypassesMergeRules)
        XCTAssertTrue(transport.requests(to: "/graphql").isEmpty)
        XCTAssertTrue(transport.requests(to: "/repos/octocat/hello/rulesets").isEmpty)
    }

    func testGraphQLEndpointOfEachServer() {
        func endpoint(_ base: String) -> String? {
            GitHubCodeHostProvider.graphQLURL(for: URL(string: base)!)?.absoluteString
        }
        XCTAssertEqual(endpoint("https://api.github.com"), "https://api.github.com/graphql")
        XCTAssertEqual(endpoint("https://api.github.com/"), "https://api.github.com/graphql")
        XCTAssertEqual(endpoint("https://ghe.example.com/api/v3"), "https://ghe.example.com/api/graphql")
        XCTAssertEqual(endpoint("https://ghe.example.com/api/v3/"), "https://ghe.example.com/api/graphql")
    }

    func testGitHubEnterpriseServerAsksItsOwnGraphQLEndpoint() async throws {
        let transport = StubCodeHostTransport()
        let base = URL(string: "https://ghe.example.com/api/v3")!
        transport.on("/api/v3/repos/octocat/hello/pulls/128", body: """
        {"number":128,"title":"t","state":"open","mergeable":true,"mergeable_state":"blocked","head":{"ref":"a","sha":"h"}}
        """)
        transport.on("/api/v3/repos/octocat/hello/pulls/128/reviews", body: "[]")
        transport.on("/api/graphql", method: "POST", body: graphQL(true))

        let detail = try await github(transport, baseURL: base).pullRequestDetail(number: 128, in: repository,
                                                                                  viewer: CodeHostUser(login: "me"))

        XCTAssertTrue(detail.viewerCanBypassMergeRules)
        XCTAssertEqual(transport.requests(to: "/api/graphql").first?.url?.host, "ghe.example.com")
    }

    // MARK: - Azure DevOps

    private let azureRepository = CodeHostFixtures.repository(.azureDevOps, path: "northwind/Mobile/Trailhead", id: "r1")

    private func azureDetail() -> CodePullRequestDetail {
        var detail = CodePullRequestReviewModelTests.detail()
        detail.mergeability = .blocked([.policy("Work item linking")])
        return detail
    }

    func testAzureBypassSendsThePolicyBypassAndTheReason() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/northwind/Mobile/_apis/git/repositories/r1/pullrequests/128", method: "PATCH", body: #"{"pullRequestId":128,"status":"completed"}"#)
        let provider = AzureDevOpsCodeHostProvider(token: "azdo-secret", organization: "northwind", transport: transport)

        try await provider.merge(azureDetail(), options: CodeMergeOptions(method: .squash, deleteSourceBranch: false, expectedHeadSHA: "seen",
                                                                          bypassRules: true, bypassReason: "  Hotfix for the release  "),
                                 in: azureRepository)

        let options = try XCTUnwrap(try body(of: transport.requests.first)["completionOptions"] as? [String: Any])
        XCTAssertEqual(options["bypassPolicy"] as? Bool, true)
        XCTAssertEqual(options["bypassReason"] as? String, "Hotfix for the release")
    }

    func testAzureWithoutTheBypassSendsNeitherKey() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/northwind/Mobile/_apis/git/repositories/r1/pullrequests/128", method: "PATCH", body: #"{"pullRequestId":128,"status":"completed"}"#)
        let provider = AzureDevOpsCodeHostProvider(token: "azdo-secret", organization: "northwind", transport: transport)

        try await provider.merge(azureDetail(), options: CodeMergeOptions(method: .squash, deleteSourceBranch: false, expectedHeadSHA: "seen",
                                                                          bypassReason: "ignored"),
                                 in: azureRepository)

        let options = try XCTUnwrap(try body(of: transport.requests.first)["completionOptions"] as? [String: Any])
        XCTAssertNil(options["bypassPolicy"])
        XCTAssertNil(options["bypassReason"])
    }

    func testAzureRefusingTheBypassIsARejectionWithItsMessage() async {
        let transport = StubCodeHostTransport()
        transport.on("/northwind/Mobile/_apis/git/repositories/r1/pullrequests/128", method: "PATCH", status: 403,
                     body: #"{"message":"You need the Bypass policies permission."}"#)
        let provider = AzureDevOpsCodeHostProvider(token: "azdo-secret", organization: "northwind", transport: transport)

        do {
            try await provider.merge(azureDetail(), options: CodeMergeOptions(method: .squash, deleteSourceBranch: false, expectedHeadSHA: "seen",
                                                                              bypassRules: true, bypassReason: "Hotfix"),
                                     in: azureRepository)
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error as? CodePullRequestWriteError, .actionRejected(hostMessage: "You need the Bypass policies permission."))
        }
    }

    // MARK: - GitLab

    func testGitLabNeverSendsABypass() async {
        let transport = StubCodeHostTransport()
        let provider = GitLabCodeHostProvider(token: "glpat", instanceURL: URL(string: "https://gitlab.example.com")!, transport: transport)
        do {
            try await provider.merge(CodePullRequestReviewModelTests.detail(), options: bypassOptions(),
                                     in: CodeHostFixtures.repository(.gitlab, path: "octo/hello", id: "2"))
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error as? CodePullRequestWriteError, .bypassUnsupported)
        }
        XCTAssertTrue(transport.requests.isEmpty)
    }

    // MARK: - Model

    func testWhichBlocksABypassSkips() {
        let bypassable: [CodePullRequestMergeBlock] = [.checksFailing, .checksPending, .approvalsMissing(2), .changesRequested]
        for block in bypassable {
            XCTAssertTrue(block.isBypassable(on: .github), "\(block)")
            XCTAssertTrue(block.isBypassable(on: .azureDevOps), "\(block)")
            XCTAssertFalse(block.isBypassable(on: .gitlab), "\(block)")
        }
        for block in [CodePullRequestMergeBlock.conflicts, .draft, .notOpen] {
            for host in [CodeHostKind.github, .gitlab, .azureDevOps] {
                XCTAssertFalse(block.isBypassable(on: host), "\(block) \(host)")
            }
        }
        XCTAssertTrue(CodePullRequestMergeBlock.behindTarget.isBypassable(on: .github))
        XCTAssertTrue(CodePullRequestMergeBlock.other("blocked").isBypassable(on: .github))
        XCTAssertFalse(CodePullRequestMergeBlock.other("jira").isBypassable(on: .github))
        XCTAssertTrue(CodePullRequestMergeBlock.policy("Build").isBypassable(on: .azureDevOps))
        XCTAssertTrue(CodePullRequestMergeBlock.unresolvedThreads.isBypassable(on: .azureDevOps))
        XCTAssertTrue(CodePullRequestMergeBlock.other("rejectedByPolicy").isBypassable(on: .azureDevOps))
        XCTAssertFalse(CodePullRequestMergeBlock.other("failure").isBypassable(on: .azureDevOps))

        XCTAssertFalse(CodePullRequestMergeability.mergeable.isBypassable(on: .github), "Nothing to bypass")
        XCTAssertFalse(CodePullRequestMergeability.blocked([.checksFailing, .conflicts]).isBypassable(on: .github),
                       "One block a bypass can't skip is enough")
    }

    func testADetailCachedBeforeTheBypassStillDecodes() throws {
        let fresh = detail()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(fresh)) as? [String: Any])
        json.removeValue(forKey: "bypassesMergeRules")
        let decoded = try JSONDecoder().decode(CodePullRequestDetail.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertFalse(decoded.viewerCanBypassMergeRules)
        XCTAssertEqual(decoded.number, fresh.number)
    }
}

/// The merge sheet's bypass switch: offered only where the host allows it
/// and every block is one a bypass skips, Merge enabled once on (Azure
/// DevOps with a reason), a confirmation before merging, the options and
/// analytics carrying it.
@MainActor
final class CodePullRequestMergeBypassViewModelTests: XCTestCase {

    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var writer: MockCodePullRequestWriter!
    private var factory: MockCodePullRequestProviderFactory!
    private var accessCache: CodeHostWriteAccessCache!
    private var bypassSupport: CodeMergeBypassSupport!

    private let account = CodeHostFixtures.account(.github, id: "gh-1")

    override func setUp() async throws {
        try await super.setUp()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        writer = MockCodePullRequestWriter()
        factory = MockCodePullRequestProviderFactory(provider: MockCodeHostProvider(host: .github), browser: MockCodeHostBrowser(),
                                                     reader: MockCodePullRequestReader(), writer: writer)
        accessCache = CodeHostWriteAccessCache(notificationCenter: NotificationCenter())
        bypassSupport = CodeMergeBypassSupport()
        CodeHostCredentials(host: .github, token: "t").save(accountId: account.id, keychain: keychain)
    }

    override func tearDown() async throws {
        keychain = nil
        analytics = nil
        writer = nil
        factory = nil
        accessCache = nil
        bypassSupport = nil
        try await super.tearDown()
    }

    private func repository(_ host: CodeHostKind) -> CodeRepository {
        switch host {
        case .github:      return CodeHostFixtures.repository(.github, path: "octo/hello", id: "1", branch: "main")
        case .gitlab:      return CodeHostFixtures.repository(.gitlab, path: "octo/mobile/hello", id: "2", branch: "main")
        case .azureDevOps: return CodeHostFixtures.repository(.azureDevOps, path: "octo/Mobile/Hello", id: "3", branch: "main")
        }
    }

    private func detail(_ blocks: [CodePullRequestMergeBlock] = [.checksFailing, .changesRequested],
                        canBypass: Bool? = true, state: CodePullRequestState = .open) -> CodePullRequestDetail {
        var detail = CodePullRequestFixtures.detail(47, state: state)
        detail.sourceBranch = "fix/today-card"
        detail.allowedMergeMethods = [.merge, .squash]
        detail.defaultMergeMethod = .squash
        detail.deletesSourceBranchByDefault = false
        detail.mergeability = blocks.isEmpty ? .mergeable : .blocked(blocks)
        detail.bypassesMergeRules = canBypass
        return detail
    }

    private func makeSUT(_ detail: CodePullRequestDetail? = nil, host: CodeHostKind = .github) -> CodePullRequestMergeViewModel {
        CodePullRequestMergeViewModel(detail: detail ?? self.detail(), repository: repository(host), account: account, keychain: keychain,
                                      analytics: analytics, providers: factory, accessCache: accessCache, bypassSupport: bypassSupport,
                                      notificationCenter: NotificationCenter())
    }

    private func state(_ detail: CodePullRequestDetail, host: CodeHostKind = .github) -> CodePullRequestMergeUiState {
        CodePullRequestMergeUiState(repository: repository(host), account: account, detail: detail)
    }

    private func mergeCalls() -> [CodeMergeOptions] {
        writer.calls.compactMap { if case .merge(let options) = $0 { return options } else { return nil } }
    }

    // MARK: - Offered

    func testTheSwitchIsOfferedOnlyWhenAllowedAndEveryBlockIsBypassable() {
        XCTAssertTrue(state(detail()).offersBypass)
        XCTAssertFalse(state(detail(canBypass: false)).offersBypass, "GitHub: the viewer may not bypass")
        XCTAssertFalse(state(detail(canBypass: nil)).offersBypass, "Not worked out")
        XCTAssertFalse(state(detail([.checksFailing, .conflicts])).offersBypass, "Conflicts are never bypassed")
        XCTAssertFalse(state(detail([.draft])).offersBypass, "A draft is never bypassed")
        XCTAssertFalse(state(detail([.draft], state: .draft)).offersBypass)
        XCTAssertFalse(state(detail([])).offersBypass, "Nothing to bypass")
        XCTAssertFalse(state(detail([.notOpen], state: .merged)).offersBypass)
        XCTAssertTrue(state(detail([.behindTarget, .approvalsMissing(nil)])).offersBypass)

        XCTAssertTrue(state(detail([.policy("Work items")], canBypass: nil), host: .azureDevOps).offersBypass,
                      "Azure DevOps: offered on policies, the host decides")
        XCTAssertFalse(state(detail([.policy("Work items"), .conflicts], canBypass: nil), host: .azureDevOps).offersBypass)

        XCTAssertFalse(state(detail([.checksFailing], canBypass: true), host: .gitlab).offersBypass, "GitLab never")
    }

    // MARK: - Merge enabled

    func testMergeOpensUpWithTheSwitchOnAndTheOptionsCarryIt() {
        let sut = makeSUT()
        XCTAssertFalse(sut.uiState.canMerge)
        XCTAssertFalse(sut.uiState.options.bypassRules)

        sut.setBypassRules(true)

        XCTAssertTrue(sut.uiState.isBypassing)
        XCTAssertTrue(sut.uiState.canMerge)
        XCTAssertTrue(sut.uiState.options.bypassRules)
        XCTAssertNil(sut.uiState.options.bypassReason, "GitHub takes no reason")

        sut.setBypassRules(false)
        XCTAssertFalse(sut.uiState.canMerge)
    }

    func testTheSwitchIsIgnoredWhereNotOffered() {
        let sut = makeSUT(detail([.conflicts]))
        sut.setBypassRules(true)
        XCTAssertFalse(sut.uiState.sheet.bypassRules)
        XCTAssertFalse(sut.uiState.canMerge)
        XCTAssertFalse(sut.uiState.options.bypassRules)

        let gitlab = makeSUT(detail([.checksFailing]), host: .gitlab)
        gitlab.setBypassRules(true)
        XCTAssertFalse(gitlab.uiState.canMerge)
    }

    func testAzureAsksForAReason() {
        let sut = makeSUT(detail([.policy("Work items")], canBypass: nil), host: .azureDevOps)
        sut.setBypassRules(true)
        XCTAssertTrue(sut.uiState.requiresBypassReason)
        XCTAssertFalse(sut.uiState.canMerge, "No reason yet")

        sut.setBypassReason("   ")
        XCTAssertFalse(sut.uiState.canMerge, "Blank isn't a reason")

        sut.setBypassReason(" Hotfix for the release ")
        XCTAssertTrue(sut.uiState.canMerge)
        XCTAssertEqual(sut.uiState.options.bypassReason, "Hotfix for the release")
        XCTAssertTrue(sut.uiState.options.bypassRules)
    }

    func testTheSwitchStartsOffEachTimeTheSheetOpens() async {
        let sut = makeSUT()
        await sut.present()
        sut.setBypassRules(true)
        sut.dismiss()

        await sut.present()

        XCTAssertFalse(sut.uiState.sheet.bypassRules)
    }

    func testADetailNoLongerBypassableTurnsTheSwitchOff() {
        let sut = makeSUT()
        sut.setBypassRules(true)

        sut.update(detail: detail([.checksFailing, .conflicts]))

        XCTAssertFalse(sut.uiState.sheet.bypassRules)
        XCTAssertFalse(sut.uiState.canMerge)
    }

    // MARK: - Confirmation and merge

    func testMergingBypassingAsksFirstThenMergesWithTheBypass() async {
        let sut = makeSUT()
        await sut.present()
        sut.setBypassRules(true)

        await sut.merge()

        XCTAssertTrue(sut.uiState.sheet.isConfirmingBypass)
        XCTAssertTrue(mergeCalls().isEmpty, "Nothing sent before the confirmation")

        // SwiftUI may clear the dialog's flag before its button runs.
        sut.cancelBypassConfirmation()
        await sut.confirmBypassMerge()

        XCTAssertFalse(sut.uiState.sheet.isConfirmingBypass)
        XCTAssertEqual(mergeCalls(), [CodeMergeOptions(method: .squash, deleteSourceBranch: false, expectedHeadSHA: "head-sha",
                                                       bypassRules: true)])
        XCTAssertNotNil(sut.uiState.sheet.result)
        XCTAssertEqual(analytics.taps(of: .confirmMerge).last?.parameters[AnalyticsParameterKey.bypass], .bool(true))
        XCTAssertEqual(analytics.actions(of: .mergePullRequest).last?.parameters[AnalyticsParameterKey.bypass], .bool(true))
        XCTAssertEqual(analytics.results(of: .mergePullRequest), [.success])
    }

    func testCancellingTheConfirmationSendsNothing() async {
        let sut = makeSUT()
        await sut.present()
        sut.setBypassRules(true)
        await sut.merge()

        sut.cancelBypassConfirmation()

        XCTAssertFalse(sut.uiState.sheet.isConfirmingBypass)
        XCTAssertTrue(mergeCalls().isEmpty)
        XCTAssertTrue(analytics.taps(of: .confirmMerge).isEmpty)
    }

    func testAPlainMergeTracksNoBypass() async {
        let sut = makeSUT(detail([]))
        await sut.present()

        await sut.merge()

        XCTAssertFalse(sut.uiState.sheet.isConfirmingBypass)
        XCTAssertEqual(mergeCalls().first?.bypassRules, false)
        XCTAssertEqual(analytics.taps(of: .confirmMerge).last?.parameters[AnalyticsParameterKey.bypass], .bool(false))
        XCTAssertEqual(analytics.actions(of: .mergePullRequest).last?.parameters[AnalyticsParameterKey.bypass], .bool(false))
        XCTAssertEqual(AnalyticsParameterKey.bypass, "bypass")
    }

    // MARK: - Failures

    func testAnUnsupportedServerStopsOfferingTheBypassThisSession() async {
        writer.error = CodePullRequestWriteError.bypassUnsupported
        let sut = makeSUT()
        await sut.present()
        sut.setBypassRules(true)
        await sut.merge()
        await sut.confirmBypassMerge()

        XCTAssertEqual(sut.uiState.sheet.errorMessage, "This server can't merge while bypassing the rules. Nothing was merged.")
        XCTAssertFalse(sut.uiState.offersBypass)
        XCTAssertFalse(sut.uiState.sheet.bypassRules)
        XCTAssertEqual(analytics.actions(of: .mergePullRequest).last?.parameters[AnalyticsParameterKey.errorCode], .string("bypass_unsupported"))

        XCTAssertFalse(makeSUT().uiState.offersBypass, "Another sheet of the same account")
    }

    func testAMergeStillProcessingOrQueuedReadsThePullRequestAgain() async {
        let cases: [(CodePullRequestWriteError, String)] = [
            (.mergeStillProcessing, "GitHub is still processing the merge. The pull request updates once it finishes."),
            (.mergeQueued, "GitHub added the pull request to the merge queue. It merges once the queue reaches it.")
        ]
        for (error, message) in cases {
            writer.error = error
            var reloads = 0
            let sut = makeSUT()
            sut.onReloadPullRequest = { reloads += 1 }
            await sut.present()
            sut.setBypassRules(true)
            await sut.confirmBypassMerge()
            await sut.mergeRefresh?.value

            XCTAssertEqual(sut.uiState.sheet.errorMessage, message)
            XCTAssertEqual(reloads, 1, "\(error)")
            XCTAssertNil(sut.uiState.sheet.result)
        }
    }

    func testARefusedBypassShowsTheHostsMessage() async {
        writer.error = CodePullRequestWriteError.actionRejected(hostMessage: "You need the Bypass policies permission.")
        let sut = makeSUT(detail([.policy("Work items")], canBypass: nil), host: .azureDevOps)
        await sut.present()
        sut.setBypassRules(true)
        sut.setBypassReason("Hotfix")
        await sut.confirmBypassMerge()

        XCTAssertEqual(sut.uiState.sheet.errorMessage, "Azure DevOps didn\u{2019}t accept this: You need the Bypass policies permission.")
        XCTAssertTrue(sut.uiState.sheet.bypassRules, "Kept to try again")
    }

    // MARK: - Copy

    func testCopy() {
        XCTAssertEqual(CodeMergeCopy.bypassConfirmTitle(.github), "Merge, Bypassing Rules")
        XCTAssertEqual(CodeMergeCopy.bypassConfirmTitle(.azureDevOps), "Complete, Bypassing Policies")
        XCTAssertEqual(CodeMergeCopy.bypassToggle(.github), "Merge without waiting for requirements to be met (bypass rules)")
        let confirmation = CodeMergeCopy.bypassConfirmation("#47", target: "main", host: .github)
        XCTAssertTrue(confirmation.isDestructive)
        XCTAssertEqual(confirmation.message, "#47 will be merged into main although its requirements aren't met. GitHub records this bypass.")
    }
}
