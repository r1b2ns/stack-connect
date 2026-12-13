import XCTest
@testable import StackConnect

/// `CodeHostCIWebhookRegistrar` on GitLab (plan `push-subscription.md`,
/// "Phase 3 contract: GitLab"): the relay's hook with the user id and the
/// project id, then the project hook (`/projects/:id/hooks`) with the
/// relay's secret as `token` and GitLab's event flags, updated (never
/// duplicated) when one already delivers to the relay URL; 403 → missing
/// permission; removal by URL.
@MainActor
final class GitLabCIWebhookRegistrarTests: XCTestCase {

    private let hooksPath = "/api/v4/projects/15/hooks"
    private let relayURL = "https://relay.test/ci/gitlab/hook-1"

    private var transport: StubCodeHostTransport!
    private var relay: MockPushRelayClient!
    private var keychain: MockKeyStorable!
    private var storage: MockPersistentStorable!
    private let account = CodeHostFixtures.account(.gitlab, id: "gl.1")
    private let repository = CodeHostFixtures.repository(.gitlab, path: "group/app", id: "15")
    private let allEvents = PushWebhookEvents.GitLab.all

    override func setUp() async throws {
        try await super.setUp()
        transport = StubCodeHostTransport()
        relay = MockPushRelayClient()
        relay.hookToReturn = PushRelayHook(hookId: "hook-1", url: relayURL, secret: "whsec")
        keychain = MockKeyStorable()
        storage = MockPersistentStorable()
        CodeHostCredentials(host: .gitlab, token: "glpat-test", instanceURL: URL(string: "https://gitlab.com"))
            .save(accountId: account.id, keychain: keychain)
        try await storage.save(CodeHostAccountSnapshot(accountId: account.id, user: CodeHostUser(login: "Root", id: "7"), watchedRepositoryIds: []),
                               id: CodeHostAccountSnapshot.storageId(accountId: account.id))
    }

    private func makeRegistrar() -> CodeHostCIWebhookRegistrar {
        CodeHostCIWebhookRegistrar(relay: relay, providers: LiveCodeHostProviderFactory(transport: transport),
                                   keychain: keychain, storage: storage, now: { Date(timeIntervalSince1970: 1_800_000_000) })
    }

