import XCTest
@testable import StackConnect

/// `CodeHostCIWebhookRegistrar`: the relay's hook first, then the GitHub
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
    /// Every category on.
    private let allEvents = PushWebhookEvents.all
    private let allEventsWithoutSecurity = PushWebhookEvents.withoutSecurity(PushWebhookEvents.all)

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

    private func makeRegistrar() -> CodeHostCIWebhookRegistrar {
        CodeHostCIWebhookRegistrar(relay: relay, providers: LiveCodeHostProviderFactory(transport: transport),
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

        let subscription = try await makeRegistrar().register(repository: repository, account: account, scope: .mine, events: allEvents)

        XCTAssertEqual(relay.registerCalls, 1, "The device registers lazily, with the first repository")
        let request = try XCTUnwrap(relay.createdHooks.first)
        XCTAssertEqual(request, PushRelayHookRequest(host: "github", accountId: "code.1", repositoryId: "github:octo/hello",
                                                     repositoryName: "octo/hello", scope: .mine, actorLogins: ["octocat"]))
        let post = try body(transport.requests.first { $0.httpMethod == "POST" })
        XCTAssertEqual(post["name"] as? String, "web")
        XCTAssertEqual(post["active"] as? Bool, true)
        XCTAssertEqual(post["events"] as? [String], allEvents)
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

        _ = try await makeRegistrar().register(repository: repository, account: account, scope: .all, events: allEvents)

        XCTAssertTrue(transport.requests.filter { $0.httpMethod == "POST" }.isEmpty, "No second webhook")
        let patch = try body(transport.requests(to: "\(hooksPath)/77").first)
        XCTAssertNil(patch["name"])
        XCTAssertEqual(patch["active"] as? Bool, true)
        XCTAssertEqual(patch["events"] as? [String], allEvents)
        XCTAssertEqual((patch["config"] as? [String: String])?["secret"], "whsec")
        XCTAssertEqual(relay.createdHooks.first?.scope, .all)
    }

    func testRegisterFetchesTheLoginWhenTodayDoesNotKnowIt() async throws {
        try await storage.delete(CodeHostAccountSnapshot.self, id: CodeHostAccountSnapshot.storageId(accountId: account.id))
        transport.on("/user", method: "GET", body: #"{"login":"Mona","name":"Mona Lisa"}"#)
        transport.on(hooksPath, method: "GET", body: "[]")
        transport.on(hooksPath, method: "POST", status: 201, body: #"{"id":1,"config":{"url":"https://relay.test/ci/github/hook-1"}}"#)

        _ = try await makeRegistrar().register(repository: repository, account: account, scope: .mine, events: allEvents)

        XCTAssertEqual(relay.createdHooks.first?.actorLogins, ["mona"])
    }

    func testMissingHookPermissionMapsTo404And403() async {
        for status in [403, 404] {
            setUpTransport()
            transport.on(hooksPath, method: "GET", status: status, body: #"{"message":"Not Found"}"#)
            // A refused list falls back to creating, refused too.
            transport.on(hooksPath, method: "POST", status: status, body: #"{"message":"Not Found"}"#)
            do {
                _ = try await makeRegistrar().register(repository: repository, account: account, scope: .mine, events: allEvents)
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
            _ = try await makeRegistrar().register(repository: repository, account: account, scope: .mine, events: allEvents)
            XCTFail("Expected invalidToken")
        } catch {
            XCTAssertEqual(error as? CIWebhookError, .invalidToken(.github))
        }
    }

    func testServerErrorIsRetryableAndANewRelayHookIsRolledBack() async {
        transport.on(hooksPath, method: "GET", body: "[]")
        transport.on(hooksPath, method: "POST", status: 502, body: "")

        do {
            _ = try await makeRegistrar().register(repository: repository, account: account, scope: .mine, events: allEvents)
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

        _ = try? await makeRegistrar().register(repository: repository, account: account, scope: .mine, events: allEvents)

        XCTAssertTrue(relay.deletedHookIds.isEmpty)
    }

    func testRelayFailureMapsToARelayError() async {
        relay.createHookError = .server(statusCode: 500)

        do {
            _ = try await makeRegistrar().register(repository: repository, account: account, scope: .mine, events: allEvents)
            XCTFail("Expected a relay error")
        } catch {
            XCTAssertEqual(error as? CIWebhookError, .relay(.server(statusCode: 500)))
        }
        XCTAssertTrue(transport.requests.isEmpty, "GitHub is not touched")
    }

    func testEveryCodeHostIsSupported() {
        XCTAssertEqual(CodeHostCIWebhookRegistrar.supportedHosts, Set(CodeHostKind.allCases))
    }

    func testMissingTokenIsMissingCredentials() async {
        keychain.removeObject(forKey: CodeHostCredentials.storageKey(accountId: account.id))

        do {
            _ = try await makeRegistrar().register(repository: repository, account: account, scope: .mine, events: allEvents)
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

    // MARK: - Events (Phase 3)

    func testRegisterSendsTheEventsItIsGiven() async throws {
        transport.on(hooksPath, method: "GET", body: "[]")
        transport.on(hooksPath, method: "POST", status: 201, body: #"{"id":77,"config":{"url":"https://relay.test/ci/github/hook-1"}}"#)

        _ = try await makeRegistrar().register(repository: repository, account: account, scope: .mine, events: PushWebhookEvents.base)

        let post = try body(transport.requests.first { $0.httpMethod == "POST" })
        XCTAssertEqual(post["events"] as? [String], ["workflow_run", "workflow_job"])
    }

    func testAListWithoutSecurityEventsRefusedIsNotRetried() async {
        transport.on(hooksPath, method: "GET", body: "[]")
        transport.on(hooksPath, method: "POST", status: 422, body: #"{"message":"Validation Failed"}"#)

        do {
            _ = try await makeRegistrar().register(repository: repository, account: account, scope: .mine,
                                                   events: ["workflow_run", "workflow_job", "release"])
            XCTFail("Expected rejected")
        } catch {
            XCTAssertEqual(error as? CIWebhookError, .rejected(.github))
        }
        XCTAssertEqual(transport.requests.filter { $0.httpMethod == "POST" }.count, 1)
    }

    func testCreateRetriesWithoutTheSecurityEventsWhenGitHubRefusesThem() async throws {
        transport.on(hooksPath, method: "GET", body: "[]")
        transport.on(hooksPath, method: "POST", status: 422, body: #"{"message":"Validation Failed"}"#, bodyContains: "dependabot_alert")
        transport.on(hooksPath, method: "POST", status: 201, body: #"{"id":77,"config":{"url":"https://relay.test/ci/github/hook-1"}}"#)

        _ = try await makeRegistrar().register(repository: repository, account: account, scope: .mine, events: allEvents)

        let posts = transport.requests.filter { $0.httpMethod == "POST" }
        XCTAssertEqual(posts.count, 2)
        XCTAssertEqual(try body(posts[0])["events"] as? [String], allEvents)
        XCTAssertEqual(try body(posts[1])["events"] as? [String], allEventsWithoutSecurity)
        XCTAssertTrue(relay.deletedHookIds.isEmpty, "The relay hook stays")
    }

    func testAPatchRefusedTwiceIsRejected() async {
        transport.on(hooksPath, method: "GET", body: #"[{"id":77,"events":["push"],"config":{"url":"https://relay.test/ci/github/hook-1"}}]"#)
        transport.on("\(hooksPath)/77", method: "PATCH", status: 422, body: "{}")

        do {
            _ = try await makeRegistrar().register(repository: repository, account: account, scope: .mine, events: allEvents)
            XCTFail("Expected rejected")
        } catch {
            XCTAssertEqual(error as? CIWebhookError, .rejected(.github))
        }
        XCTAssertEqual(transport.requests(to: "\(hooksPath)/77").count, 2, "Once with, once without the security events")
    }

    func testUpdateEventsPatchesOnlyTheEventsOfAnOutdatedWebhook() async throws {
        transport.on(hooksPath, method: "GET",
                     body: #"[{"id":77,"events":["workflow_run","workflow_job"],"config":{"url":"https://relay.test/ci/github/hook-1"}}]"#)
        transport.on("\(hooksPath)/77", method: "PATCH", body: #"{"id":77}"#)

        let updated = try await makeRegistrar().updateEvents(of: .fixture(), account: account, events: allEvents)

        XCTAssertTrue(updated)
        let patch = try body(transport.requests(to: "\(hooksPath)/77").first)
        XCTAssertEqual(patch["events"] as? [String], allEvents)
        XCTAssertEqual(patch["active"] as? Bool, true)
        XCTAssertNil(patch["config"], "The secret is never sent again (the device doesn't keep it)")
    }

    func testUpdateEventsLeavesAnUpToDateWebhookAlone() async throws {
        for events in [allEvents, allEventsWithoutSecurity.reversed()] {
            setUpTransport()
            let list = events.map { "\"\($0)\"" }.joined(separator: ",")
            transport.on(hooksPath, method: "GET", body: #"[{"id":77,"events":["# + list + #"],"config":{"url":"https://relay.test/ci/github/hook-1"}}]"#)

            let updated = try await makeRegistrar().updateEvents(of: .fixture(), account: account, events: allEvents)

            XCTAssertFalse(updated)
            XCTAssertTrue(transport.requests.filter { $0.httpMethod == "PATCH" }.isEmpty)
        }
    }

    func testUpdateEventsRetriesWithoutTheSecurityEvents() async throws {
        transport.on(hooksPath, method: "GET", body: #"[{"id":77,"events":["workflow_run"],"config":{"url":"https://relay.test/ci/github/hook-1"}}]"#)
        transport.on("\(hooksPath)/77", method: "PATCH", status: 422, body: "{}", bodyContains: "secret_scanning_alert")
        transport.on("\(hooksPath)/77", method: "PATCH", body: #"{"id":77}"#)

        let updated = try await makeRegistrar().updateEvents(of: .fixture(), account: account, events: allEvents)

        XCTAssertTrue(updated)
        let patches = transport.requests(to: "\(hooksPath)/77")
        XCTAssertEqual(patches.count, 2)
        XCTAssertEqual(try body(patches[1])["events"] as? [String], allEventsWithoutSecurity)
    }

    func testUpdateEventsPatchesTheComputedList() async throws {
        transport.on(hooksPath, method: "GET", body: #"[{"id":77,"events":["# + allEvents.map { "\"\($0)\"" }.joined(separator: ",") + #"],"config":{"url":"https://relay.test/ci/github/hook-1"}}]"#)
        transport.on("\(hooksPath)/77", method: "PATCH", body: #"{"id":77}"#)
        let wanted = PushWebhookEvents.events(for: .all(false, except: [.prComment: true]))

        let updated = try await makeRegistrar().updateEvents(of: .fixture(), account: account, events: wanted)

        XCTAssertTrue(updated, "Every event no longer wanted goes")
        let patch = try body(transport.requests(to: "\(hooksPath)/77").first)
        XCTAssertEqual(patch["events"] as? [String],
                       ["workflow_run", "workflow_job", "pull_request_review", "pull_request_review_comment", "issue_comment"])
    }

    func testUpdateEventsComparesWithTheComputedList() async throws {
        let wanted = PushWebhookEvents.events(for: .all(false, except: [.release: true, .securityAlert: true]))
        for current in [wanted, PushWebhookEvents.withoutSecurity(wanted).reversed()] {
            setUpTransport()
            let list = current.map { "\"\($0)\"" }.joined(separator: ",")
            transport.on(hooksPath, method: "GET", body: #"[{"id":77,"events":["# + list + #"],"config":{"url":"https://relay.test/ci/github/hook-1"}}]"#)

            let updated = try await makeRegistrar().updateEvents(of: .fixture(), account: account, events: wanted)

            XCTAssertFalse(updated, "\(current) is up to date")
            XCTAssertTrue(transport.requests.filter { $0.httpMethod == "PATCH" }.isEmpty)
        }
    }

    func testUpdateEventsSkipsAWebhookGoneFromTheHost() async throws {
        transport.on(hooksPath, method: "GET", body: #"[{"id":5,"events":["push"],"config":{"url":"https://other.example/hook"}}]"#)

        let updated = try await makeRegistrar().updateEvents(of: .fixture(), account: account, events: allEvents)

        XCTAssertFalse(updated)
        XCTAssertTrue(transport.requests.filter { $0.httpMethod == "PATCH" }.isEmpty)
    }

    // MARK: - Messages

    func testMissingPermissionMessageNamesTheGitHubPermission() {
        let message = CIWebhookError.missingPermission(.github).message
        XCTAssertTrue(message.contains("admin:repo_hook"))
        XCTAssertTrue(message.contains("Webhooks"))
    }

    // Regression: an App Attest failure read "StackConnect's push service
    // didn't answer", though the push service was never reached.
    func testAttestationFailureHasItsOwnMessageNotTheGenericOne() {
        let message = CIWebhookError.relay(.attestationFailed).message
        let generic = CIWebhookError.relay(.server(statusCode: 500)).message

        XCTAssertEqual(message, PushRelayError.attestationFailedMessage)
        XCTAssertNotEqual(message, generic)
        XCTAssertFalse(PushRelayError.attestationFailedMessage.isEmpty)
        XCTAssertNotEqual(PushRelayError.attestationFailedMessage, generic)
    }

    func testAttestationFailureKeepsTheTryAgainAction() {
        XCTAssertTrue(CIWebhookError.relay(.attestationFailed).isRetryable)
    }

    func testAttestationFailureMessageIsSharedByEveryPushScreen() {
        let expected = PushRelayError.attestationFailedMessage

        XCTAssertEqual(AppStorePushError.relay(.attestationFailed).message, expected)
        XCTAssertEqual(AppStorePushSettingsViewModel.revenueMessage(for: .relay(.attestationFailed)), expected)
        XCTAssertEqual(GooglePlayRevenueAlertError.relay(.attestationFailed).message, expected)
    }

    private func setUpTransport() {
        transport = StubCodeHostTransport()
    }
}
