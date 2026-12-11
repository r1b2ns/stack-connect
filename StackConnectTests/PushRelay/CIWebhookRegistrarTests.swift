import XCTest
@testable import StackConnect

/// `GitHubCIWebhookRegistrar`: the relay's hook first, then the GitHub
/// webhook (created, or reconciled by URL), removal by URL, and the error
/// mapping (403 / 404 → missing permission, 401 → bad token, 5xx → retry).
@MainActor
final class CIWebhookRegistrarTests: XCTestCase {

    private let hooksPath = "/repos/octo/hello/hooks"
    private let relayURL = "https://relay.test/ci/github/hook-1"

    private var transport: StubCodeHostTransport!
    private var relay: MockPushRelayClient!
    private var keychain: MockKeyStorable!
    private var storage: MockPersistentStorable!
    private let account = CodeHostFixtures.account(.github, id: "code.1")
    private let repository = CodeHostFixtures.repository(.github, path: "octo/hello")

    override func setUp() async throws {
        try await super.setUp()
        transport = StubCodeHostTransport()
        relay = MockPushRelayClient()
        keychain = MockKeyStorable()
        storage = MockPersistentStorable()
        CodeHostCredentials(host: .github, token: "ghp_test").save(accountId: account.id, keychain: keychain)
        try await storage.save(CodeHostAccountSnapshot(accountId: account.id, user: CodeHostUser(login: "OctoCat"), watchedRepositoryIds: []),
                               id: CodeHostAccountSnapshot.storageId(accountId: account.id))
    }

    private func makeRegistrar() -> GitHubCIWebhookRegistrar {
        GitHubCIWebhookRegistrar(relay: relay, providers: LiveCodeHostProviderFactory(transport: transport),
                                 keychain: keychain, storage: storage, now: { Date(timeIntervalSince1970: 1_800_000_000) })
    }