    private func body(_ request: URLRequest?) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request?.httpBody)) as? [String: Any])
    }

    private func subscription(externalId: String? = "15") -> CIPushSubscription {
        CIPushSubscription(accountId: account.id, host: .gitlab, repositoryId: "gitlab:group/app", repositoryName: "group/app",
                           scope: .mine, hookId: "hook-1", hookURL: relayURL, enabledAt: Date(timeIntervalSince1970: 1_800_000_000),
                           externalId: externalId)
    }

    /// A project hook as GitLab lists it, with `events` on (the others off).
    private func hookJSON(id: Int = 77, url: String, events: [String]) -> String {
        var fields = ["\"id\":\(id)", "\"url\":\"\(url)\"", "\"push_events\":false"]
        fields += PushWebhookEvents.GitLab.all.map { "\"\($0)\":\(events.contains($0))" }
        return "{" + fields.joined(separator: ",") + "}"
    }

    // MARK: - Register

    func testRegisterSendsTheUserIdAndProjectIdThenCreatesTheProjectHook() async throws {
        transport.on(hooksPath, method: "GET", body: "[]")
        transport.on(hooksPath, method: "POST", status: 201, body: hookJSON(url: relayURL, events: allEvents))

        let subscription = try await makeRegistrar().register(repository: repository, account: account, scope: .mine, events: allEvents)

        XCTAssertEqual(relay.createdHooks.first, PushRelayHookRequest(
            host: "gitlab", accountId: "gl.1", repositoryId: "gitlab:group/app", repositoryName: "group/app",
            scope: .mine, actorLogins: ["root"], actorIds: [7], externalRepositoryId: "15"
        ))
        let post = try body(transport.requests.first { $0.httpMethod == "POST" })
        XCTAssertEqual(post["url"] as? String, relayURL)
        XCTAssertEqual(post["token"] as? String, "whsec", "The relay's secret is the hook token")
        XCTAssertEqual(post["push_events"] as? Bool, false)
        XCTAssertEqual(post["enable_ssl_verification"] as? Bool, true)
        for flag in allEvents {
            XCTAssertEqual(post[flag] as? Bool, true, flag)
        }
        XCTAssertEqual(transport.requests.first?.value(forHTTPHeaderField: "PRIVATE-TOKEN"), "glpat-test")
        XCTAssertEqual(subscription.host, .gitlab)
        XCTAssertEqual(subscription.externalId, "15")
        XCTAssertEqual(subscription.hookURL, relayURL)
    }

    func testTheRelayBodyCarriesTheGitLabFields() throws {
        let request = PushRelayHookRequest(host: "gitlab", accountId: "gl.1", repositoryId: "gitlab:group/app", repositoryName: "group/app",
                                           scope: .mine, actorLogins: ["root"], actorIds: [7], externalRepositoryId: "15")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])

        XCTAssertEqual(json["actorIds"] as? [Int], [7])
        XCTAssertEqual(json["externalRepositoryId"] as? String, "15")

        let github = PushRelayHookRequest(host: "github", accountId: "c", repositoryId: "github:o/r", repositoryName: "o/r",
                                          scope: .all, actorLogins: ["octo"])
        let githubJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(github)) as? [String: Any])
        XCTAssertNil(githubJSON["actorIds"], "Left out for GitHub")
        XCTAssertNil(githubJSON["externalRepositoryId"])
    }

    func testOnlyTheEventsItIsGivenAreOn() async throws {
        transport.on(hooksPath, method: "GET", body: "[]")
        transport.on(hooksPath, method: "POST", status: 201, body: hookJSON(url: relayURL, events: PushWebhookEvents.GitLab.base))

        _ = try await makeRegistrar().register(repository: repository, account: account, scope: .all,
                                               events: PushWebhookEvents.GitLab.base)

        let post = try body(transport.requests.first { $0.httpMethod == "POST" })
        XCTAssertEqual(post["pipeline_events"] as? Bool, true)
        XCTAssertEqual(post["job_events"] as? Bool, true)
        for flag in ["merge_requests_events", "note_events", "deployment_events", "releases_events", "tag_push_events"] {
            XCTAssertEqual(post[flag] as? Bool, false, flag)
        }
    }

    func testRegisterUpdatesTheHookAlreadyDeliveringToTheRelayInsteadOfAddingOne() async throws {
        transport.on(hooksPath, method: "GET",
                     body: "[" + hookJSON(id: 5, url: "https://other.example/hook", events: ["pipeline_events"]) + ","
                         + hookJSON(id: 77, url: relayURL, events: ["pipeline_events"]) + "]")
        transport.on("\(hooksPath)/77", method: "PUT", body: hookJSON(url: relayURL, events: allEvents))

        _ = try await makeRegistrar().register(repository: repository, account: account, scope: .mine, events: allEvents)

        XCTAssertTrue(transport.requests.filter { $0.httpMethod == "POST" }.isEmpty, "Never a second hook")
        let put = try body(transport.requests(to: "\(hooksPath)/77").first)
        XCTAssertEqual(put["url"] as? String, relayURL)
        XCTAssertEqual(put["token"] as? String, "whsec")
        XCTAssertEqual(put["note_events"] as? Bool, true)
        XCTAssertTrue(transport.requests(to: "\(hooksPath)/5").isEmpty, "Another hook is left alone")
    }

    func testRegisterReadsTheUserWhenTheStoredOneHasNoId() async throws {
        try await storage.save(CodeHostAccountSnapshot(accountId: account.id, user: CodeHostUser(login: "Root"), watchedRepositoryIds: []),
                               id: CodeHostAccountSnapshot.storageId(accountId: account.id))
        transport.on("/api/v4/user", method: "GET", body: #"{"id":42,"username":"Mona","name":"Mona Lisa"}"#)
        transport.on(hooksPath, method: "GET", body: "[]")
        transport.on(hooksPath, method: "POST", status: 201, body: hookJSON(url: relayURL, events: allEvents))

        _ = try await makeRegistrar().register(repository: repository, account: account, scope: .mine, events: allEvents)

        XCTAssertEqual(relay.createdHooks.first?.actorLogins, ["mona"])
        XCTAssertEqual(relay.createdHooks.first?.actorIds, [42])
    }

    func testForbiddenIsMissingPermission() async {
        transport.on(hooksPath, method: "GET", status: 403, body: #"{"message":"403 Forbidden"}"#)

        do {
            _ = try await makeRegistrar().register(repository: repository, account: account, scope: .mine, events: allEvents)
            XCTFail("Expected missingPermission")
        } catch {
            XCTAssertEqual(error as? CIWebhookError, .missingPermission(.gitlab))
            XCTAssertFalse((error as? CIWebhookError)?.isRetryable ?? true)
            XCTAssertFalse((error as? CIWebhookError)?.message.isEmpty ?? true)
        }
        XCTAssertEqual(relay.deletedHookIds, ["hook-1"], "The relay hook created just now goes")
    }

    func testForbiddenCreateIsMissingPermission() async {
        transport.on(hooksPath, method: "GET", body: "[]")
        transport.on(hooksPath, method: "POST", status: 403, body: #"{"message":"403 Forbidden"}"#)

        do {
            _ = try await makeRegistrar().register(repository: repository, account: account, scope: .mine, events: allEvents)
            XCTFail("Expected missingPermission")
        } catch {
            XCTAssertEqual(error as? CIWebhookError, .missingPermission(.gitlab))
        }
        XCTAssertEqual(transport.requests.filter { $0.httpMethod == "POST" }.count, 1, "A GitLab list is never retried")
    }

    func testAzureDevOpsIsStillNotSupported() async {
        let azure = CodeHostFixtures.repository(.azureDevOps, path: "org/app")

        do {
            _ = try await makeRegistrar().register(repository: azure, account: CodeHostFixtures.account(.azureDevOps), scope: .mine,
                                                   events: [])
            XCTFail("Expected hostNotSupported")
        } catch {
            XCTAssertEqual(error as? CIWebhookError, .hostNotSupported(.azureDevOps))
        }
        XCTAssertTrue(relay.createdHooks.isEmpty)
    }

    // MARK: - Events

    func testUpdateEventsPutsTheFlagsWithTheHookURLAndNoToken() async throws {
        transport.on(hooksPath, method: "GET", body: "[" + hookJSON(url: relayURL, events: PushWebhookEvents.GitLab.base) + "]")
        transport.on("\(hooksPath)/77", method: "GET", body: hookJSON(url: relayURL, events: PushWebhookEvents.GitLab.base))
        transport.on("\(hooksPath)/77", method: "PUT", body: hookJSON(url: relayURL, events: allEvents))

        let updated = try await makeRegistrar().updateEvents(of: subscription(), account: account, events: allEvents)

        XCTAssertTrue(updated)
        let put = try body(transport.requests(to: "\(hooksPath)/77").first { $0.httpMethod == "PUT" })
        XCTAssertEqual(put["url"] as? String, relayURL, "GitLab's PUT needs the URL")
        XCTAssertNil(put["token"], "The secret is never sent again (the device doesn't keep it)")
        XCTAssertEqual(put["merge_requests_events"] as? Bool, true)
    }

    func testUpdateEventsLeavesAnUpToDateHookAlone() async throws {
        transport.on(hooksPath, method: "GET", body: "[" + hookJSON(url: relayURL, events: allEvents) + "]")

        let updated = try await makeRegistrar().updateEvents(of: subscription(), account: account, events: allEvents)

        XCTAssertFalse(updated)
        XCTAssertTrue(transport.requests.filter { $0.httpMethod == "PUT" }.isEmpty)
    }

    // MARK: - Unregister

    func testUnregisterDeletesTheHookFoundByURLThenTheRelayHook() async throws {
        transport.on(hooksPath, method: "GET",
                     body: "[" + hookJSON(id: 5, url: "https://other.example/hook", events: []) + ","
                         + hookJSON(id: 77, url: relayURL, events: allEvents) + "]")
        transport.on("\(hooksPath)/77", method: "DELETE", status: 204, body: "")

        try await makeRegistrar().unregister(subscription(), account: account)

        XCTAssertEqual(transport.requests.filter { $0.httpMethod == "DELETE" }.map { $0.url?.path }, ["\(hooksPath)/77"])
        XCTAssertEqual(relay.deletedHookIds, ["hook-1"])
    }

    func testWithoutAStoredProjectIdThePathIsUsed() async throws {
        transport.on("/api/v4/projects/group/app/hooks", method: "GET", body: "[]")

        try await makeRegistrar().unregister(subscription(externalId: nil), account: account)

        let url = try XCTUnwrap(transport.requests.first?.url?.absoluteString)
        XCTAssertTrue(url.contains("/projects/group%2Fapp/hooks"), url)
        XCTAssertEqual(relay.deletedHookIds, ["hook-1"])
    }
}
