import XCTest
@testable import StackConnect

/// Regression: deleting a code host account left its relay hooks (and the
/// Azure DevOps service hooks behind them), so re-adding the account made
/// every run start two Live Activities. Over the real cascade, service and
/// registrar (hosts and relay stubbed): every hook of the deleted account
/// goes from the relay, and best effort from the host, even when a step
/// fails; the local delete always completes.
@MainActor
final class AccountDeletionHooksTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var relay: MockPushRelayClient!
    private var transport: StubCodeHostTransport!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        relay = MockPushRelayClient(identity: .fixture)
        transport = StubCodeHostTransport()
    }

    private func makeService() -> CIPushSubscriptionService {
        let registrar = CodeHostCIWebhookRegistrar(relay: relay, providers: LiveCodeHostProviderFactory(transport: transport),
                                                   keychain: keychain, storage: storage)
        return CIPushSubscriptionService(registrar: registrar, store: CIPushSubscriptionStore(storage: storage),
                                         observer: MockTokenObserver(), alerts: MockAlertTokenRefresher(), storage: storage,
                                         preferences: InMemoryPushAlertPreferencesStore())
    }

    private func delete(_ account: AccountModel) async throws {
        try await AccountCascadeDeleter.delete(account, storage: storage, keychain: keychain, ciPushSubscriptions: makeService(),
                                               appStorePush: nil, googlePlayRevenue: nil)
    }

    private func subscription(_ account: AccountModel, host: CodeHostKind, path: String, hookId: String,
                              externalId: String? = nil) -> CIPushSubscription {
        CIPushSubscription(accountId: account.id, host: host, repositoryId: "\(host.rawValue):\(path)", repositoryName: path,
                           scope: .mine, hookId: hookId, hookURL: "https://relay.test/ci/\(host.rawValue)/\(hookId)",
                           enabledAt: Date(timeIntervalSince1970: 1_800_000_000), externalId: externalId)
    }

    private func seed(_ account: AccountModel, credentials: CodeHostCredentials, subscriptions: [CIPushSubscription],
                      repositories: [CodeRepository] = []) async throws {
        try await storage.save(account, id: account.id)
        credentials.save(accountId: account.id, keychain: keychain)
        let store = CIPushSubscriptionStore(storage: storage)
        for subscription in subscriptions {
            await store.save(subscription)
        }
        if !repositories.isEmpty {
            try await storage.save(CodeRepositoryListCache(accountId: account.id, repositories: repositories, fetchedAt: Date()),
                                   id: CodeRepositoryListCache.storageId(accountId: account.id))
        }
    }

    private func accountIsGone(_ account: AccountModel) async throws -> Bool {
        let stored = try await storage.fetch(AccountModel.self, id: account.id)
        return stored == nil && keychain.object(forKey: CodeHostCredentials.storageKey(accountId: account.id)) as CodeHostCredentials? == nil
    }

    // MARK: - Azure DevOps

    private let azureSubscriptions = "/CONTOSO/_apis/hooks/subscriptions"

    /// The organization's service hooks as Azure lists them.
    private func listAzure(_ items: [(id: String, url: String)]) {
        let values = items.map { #"{"id":"\#($0.id)","eventType":"build.complete","consumerInputs":{"url":"\#($0.url)"}}"# }
        transport.on(azureSubscriptions, method: "GET", body: #"{"count":\#(items.count),"value":[\#(values.joined(separator: ","))]}"#)
    }

    private func azureDeletes() -> [String] {
        transport.requests.filter { $0.httpMethod == "DELETE" }.compactMap { $0.url?.lastPathComponent }
    }

    func testDeletingAnAzureAccountRemovesEveryRelayHookAndServiceHook() async throws {
        let azure = CodeHostFixtures.account(.azureDevOps, id: "az.1")
        let hooks = ["h-ios", "h-serving", "h-android"]
        try await seed(azure, credentials: CodeHostCredentials(host: .azureDevOps, token: "pat", organization: "CONTOSO"),
                       subscriptions: zip(["ios", "serving", "android"], hooks).map {
                           subscription(azure, host: .azureDevOps, path: "CONTOSO/Fleet/\($0.0)", hookId: $0.1, externalId: "guid-\($0.0)")
                       })
        listAzure(hooks.map { (id: "sub-\($0)", url: "https://relay.test/ci/azureDevOps/\($0)") })
        for hook in hooks {
            transport.on("\(azureSubscriptions)/sub-\(hook)", method: "DELETE", status: 204, body: "")
        }

        try await delete(azure)

        XCTAssertEqual(relay.deletedHookIds, hooks)
        XCTAssertEqual(azureDeletes(), hooks.map { "sub-\($0)" })
        let left = await CIPushSubscriptionStore(storage: storage).subscriptions()
        XCTAssertTrue(left.isEmpty)
        let gone = try await accountIsGone(azure)
        XCTAssertTrue(gone)
    }

    /// Azure DevOps timing out (retryable) used to throw before the relay
    /// hook was deleted, and the subscription row went anyway: the relay
    /// hook was left behind for good.
    func testAnAzureFailureStillDeletesTheRelayHooksAndTheAccount() async throws {
        let azure = CodeHostFixtures.account(.azureDevOps, id: "az.1")
        try await seed(azure, credentials: CodeHostCredentials(host: .azureDevOps, token: "pat", organization: "CONTOSO"),
                       subscriptions: [
                           subscription(azure, host: .azureDevOps, path: "CONTOSO/Fleet/ios", hookId: "h-ios", externalId: "guid-ios"),
                           subscription(azure, host: .azureDevOps, path: "CONTOSO/Fleet/android", hookId: "h-android", externalId: "guid-android")
                       ])
        transport.on(azureSubscriptions, method: "GET", status: 503, body: "")

        try await delete(azure)

        XCTAssertEqual(relay.deletedHookIds, ["h-ios", "h-android"])
        let gone = try await accountIsGone(azure)
        XCTAssertTrue(gone)
    }

    func testARelayFailureStillRemovesTheServiceHooksAndTheAccount() async throws {
        let azure = CodeHostFixtures.account(.azureDevOps, id: "az.1")
        relay.deleteHookError = .server(statusCode: 500)
        try await seed(azure, credentials: CodeHostCredentials(host: .azureDevOps, token: "pat", organization: "CONTOSO"),
                       subscriptions: [
                           subscription(azure, host: .azureDevOps, path: "CONTOSO/Fleet/ios", hookId: "h-ios", externalId: "guid-ios"),
                           subscription(azure, host: .azureDevOps, path: "CONTOSO/Fleet/android", hookId: "h-android", externalId: "guid-android")
                       ])
        listAzure([(id: "sub-ios", url: "https://relay.test/ci/azureDevOps/h-ios"),
                   (id: "sub-android", url: "https://relay.test/ci/azureDevOps/h-android")])
        transport.on("\(azureSubscriptions)/sub-ios", method: "DELETE", status: 204, body: "")
        transport.on("\(azureSubscriptions)/sub-android", method: "DELETE", status: 204, body: "")

        try await delete(azure)

        XCTAssertEqual(relay.deletedHookIds, ["h-ios", "h-android"], "Each hook is tried")
        XCTAssertEqual(azureDeletes(), ["sub-ios", "sub-android"])
        let gone = try await accountIsGone(azure)
        XCTAssertTrue(gone)
    }

    /// The device list lost the rows (or an older build never had them):
    /// the relay's hooks of the account's repositories go anyway, however
    /// the organization was spelled.
    func testRelayHooksMissingFromTheDeviceListGoToo() async throws {
        let azure = CodeHostFixtures.account(.azureDevOps, id: "az.1")
        try await seed(azure, credentials: CodeHostCredentials(host: .azureDevOps, token: "pat", organization: "CONTOSO"),
                       subscriptions: [],
                       repositories: [CodeHostFixtures.repository(.azureDevOps, path: "CONTOSO/Fleet/ios", id: "guid-ios")])
        relay.hookList = [
            PushRelayHookSummary(hookId: "h-old", host: "azureDevOps", repositoryId: "azureDevOps:contoso/Fleet/ios",
                                 repositoryName: "contoso/Fleet/ios", scope: .mine, url: "https://relay.test/ci/azureDevOps/h-old"),
            PushRelayHookSummary(hookId: "h-gh", host: "github", repositoryId: "github:octo/hello",
                                 repositoryName: "octo/hello", scope: .mine, url: "https://relay.test/ci/github/h-gh")
        ]
        listAzure([(id: "sub-old", url: "https://relay.test/ci/azureDevOps/h-old")])
        transport.on("\(azureSubscriptions)/sub-old", method: "DELETE", status: 204, body: "")

        try await delete(azure)

        XCTAssertEqual(relay.deletedHookIds, ["h-old"], "Another host's hook stays")
        XCTAssertEqual(azureDeletes(), ["sub-old"])
    }

    // MARK: - GitHub

    func testDeletingAGitHubAccountRemovesItsHooksEvenWhenGitHubFails() async throws {
        let github = CodeHostFixtures.account(.github, id: "gh.1")
        try await seed(github, credentials: CodeHostCredentials(host: .github, token: "ghp"),
                       subscriptions: [
                           subscription(github, host: .github, path: "octo/a", hookId: "h-a"),
                           subscription(github, host: .github, path: "octo/b", hookId: "h-b")
                       ])
        transport.on("/repos/octo/a/hooks", method: "GET", status: 503, body: "")
        transport.on("/repos/octo/b/hooks", method: "GET", body: #"[{"id":9,"config":{"url":"https://relay.test/ci/github/h-b"}}]"#)
        transport.on("/repos/octo/b/hooks/9", method: "DELETE", status: 204, body: "")

        try await delete(github)

        XCTAssertEqual(relay.deletedHookIds, ["h-a", "h-b"])
        XCTAssertEqual(transport.requests.filter { $0.httpMethod == "DELETE" }.map { $0.url?.path }, ["/repos/octo/b/hooks/9"])
        let gone = try await accountIsGone(github)
        XCTAssertTrue(gone)
    }

    // MARK: - GitLab

    func testDeletingAGitLabAccountRemovesItsHooks() async throws {
        let gitlab = CodeHostFixtures.account(.gitlab, id: "gl.1")
        try await seed(gitlab, credentials: CodeHostCredentials(host: .gitlab, token: "glpat", instanceURL: URL(string: "https://gitlab.com")),
                       subscriptions: [
                           subscription(gitlab, host: .gitlab, path: "group/app", hookId: "h-app", externalId: "15"),
                           subscription(gitlab, host: .gitlab, path: "group/api", hookId: "h-api", externalId: "16")
                       ])
        transport.on("/api/v4/projects/15/hooks", method: "GET", body: #"[{"id":77,"url":"https://relay.test/ci/gitlab/h-app","push_events":false}]"#)
        transport.on("/api/v4/projects/15/hooks/77", method: "DELETE", status: 204, body: "")
        // The token lost access to the second project: its relay hook goes anyway.
        transport.on("/api/v4/projects/16/hooks", method: "GET", status: 403, body: "")
        relay.deleteHookError = nil

        try await delete(gitlab)

        XCTAssertEqual(relay.deletedHookIds, ["h-app", "h-api"])
        XCTAssertEqual(transport.requests.filter { $0.httpMethod == "DELETE" }.map { $0.url?.path }, ["/api/v4/projects/15/hooks/77"])
        let gone = try await accountIsGone(gitlab)
        XCTAssertTrue(gone)
    }

    // MARK: - Cascade wiring

    func testTheCascadeHandsTheAccountsRepositoryListToTheCleanup() async throws {
        let azure = CodeHostFixtures.account(.azureDevOps, id: "az.1")
        let repository = CodeHostFixtures.repository(.azureDevOps, path: "CONTOSO/Fleet/ios", id: "guid-ios")
        try await seed(azure, credentials: CodeHostCredentials(host: .azureDevOps, token: "pat", organization: "CONTOSO"),
                       subscriptions: [], repositories: [repository])
        let service = MockCIPushSubscriptionService()

        try await AccountCascadeDeleter.delete(azure, storage: storage, keychain: keychain, ciPushSubscriptions: service)

        XCTAssertEqual(service.removedRepositories[azure.id], [repository], "Read before the cascade drops the list")
    }
}
