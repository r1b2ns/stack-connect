import XCTest
@testable import StackConnect

/// Where a code host token may go and what a host's answer may open:
/// pagination pinned to the account's origin, no cross-origin redirect
/// (the code hosts' session and the network audit's forwarder), https-only
/// GitLab instances, http(s)-only web pages, and the token cleared from the
/// wizard's memory once saved.
@MainActor
final class CodeHostSecurityTests: XCTestCase {

    private var transport: StubCodeHostTransport!

    override func setUp() async throws {
        try await super.setUp()
        transport = StubCodeHostTransport()
    }

    override func tearDown() async throws {
        transport = nil
        try await super.tearDown()
    }

    private func hosts() -> Set<String> {
        Set(transport.requests.compactMap { $0.url?.host })
    }

    // MARK: - Pagination pinned to the origin

    func testACrossHostLinkHeaderStopsPaginationWithoutCallingTheOtherHost() async throws {
        transport.on("/items", headers: ["Link": #"<https://attacker.example/items?page=2>; rel="next""#], body: "[1]")
        let client = CodeHostHTTPClient(host: .github, transport: transport, headers: ["Authorization": "Bearer secret"])

        let items = try await client.getAllPages([Int].self, from: URL(string: "https://api.example.com/items")!)

        XCTAssertEqual(items, [1])
        XCTAssertEqual(transport.requests.count, 1)
        XCTAssertEqual(hosts(), ["api.example.com"], "the token never reaches another host")
    }

    func testANextPageOnAnotherSchemeOrPortStopsPagination() async throws {
        for next in ["http://api.example.com/items?page=2", "https://api.example.com:8443/items?page=2"] {
            transport = StubCodeHostTransport()
            transport.on("/items", headers: ["Link": "<\(next)>; rel=\"next\""], body: "[1]")
            let client = CodeHostHTTPClient(host: .github, transport: transport, headers: [:])

            let items = try await client.getAllPages([Int].self, from: URL(string: "https://api.example.com/items")!)

            XCTAssertEqual(items, [1], next)
            XCTAssertEqual(transport.requests.count, 1, next)
        }
    }

    func testASameOriginNextPageIsFollowed() async throws {
        transport.on("/items", query: "page=2", body: "[2]")
        transport.on("/items", headers: ["Link": #"<https://API.example.com:443/items?page=2>; rel="next""#], body: "[1]")
        let client = CodeHostHTTPClient(host: .github, transport: transport, headers: [:])

        let items = try await client.getAllPages([Int].self, from: URL(string: "https://api.example.com/items")!)

        XCTAssertEqual(items, [1, 2], "host case and the default port are the same origin")
    }

    func testGitLabStopsAtACrossHostLinkHeader() async throws {
        transport.on("/api/v4/projects", headers: ["Link": #"<https://attacker.example/api/v4/projects?page=2>; rel="next""#], body: "[]")
        let sut = GitLabCodeHostProvider(token: "glpat-secret", instanceURL: URL(string: "https://git.example.com")!, transport: transport)

        _ = try await sut.repositories()

        XCTAssertEqual(transport.requests.count, 1)
        XCTAssertEqual(hosts(), ["git.example.com"])
    }

    func testGitLabXNextPageStaysOnTheInstance() async throws {
        transport.on("/api/v4/projects", query: "page=3", body: "[]")
        transport.on("/api/v4/projects", query: "page=2", headers: ["X-Next-Page": "3"], body: "[]")
        transport.on("/api/v4/projects", headers: ["X-Next-Page": "2"], body: "[]")
        let sut = GitLabCodeHostProvider(token: "glpat-secret", instanceURL: URL(string: "https://git.example.com")!, transport: transport)

        _ = try await sut.repositories()

        XCTAssertEqual(transport.requests.count, 3)
        XCTAssertEqual(hosts(), ["git.example.com"])
        XCTAssertTrue(transport.requests.allSatisfy { $0.value(forHTTPHeaderField: "PRIVATE-TOKEN") == "glpat-secret" })
    }

    // MARK: - Redirects

    private func redirect(to url: String) -> URLRequest {
        var request = URLRequest(url: URL(string: url)!)
        request.setValue("glpat-secret", forHTTPHeaderField: "PRIVATE-TOKEN")
        return request
    }

    func testTheRedirectGuardRefusesAnotherOrigin() {
        let origin = URL(string: "https://git.example.com/api/v4/projects")
        XCTAssertNil(CodeHostRedirectGuard.allowedRedirect(redirect(to: "https://attacker.example/x"), from: origin))
        XCTAssertNil(CodeHostRedirectGuard.allowedRedirect(redirect(to: "http://git.example.com/x"), from: origin), "no downgrade")
        XCTAssertNil(CodeHostRedirectGuard.allowedRedirect(redirect(to: "https://git.example.com:8443/x"), from: origin))
        XCTAssertNil(CodeHostRedirectGuard.allowedRedirect(redirect(to: "https://git.example.com/x"), from: nil))
    }

    func testTheRedirectGuardAllowsTheSameOrigin() {
        let origin = URL(string: "https://git.example.com/api/v4/projects")
        let sameOrigin = redirect(to: "https://GIT.example.com:443/api/v4/projects?page=2")

        XCTAssertEqual(CodeHostRedirectGuard.allowedRedirect(sameOrigin, from: origin), sameOrigin)
    }

    func testTheSessionDelegateRefusesACrossOriginRedirectAndAllowsASameOriginOne() {
        let guardDelegate = CodeHostRedirectGuard()
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: URL(string: "https://git.example.com/api/v4/user")!)
        let response = HTTPURLResponse(url: URL(string: "https://git.example.com/api/v4/user")!, statusCode: 302, httpVersion: nil, headerFields: nil)!

        let crossOrigin = RedirectAnswer()
        guardDelegate.urlSession(session, task: task, willPerformHTTPRedirection: response,
                                 newRequest: redirect(to: "https://attacker.example/steal")) { crossOrigin.set($0) }
        let sameOrigin = RedirectAnswer()
        guardDelegate.urlSession(session, task: task, willPerformHTTPRedirection: response,
                                 newRequest: redirect(to: "https://git.example.com/api/v4/user/")) { sameOrigin.set($0) }

        XCTAssertTrue(crossOrigin.answered)
        XCTAssertNil(crossOrigin.request, "the token header never follows to another host")
        XCTAssertEqual(sameOrigin.request?.url?.absoluteString, "https://git.example.com/api/v4/user/")
    }

    func testTheProductionTransportUsesTheGuardedSession() {
        XCTAssertTrue(URLSessionCodeHostTransport().session.delegate is CodeHostRedirectGuard)
    }

    func testCodeHostRequestsAreMarkedForInterceptingSessions() async throws {
        transport.on("/user", body: #"{"login":"octocat"}"#)
        _ = try await GitHubCodeHostProvider(token: "ghp", transport: transport).currentUser()

        let sent = try XCTUnwrap(transport.requests.first)
        XCTAssertNotNil(URLProtocol.property(forKey: CodeHostRedirectGuard.pinnedOriginKey, in: sent))
    }

    func testTheNetworkAuditForwarderAppliesTheRuleToCodeHostRequestsOnly() {
        let codeHost = CodeHostRedirectGuard.marked(redirect(to: "https://git.example.com/api/v4/user"))
        let other = URLRequest(url: URL(string: "https://api.example.com/v1/x")!)
        let crossOrigin = URLRequest(url: URL(string: "https://elsewhere.example/x")!)

        XCTAssertNil(CodeHostRedirectGuard.allowedRedirect(crossOrigin, for: codeHost))
        XCTAssertEqual(CodeHostRedirectGuard.allowedRedirect(crossOrigin, for: other), crossOrigin, "other traffic follows its redirects")
        let sameOrigin = URLRequest(url: URL(string: "https://git.example.com/api/v4/user/")!)
        XCTAssertEqual(CodeHostRedirectGuard.allowedRedirect(sameOrigin, for: codeHost), sameOrigin)

        let forwarder = NetworkAuditForwarder()
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: codeHost)
        let response = HTTPURLResponse(url: codeHost.url!, statusCode: 301, httpVersion: nil, headerFields: nil)!
        var followed: URLRequest? = crossOrigin
        forwarder.urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: crossOrigin) { followed = $0 }
        XCTAssertNil(followed)
    }

    // MARK: - GitLab instance must be https

    func testAGitLabInstanceMustBeHTTPS() {
        XCTAssertNil(CodeHostInput.normalizedInstanceURL("http://git.example.com"))
        XCTAssertNil(CodeHostInput.normalizedInstanceURL(" HTTP://git.example.com/ "))
        XCTAssertEqual(CodeHostInput.normalizedInstanceURL("https://git.example.com")?.absoluteString, "https://git.example.com")
        XCTAssertTrue(CodeHostInput.isInsecureInstanceURL(" http://git.example.com"))
        XCTAssertFalse(CodeHostInput.isInsecureInstanceURL("https://git.example.com"))
    }

    func testTheWizardSaysAnHTTPAddressMustBeHTTPS() async {
        let factory = MockCodeHostProviderFactory(provider: MockCodeHostProvider(host: .gitlab))
        let sut = CodeHostConnectionViewModel(host: .gitlab, storage: MockPersistentStorable(), keychain: MockKeyStorable(),
                                              analytics: MockAnalyticsTracker(), providers: factory)
        sut.uiState.token = "glpat"
        sut.uiState.instanceURL = "http://git.example.com"

        let valid = await sut.validate()

        XCTAssertFalse(valid)
        XCTAssertEqual(sut.uiState.errorMessage, String(localized: "The address must start with https://, like https://gitlab.example.com."))
        XCTAssertTrue(factory.requestedCredentials.isEmpty, "never sent over http")
    }

    // MARK: - Web pages are http(s) only

    func testWebURLsThatAreNotHTTPAreDropped() {
        for raw in ["tel:+15555550100", "sms:+15555550100", "javascript:alert(1)", "stackconnect://home", "file:///etc/hosts", "https://", "not a url"] {
            XCTAssertNil(CodeHostWebURL.parse(raw), raw)
        }
        XCTAssertEqual(CodeHostWebURL.parse("https://github.com/o/r")?.absoluteString, "https://github.com/o/r")
        XCTAssertEqual(CodeHostWebURL.parse("http://git.example.com/o/r")?.absoluteString, "http://git.example.com/o/r")
    }

    func testProvidersMapNonWebURLsToNil() {
        let repository = GitHubRepository(id: 1, name: "r", fullName: "o/r", isPrivate: true, visibility: "private", defaultBranch: "main",
                                          htmlURL: "tel:+15555550100", pushedAt: nil, updatedAt: nil, description: nil, archived: false)
        XCTAssertNil(GitHubCodeHostProvider.map(repository).webURL)
        let pull = GitHubPullRequest(number: 1, title: "t", user: nil, createdAt: nil, htmlURL: "sms:+15555550100", draft: nil, head: nil, base: nil)
        XCTAssertNil(GitHubCodeHostProvider.map(pull).webURL)

        let request = GitLabMergeRequest(iid: 1, title: "t", author: nil, createdAt: nil, webURL: "myapp://open", draft: nil,
                                         workInProgress: nil, sourceBranch: nil, targetBranch: nil)
        XCTAssertNil(GitLabCodeHostProvider.map(request).webURL)
        let pipeline = GitLabPipeline(id: 1, name: nil, ref: nil, sha: nil, status: "success", webURL: "javascript:alert(1)",
                                      createdAt: nil, startedAt: nil, finishedAt: nil)
        XCTAssertNil(GitLabCodeHostProvider.map(pipeline).webURL)

        let azure = AzureRepository(id: "g", name: "r", project: nil, defaultBranch: nil, webUrl: "tel:1", isDisabled: nil)
        XCTAssertNil(AzureDevOpsCodeHostProvider.map(azure, organization: "o").webURL)
        let azurePull = AzurePullRequest(pullRequestId: 3, title: "t", createdBy: nil, creationDate: nil, isDraft: nil,
                                         sourceRefName: nil, targetRefName: nil)
        XCTAssertNil(AzureDevOpsCodeHostProvider.map(azurePull, repositoryURL: URL(string: "sms:1")).webURL)
        XCTAssertEqual(AzureDevOpsCodeHostProvider.map(azurePull, repositoryURL: URL(string: "https://dev.azure.com/o/p/_git/r")).webURL?.absoluteString,
                       "https://dev.azure.com/o/p/_git/r/pullrequest/3")
    }

    func testReleaseLinksNeedAWebRepositoryURL() {
        var repository = CodeHostFixtures.repository(path: "o/r")
        repository.webURL = URL(string: "tel:+15555550100")

        XCTAssertNil(CodeHostWebLinks.tag("v1", in: repository))
        XCTAssertNil(CodeHostWebLinks.compare("v1", "v2", in: repository))
        XCTAssertNil(CodeHostWebLinks.pullRequest(1, in: repository))
    }

    // MARK: - Token cleared after the save

    private func makeEngine(reconnect account: AccountModel? = nil, keychain: MockKeyStorable, storage: MockPersistentStorable) -> CodeHostConnectionViewModel {
        CodeHostConnectionViewModel(host: .gitlab, reconnectAccount: account, storage: storage, keychain: keychain,
                                    analytics: MockAnalyticsTracker(),
                                    providers: MockCodeHostProviderFactory(provider: MockCodeHostProvider(host: .gitlab)))
    }

    func testSavingClearsTheValidatedCredentials() async throws {
        let keychain = MockKeyStorable()
        let storage = MockPersistentStorable()
        let sut = makeEngine(keychain: keychain, storage: storage)
        sut.uiState.token = "glpat-secret"
        sut.uiState.instanceURL = "git.example.com"
        _ = await sut.validate()
        XCTAssertNotNil(sut.uiState.validatedCredentials)

        await sut.save()

        XCTAssertTrue(sut.uiState.isSaved)
        XCTAssertNil(sut.uiState.validatedCredentials, "no copy of the token stays in memory")
        XCTAssertEqual(sut.uiState.token, "")
        XCTAssertEqual(sut.uiState.locationLabel, "git.example.com", "the review keeps where the account lives")
        let saved = try await storage.fetchAll(AccountModel.self)
        let account = try XCTUnwrap(saved.first)
        XCTAssertEqual(CodeHostCredentials.load(accountId: account.id, keychain: keychain)?.token, "glpat-secret")

        await sut.save()
        let accounts = try await storage.fetchAll(AccountModel.self)
        XCTAssertEqual(accounts.count, 1, "a second save creates nothing")
    }

    func testReconnectClearsTheValidatedCredentials() async throws {
        let keychain = MockKeyStorable()
        let storage = MockPersistentStorable()
        let account = CodeHostFixtures.account(.gitlab, id: "gl-1")
        try await storage.save(account, id: account.id)
        CodeHostCredentials(host: .gitlab, token: "old", instanceURL: URL(string: "https://git.example.com")).save(accountId: account.id, keychain: keychain)
        let sut = makeEngine(reconnect: account, keychain: keychain, storage: storage)
        sut.uiState.token = "new-secret"

        let replaced = await sut.reconnect()

        XCTAssertTrue(replaced)
        XCTAssertNil(sut.uiState.validatedCredentials)
        XCTAssertEqual(CodeHostCredentials.load(accountId: account.id, keychain: keychain)?.token, "new-secret")
    }
}

/// What a redirect delegate answered.
private final class RedirectAnswer: @unchecked Sendable {
    private let lock = NSLock()
    private var _request: URLRequest?
    private var _answered = false

    var request: URLRequest? { lock.withLock { _request } }
    var answered: Bool { lock.withLock { _answered } }

    func set(_ request: URLRequest?) {
        lock.withLock {
            _request = request
            _answered = true
        }
    }
}