    private func body(_ request: URLRequest?) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request?.httpBody)) as? [String: Any])
    }

    // MARK: - Register

    func testRegisterCreatesTheRelayHookThenTheGitHubWebhook() async throws {
        transport.on(hooksPath, method: "GET", body: "[]")
        transport.on(hooksPath, method: "POST", status: 201,
                     body: #"{"id":77,"active":true,"events":["workflow_run","workflow_job"],"config":{"url":"https://relay.test/ci/github/hook-1"}}"#)

        let subscription = try await makeRegistrar().register(repository: repository, account: account, scope: .mine)

        XCTAssertEqual(relay.registerCalls, 1, "The device registers lazily, with the first repository")
        let request = try XCTUnwrap(relay.createdHooks.first)
        XCTAssertEqual(request, PushRelayHookRequest(host: "github", accountId: "code.1", repositoryId: "github:octo/hello",
                                                     repositoryName: "octo/hello", scope: .mine, actorLogins: ["octocat"]))
        let post = try body(transport.requests.first { $0.httpMethod == "POST" })
        XCTAssertEqual(post["name"] as? String, "web")
        XCTAssertEqual(post["active"] as? Bool, true)
        XCTAssertEqual(post["events"] as? [String], ["workflow_run", "workflow_job"])
        let config = try XCTUnwrap(post["config"] as? [String: String])
        XCTAssertEqual(config, ["url": relayURL, "content_type": "json", "secret": "whsec", "insecure_ssl": "0"])
        XCTAssertEqual(transport.requests.first?.value(forHTTPHeaderField: "Authorization"), "Bearer ghp_test")
        XCTAssertEqual(subscription, CIPushSubscription(accountId: "code.1", host: .github, repositoryId: "github:octo/hello",
                                                        repositoryName: "octo/hello", scope: .mine, hookId: "hook-1",
                                                        hookURL: relayURL, enabledAt: Date(timeIntervalSince1970: 1_800_000_000)))
    }

    func testRegisterPatchesAWebhookThatAlreadyDeliversToTheRelayURL() async throws {
        transport.on(hooksPath, method: "GET",
                     body: #"[{"id":5,"active":true,"events":["push"],"config":{"url":"https://other.example/hook"}},{"id":77,"active":false,"events":["push"],"config":{"url":"https://relay.test/ci/github/hook-1"}}]"#)
        transport.on("\(hooksPath)/77", method: "PATCH", body: #"{"id":77}"#)

        _ = try await makeRegistrar().register(repository: repository, account: account, scope: .all)

        XCTAssertTrue(transport.requests.filter { $0.httpMethod == "POST" }.isEmpty, "No second webhook")
        let patch = try body(transport.requests(to: "\(hooksPath)/77").first)
        XCTAssertNil(patch["name"])
        XCTAssertEqual(patch["active"] as? Bool, true)
        XCTAssertEqual(patch["events"] as? [String], ["workflow_run", "workflow_job"])
        XCTAssertEqual((patch["config"] as? [String: String])?["secret"], "whsec")
        XCTAssertEqual(relay.createdHooks.first?.scope, .all)
    }

    func testRegisterFetchesTheLoginWhenTodayDoesNotKnowIt() async throws {
        try await storage.delete(CodeHostAccountSnapshot.self, id: CodeHostAccountSnapshot.storageId(accountId: account.id))
        transport.on("/user", method: "GET", body: #"{"login":"Mona","name":"Mona Lisa"}"#)
        transport.on(hooksPath, method: "GET", body: "[]")
        transport.on(hooksPath, method: "POST", status: 201, body: #"{"id":1,"config":{"url":"https://relay.test/ci/github/hook-1"}}"#)

        _ = try await makeRegistrar().register(repository: repository, account: account, scope: .mine)

        XCTAssertEqual(relay.createdHooks.first?.actorLogins, ["mona"])
    }

    func testMissingHookPermissionMapsTo404And403() async {
        for status in [403, 404] {
            setUpTransport()
            transport.on(hooksPath, method: "GET", status: status, body: #"{"message":"Not Found"}"#)
            do {
                _ = try await makeRegistrar().register(repository: repository, account: account, scope: .mine)
                XCTFail("Expected missingPermission for \(status)")
            } catch {
                XCTAssertEqual(error as? CIWebhookError, .missingPermission(.github), "status \(status)")
                XCTAssertFalse((error as? CIWebhookError)?.isRetryable ?? true)
            }
        }
    }

    func testBadTokenMapsToInvalidToken() async {
        transport.on(hooksPath, method: "GET", status: 401, body: #"{"message":"Bad credentials"}"#)

        do {
            _ = try await makeRegistrar().register(repository: repository, account: account, scope: .mine)
            XCTFail("Expected invalidToken")
        } catch {
            XCTAssertEqual(error as? CIWebhookError, .invalidToken(.github))
        }
    }

    func testServerErrorIsRetryableAndANewRelayHookIsRolledBack() async {
        transport.on(hooksPath, method: "GET", body: "[]")
        transport.on(hooksPath, method: "POST", status: 502, body: "")

        do {
            _ = try await makeRegistrar().register(repository: repository, account: account, scope: .mine)
            XCTFail("Expected a retryable error")
        } catch {
            let webhookError = error as? CIWebhookError
            XCTAssertEqual(webhookError, .codeHost(.server(statusCode: 502), .github))
            XCTAssertTrue(webhookError?.isRetryable ?? false)
        }
        XCTAssertEqual(relay.deletedHookIds, ["hook-1"], "The relay hook created just now goes")
    }

    func testAnExistingRelayHookIsKeptWhenGitHubFails() async {
        relay.hookIsNew = false
        transport.on(hooksPath, method: "GET", status: 500, body: "")

        _ = try? await makeRegistrar().register(repository: repository, account: account, scope: .mine)

        XCTAssertTrue(relay.deletedHookIds.isEmpty)
    }

    func testRelayFailureMapsToARelayError() async {
        relay.createHookError = .server(statusCode: 500)

        do {
            _ = try await makeRegistrar().register(repository: repository, account: account, scope: .mine)
            XCTFail("Expected a relay error")
        } catch {
            XCTAssertEqual(error as? CIWebhookError, .relay(.server(statusCode: 500)))
        }
        XCTAssertTrue(transport.requests.isEmpty, "GitHub is not touched")
    }

    func testOtherHostsAreNotSupportedYet() async {
        let gitlab = CodeHostFixtures.repository(.gitlab, path: "group/app")

        do {
            _ = try await makeRegistrar().register(repository: gitlab, account: CodeHostFixtures.account(.gitlab), scope: .mine)
            XCTFail("Expected hostNotSupported")
        } catch {
            XCTAssertEqual(error as? CIWebhookError, .hostNotSupported(.gitlab))
        }
        XCTAssertTrue(relay.createdHooks.isEmpty)
    }

    func testMissingTokenIsMissingCredentials() async {
        keychain.removeObject(forKey: CodeHostCredentials.storageKey(accountId: account.id))

        do {
            _ = try await makeRegistrar().register(repository: repository, account: account, scope: .mine)
            XCTFail("Expected missingCredentials")
        } catch {
            XCTAssertEqual(error as? CIWebhookError, .missingCredentials)
        }
    }

    // MARK: - Unregister

    func testUnregisterDeletesTheWebhookFoundByURLThenTheRelayHook() async throws {
        transport.on(hooksPath, method: "GET",
                     body: #"[{"id":5,"config":{"url":"https://other.example/hook"}},{"id":77,"config":{"url":"https://relay.test/ci/github/hook-1"}}]"#)
        transport.on("\(hooksPath)/77", method: "DELETE", status: 204, body: "")

        try await makeRegistrar().unregister(.fixture(), account: account)

        XCTAssertEqual(transport.requests.filter { $0.httpMethod == "DELETE" }.map { $0.url?.path }, ["\(hooksPath)/77"])
        XCTAssertEqual(relay.deletedHookIds, ["hook-1"])
    }

    func testUnregisterToleratesHooksAlreadyGone() async throws {
        transport.on(hooksPath, method: "GET", body: "[]")
        relay.deleteHookError = .notFound

        try await makeRegistrar().unregister(.fixture(), account: account)

        XCTAssertEqual(relay.deletedHookIds, ["hook-1"])
    }

    func testUnregisterWithoutPermissionStillRemovesTheRelayHook() async throws {
        transport.on(hooksPath, method: "GET", status: 404, body: "")

        try await makeRegistrar().unregister(.fixture(), account: account)

        XCTAssertEqual(relay.deletedHookIds, ["hook-1"])
    }

    func testUnregisterRetriesWhenGitHubDoesNotAnswer() async {
        transport.on(hooksPath, method: "GET", status: 503, body: "")

        do {
            try await makeRegistrar().unregister(.fixture(), account: account)
            XCTFail("Expected a retryable error")
        } catch {
            XCTAssertTrue((error as? CIWebhookError)?.isRetryable ?? false)
        }
        XCTAssertTrue(relay.deletedHookIds.isEmpty, "Kept until the webhook goes")
    }

    func testUnregisterWithoutAccountOnlyRemovesTheRelayHook() async throws {
        try await makeRegistrar().unregister(.fixture(), account: nil)

        XCTAssertTrue(transport.requests.isEmpty)
        XCTAssertEqual(relay.deletedHookIds, ["hook-1"])
    }

    // MARK: - Messages

    func testMissingPermissionMessageNamesTheGitHubPermission() {
        let message = CIWebhookError.missingPermission(.github).message
        XCTAssertTrue(message.contains("admin:repo_hook"))
        XCTAssertTrue(message.contains("Webhooks"))
    }

    private func setUpTransport() {
        transport = StubCodeHostTransport()
    }
}
