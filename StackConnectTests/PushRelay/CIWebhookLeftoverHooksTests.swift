import XCTest
@testable import StackConnect

/// Regression: a repository registered again (a new relay host, or a new
/// relay hook after the device registered again) got a NEW webhook each
/// time, the old ones staying on the repository answering 404 forever.
/// The registrar now recognises the relay's webhooks by their URL path
/// (`RelayCIHookURL`), updates one in place (PATCH / PUT) instead of
/// creating, deletes the other leftovers, and never touches anything else.
@MainActor
final class CIWebhookLeftoverHooksTests: XCTestCase {

    private let hooksPath = "/repos/octo/hello/hooks"
    private let newId = "11111111-2222-4333-8444-555555555555"
    private let oldId1 = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
    private let oldId2 = "99999999-8888-4777-8666-555555555555"
    private let otherDeviceId = "12345678-1234-4234-8234-123456789abc"

    private var relayURL: String { "https://relay.test/ci/github/\(newId)" }
    private func formerHostURL(_ id: String) -> String { "https://former-relay.test/ci/github/\(id)" }

    private var transport: StubCodeHostTransport!
    private var relay: MockPushRelayClient!
    private var keychain: MockKeyStorable!
    private var storage: MockPersistentStorable!
    private let account = CodeHostFixtures.account(.github, id: "code.1")
    private let repository = CodeHostFixtures.repository(.github, path: "octo/hello")
    private let events = PushWebhookEvents.all

    override func setUp() async throws {
        try await super.setUp()
        transport = StubCodeHostTransport()
        relay = MockPushRelayClient()
        relay.hookToReturn = PushRelayHook(hookId: newId, url: relayURL, secret: "whsec")
        keychain = MockKeyStorable()
        storage = MockPersistentStorable()
        CodeHostCredentials(host: .github, token: "ghp_test").save(accountId: account.id, keychain: keychain)
        try await storage.save(CodeHostAccountSnapshot(accountId: account.id, user: CodeHostUser(login: "octocat"), watchedRepositoryIds: []),
                               id: CodeHostAccountSnapshot.storageId(accountId: account.id))
    }

    private func makeRegistrar() -> CodeHostCIWebhookRegistrar {
        CodeHostCIWebhookRegistrar(relay: relay, providers: LiveCodeHostProviderFactory(transport: transport),
                                   keychain: keychain, storage: storage, now: { Date(timeIntervalSince1970: 1_800_000_000) })
    }

    private func hookJSON(_ id: Int, url: String) -> String {
        #"{"id":\#(id),"active":true,"events":["workflow_run"],"config":{"url":"\#(url)"}}"#
    }

    private func requests(_ method: String) -> [URLRequest] {
        transport.requests.filter { $0.httpMethod == method }
    }

    private func body(_ request: URLRequest?) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request?.httpBody)) as? [String: Any])
    }

    // MARK: - GitHub

    func testAFormerRelayWebhookIsPatchedToTheNewURLInsteadOfCreatingOne() async throws {
        transport.on(hooksPath, method: "GET", body: "[\(hookJSON(5, url: formerHostURL(oldId1)))]")
        transport.on("\(hooksPath)/5", method: "PATCH", body: #"{"id":5}"#)

        let subscription = try await makeRegistrar().register(repository: repository, account: account, scope: .mine, events: events)

        XCTAssertTrue(requests("POST").isEmpty, "No new webhook")
        let patch = try body(transport.requests(to: "\(hooksPath)/5").first)
        XCTAssertEqual(patch["active"] as? Bool, true)
        XCTAssertEqual(patch["events"] as? [String], events)
        let config = try XCTUnwrap(patch["config"] as? [String: String])
        XCTAssertEqual(config["url"], relayURL)
        XCTAssertEqual(config["secret"], "whsec")
        XCTAssertTrue(requests("DELETE").isEmpty)
        XCTAssertEqual(subscription.hookURL, relayURL)
    }

    func testOtherFormerRelayWebhooksAreDeletedAndForeignOnesAreNeverTouched() async throws {
        transport.on(hooksPath, method: "GET", body: "[" + [
            hookJSON(1, url: "https://ci.example.com/hook"),                      // another tool
            hookJSON(2, url: "https://ci.example.com/ci/github/\(oldId1)/extra"), // relay-like, wrong path
            hookJSON(5, url: formerHostURL(oldId1)),                               // leftover: patched
            hookJSON(6, url: formerHostURL(oldId2)),                               // leftover: deleted
            hookJSON(7, url: "https://relay.test/ci/github/\(otherDeviceId)"),     // same relay host: another device's
            hookJSON(8, url: "https://former-relay.test/ci/gitlab/\(oldId2)")      // another host's route
        ].joined(separator: ",") + "]")
        transport.on("\(hooksPath)/5", method: "PATCH", body: #"{"id":5}"#)
        transport.on("\(hooksPath)/6", method: "DELETE", status: 204, body: "")

        _ = try await makeRegistrar().register(repository: repository, account: account, scope: .mine, events: events)

        XCTAssertTrue(requests("POST").isEmpty)
        XCTAssertEqual(requests("PATCH").map { $0.url?.path }, ["\(hooksPath)/5"])
        XCTAssertEqual(requests("DELETE").map { $0.url?.path }, ["\(hooksPath)/6"])
    }

    func testTheWebhookOnTheCurrentURLIsKeptAndFormerOnesDeleted() async throws {
        transport.on(hooksPath, method: "GET", body: "[" + [
            hookJSON(5, url: formerHostURL(oldId1)),
            hookJSON(9, url: relayURL),
            hookJSON(6, url: formerHostURL(oldId2))
        ].joined(separator: ",") + "]")
        transport.on("\(hooksPath)/9", method: "PATCH", body: #"{"id":9}"#)
        transport.on("\(hooksPath)/5", method: "DELETE", status: 204, body: "")
        transport.on("\(hooksPath)/6", method: "DELETE", status: 204, body: "")

        _ = try await makeRegistrar().register(repository: repository, account: account, scope: .mine, events: events)

        XCTAssertTrue(requests("POST").isEmpty)
        XCTAssertEqual(requests("PATCH").map { $0.url?.path }, ["\(hooksPath)/9"])
        XCTAssertEqual(Set(requests("DELETE").compactMap { $0.url?.path }), ["\(hooksPath)/5", "\(hooksPath)/6"])
    }

    func testAForbiddenListFallsBackToCreating() async throws {
        transport.on(hooksPath, method: "GET", status: 403, body: #"{"message":"Forbidden"}"#)
        transport.on(hooksPath, method: "POST", status: 201, body: hookJSON(77, url: relayURL))

        let subscription = try await makeRegistrar().register(repository: repository, account: account, scope: .mine, events: events)

        XCTAssertEqual(requests("POST").count, 1)
        XCTAssertEqual(subscription.hookURL, relayURL)
        XCTAssertTrue(relay.deletedHookIds.isEmpty, "The relay hook stays: the webhook exists")
    }

    func testAForbiddenPatchOfALeftoverCreatesOneAndTriesToDeleteTheLeftover() async throws {
        transport.on(hooksPath, method: "GET", body: "[\(hookJSON(5, url: formerHostURL(oldId1)))]")
        transport.on("\(hooksPath)/5", method: "PATCH", status: 404, body: #"{"message":"Not Found"}"#)
        transport.on("\(hooksPath)/5", method: "DELETE", status: 403, body: #"{"message":"Forbidden"}"#)
        transport.on(hooksPath, method: "POST", status: 201, body: hookJSON(77, url: relayURL))

        let subscription = try await makeRegistrar().register(repository: repository, account: account, scope: .mine, events: events)

        XCTAssertEqual(requests("POST").count, 1, "Created instead")
        XCTAssertEqual(requests("DELETE").map { $0.url?.path }, ["\(hooksPath)/5"], "A refused delete is ignored")
        XCTAssertEqual(subscription.hookURL, relayURL)
    }

    func testAForbiddenDeleteOfALeftoverDoesNotFailTheRegistration() async throws {
        transport.on(hooksPath, method: "GET", body: "[\(hookJSON(9, url: relayURL)),\(hookJSON(6, url: formerHostURL(oldId2)))]")
        transport.on("\(hooksPath)/9", method: "PATCH", body: #"{"id":9}"#)
        transport.on("\(hooksPath)/6", method: "DELETE", status: 403, body: #"{"message":"Forbidden"}"#)

        let subscription = try await makeRegistrar().register(repository: repository, account: account, scope: .mine, events: events)

        XCTAssertEqual(subscription.hookURL, relayURL)
    }

    // MARK: - GitLab

    func testGitLabUpdatesAFormerRelayHookAndDeletesCopies() async throws {
        let gitlabRepository = CodeHostFixtures.repository(.gitlab, path: "group/app", id: "15")
        let gitlabAccount = CodeHostFixtures.account(.gitlab, id: "gl.1")
        CodeHostCredentials(host: .gitlab, token: "glpat-test", instanceURL: URL(string: "https://gitlab.com"))
            .save(accountId: gitlabAccount.id, keychain: keychain)
        try await storage.save(CodeHostAccountSnapshot(accountId: gitlabAccount.id, user: CodeHostUser(login: "root", id: "7"),
                                                       watchedRepositoryIds: []),
                               id: CodeHostAccountSnapshot.storageId(accountId: gitlabAccount.id))
        let newURL = "https://relay.test/ci/gitlab/\(newId)"
        relay.hookToReturn = PushRelayHook(hookId: newId, url: newURL, secret: "whsec")
        let path = "/api/v4/projects/15/hooks"
        transport.on(path, method: "GET", body: "[" + [
            #"{"id":3,"url":"https://former-relay.test/ci/gitlab/\#(oldId1)"}"#,
            #"{"id":4,"url":"https://former-relay.test/ci/gitlab/\#(oldId2)"}"#,
            #"{"id":5,"url":"https://other.example/hook"}"#
        ].joined(separator: ",") + "]")
        transport.on("\(path)/3", method: "PUT", body: #"{"id":3}"#)
        transport.on("\(path)/4", method: "DELETE", status: 204, body: "")

        _ = try await makeRegistrar().register(repository: gitlabRepository, account: gitlabAccount, scope: .mine,
                                               events: PushWebhookEvents.GitLab.all)

        XCTAssertTrue(requests("POST").isEmpty)
        let put = try body(transport.requests(to: "\(path)/3").first { $0.httpMethod == "PUT" })
        XCTAssertEqual(put["url"] as? String, newURL)
        XCTAssertEqual(put["token"] as? String, "whsec")
        XCTAssertEqual(requests("DELETE").map { $0.url?.path }, ["\(path)/4"])
    }

    // MARK: - Recognising relay URLs

    func testRelayHookURLsAreRecognisedByPathOnly() {
        XCTAssertEqual(RelayCIHookURL.kind(of: "https://anything.example/ci/github/\(newId)"), .github)
        XCTAssertEqual(RelayCIHookURL.kind(of: "https://anything.example/ci/gitlab/\(newId)"), .gitlab)
        XCTAssertEqual(RelayCIHookURL.kind(of: "https://anything.example/ci/azure/\(newId)"), .azure)
        XCTAssertEqual(RelayCIHookURL.kind(of: "https://anything.example/ci/azure-project/\(newId)"), .azureProject)
        XCTAssertNil(RelayCIHookURL.kind(of: "https://anything.example/ci/github/hook-1"), "Not a UUID")
        XCTAssertNil(RelayCIHookURL.kind(of: "https://anything.example/ci/github/\(newId)/x"))
        XCTAssertNil(RelayCIHookURL.kind(of: "https://anything.example/api/ci/github/\(newId)"))
        XCTAssertNil(RelayCIHookURL.kind(of: "https://anything.example/ci/bitbucket/\(newId)"))
        XCTAssertNil(RelayCIHookURL.kind(of: nil))
        XCTAssertTrue(RelayCIHookURL.isRelayHook("https://a.example/ci/azure-project/\(newId)", for: .azureDevOps))
        XCTAssertFalse(RelayCIHookURL.isRelayHook("https://a.example/ci/gitlab/\(newId)", for: .github))
    }

    func testAzurePlanOnlyMatchesTheExactURL() {
        let existing = [CodeHostWebhook(id: "a", url: "https://former-relay.test/ci/azure/\(oldId1)", events: [], isActive: true)]
        let plan = RelayWebhookPlan.make(relayURL: "https://relay.test/ci/azure/\(newId)", existing: existing, host: .azureDevOps)
        XCTAssertEqual(plan, RelayWebhookPlan(update: nil, reusesLeftover: false, delete: []))
    }
}
