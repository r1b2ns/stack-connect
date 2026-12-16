import XCTest
@testable import StackConnect

/// Regression: after the relay forgot the device, the Azure DevOps project's
/// pipeline subscriptions still delivered to the old project hook (410). The
/// project hook URL is now stored on the device, and the rebuild removes the
/// relay's stale subscriptions: by stored URL, else by the relay's host and
/// path for this user's own, never another tool's nor a teammate's.
@MainActor
final class AzureStaleSubscriptionsTests: XCTestCase {

    private let subscriptionsPath = "/fabrikam/_apis/hooks/subscriptions"
    private let consumerPath = "/fabrikam/_apis/hooks/consumers/webHooks/actions/httpRequest"
    private let repositoryPath = "/fabrikam/Fabrikam/_apis/git/repositories/repo-guid"
    private let connectionPath = "/fabrikam/_apis/connectionData"
    private let relayURL = "https://relay.test/ci/azure/hook-1"
    private let currentProjectURL = MockPushRelayClient.azureProjectHookURL("ph-1")
    private let oldProjectURL = "https://relay.test/ci/azure-project/old-1"
    private let userId = "22CC22CC-DD33-EE44-FF55-66AA66AA66AA"
    private let teammateId = "99999999-0000-0000-0000-000000000000"

    private var transport: StubCodeHostTransport!
    private var relay: MockPushRelayClient!
    private var keychain: MockKeyStorable!
    private var storage: MockPersistentStorable!
    private let account = CodeHostFixtures.account(.azureDevOps, id: "az.1")
    private let repository = CodeHostFixtures.repository(.azureDevOps, path: "fabrikam/Fabrikam/app", id: "repo-guid")

    override func setUp() async throws {
        try await super.setUp()
        await AzureServiceHooksNamespaceCache.shared.removeAll()
        transport = StubCodeHostTransport()
        relay = MockPushRelayClient()
        relay.hookToReturn = PushRelayHook(hookId: "hook-1", url: relayURL, secret: "whsec")
        keychain = MockKeyStorable()
        storage = MockPersistentStorable()
        CodeHostCredentials(host: .azureDevOps, token: "azpat", organization: "fabrikam").save(accountId: account.id, keychain: keychain)
        transport.on(repositoryPath, method: "GET",
                     body: #"{"id":"repo-guid","name":"app","defaultBranch":"refs/heads/main","project":{"id":"PROJECT-GUID","name":"Fabrikam"}}"#)
        transport.on(connectionPath, method: "GET",
                     body: #"{"authenticatedUser":{"id":"\#(userId)","properties":{"Account":{"$type":"System.String","$value":"Jamal@Fabrikam.com"}}}}"#)
    }

    private func makeRegistrar() -> CodeHostCIWebhookRegistrar {
        CodeHostCIWebhookRegistrar(relay: relay, providers: LiveCodeHostProviderFactory(transport: transport), keychain: keychain,
                                   storage: storage, now: { Date(timeIntervalSince1970: 1_800_000_000) },
                                   relayBaseURL: URL(string: "https://relay.test"))
    }

    private var projectHooks: AzureProjectHookStore { AzureProjectHookStore(storage: storage) }

    /// The subscriptions as Azure lists them, with their project and creator.
    private func listed(_ items: [(id: String, url: String, project: String, creator: String)]) {
        let values = items.map {
            #"{"id":"\#($0.id)","eventType":"build.complete","status":"enabled","publisherInputs":{"projectId":"\#($0.project)"},"consumerInputs":{"url":"\#($0.url)","basicAuthPassword":"********"},"createdBy":{"id":"\#($0.creator)"}}"#
        }
        transport.on(subscriptionsPath, method: "GET", body: #"{"count":\#(items.count),"value":[\#(values.joined(separator: ","))]}"#)
    }

    private func acceptDeletes(_ ids: [String]) {
        for id in ids {
            transport.on(subscriptionsPath + "/\(id)", method: "DELETE", status: 204, body: "")
        }
    }

    private func deletedIds() -> [String] {
        transport.requests.filter { $0.httpMethod == "DELETE" }.compactMap { $0.url?.lastPathComponent }
    }

    // MARK: - Stored URL

    func testTheProjectHookURLIsStoredOnCreateAndReuse() async throws {
        transport.on(consumerPath, method: "GET", body: #"{"id":"httpRequest","inputDescriptors":[{"id":"url"},{"id":"basicAuthUsername"},{"id":"basicAuthPassword"}]}"#)
        listed([])
        transport.on(subscriptionsPath, method: "POST", body: #"{"id":"sub-new","eventType":"build.complete"}"#)
        let registrar = makeRegistrar()

        _ = try await registrar.register(repository: repository, account: account, scope: .mine, events: PushWebhookEvents.AzureDevOps.all)
        let created = await projectHooks.record(projectId: "PROJECT-GUID")
        XCTAssertEqual(created?.url, currentProjectURL)
        XCTAssertEqual(created?.hookId, "ph-1")

        // Found again (same relay hook): the same record, nothing stale.
        _ = try await registrar.register(repository: repository, account: account, scope: .mine, events: PushWebhookEvents.AzureDevOps.all)
        let reused = await projectHooks.record(projectId: "project-guid")
        XCTAssertEqual(reused?.url, currentProjectURL)
        XCTAssertEqual(reused?.previousURLs, [])
        let url = await registrar.azureProjectHookURL(projectId: "project-guid")
        XCTAssertEqual(url, currentProjectURL)
    }

    func testANewProjectHookKeepsTheOldURLAsPrevious() async {
        await projectHooks.save(projectId: "PROJECT-GUID", hookId: "old-1", url: oldProjectURL)
        await projectHooks.save(projectId: "project-guid", hookId: "ph-1", url: currentProjectURL)

        let record = await projectHooks.record(projectId: "project-guid")
        XCTAssertEqual(record?.url, currentProjectURL)
        XCTAssertEqual(record?.previousURLs, [oldProjectURL])
    }

    func testStaleSubscriptionsAreRemovedByTheStoredURL() async throws {
        await projectHooks.save(projectId: "PROJECT-GUID", hookId: "old-1", url: oldProjectURL)
        await projectHooks.save(projectId: "PROJECT-GUID", hookId: "ph-1", url: currentProjectURL)
        listed([
            ("s-old", oldProjectURL, "PROJECT-GUID", teammateId),
            ("s-current", currentProjectURL, "PROJECT-GUID", userId),
            ("s-foreign", "https://ci.example.com/hook", "PROJECT-GUID", userId),
            ("s-other-project", oldProjectURL, "OTHER-GUID", userId)
        ])
        acceptDeletes(["s-old"])

        let removed = try await makeRegistrar().removeStaleAzureSubscriptions(projectId: "project-guid", repository: repository,
                                                                              account: account, keeping: [currentProjectURL, relayURL])

        XCTAssertEqual(removed, 1)
        XCTAssertEqual(deletedIds(), ["s-old"])
        let record = await projectHooks.record(projectId: "project-guid")
        XCTAssertEqual(record?.previousURLs, [], "Forgotten once their subscriptions are gone")
    }

    /// Without "Delete subscriptions" the stale cleanup is done all the
    /// same: their relay hook is gone, Azure disables them (410 Gone).
    func testRefusedStaleDeletesDontThrowAndAreForgotten() async throws {
        await projectHooks.save(projectId: "PROJECT-GUID", hookId: "old-1", url: oldProjectURL)
        await projectHooks.save(projectId: "PROJECT-GUID", hookId: "ph-1", url: currentProjectURL)
        listed([("s-old", oldProjectURL, "PROJECT-GUID", userId)])
        transport.on(subscriptionsPath + "/s-old", method: "DELETE", status: 403, body: #"{"message":"denied"}"#)

        _ = try await makeRegistrar().removeStaleAzureSubscriptions(projectId: "project-guid", repository: repository,
                                                                    account: account, keeping: [currentProjectURL, relayURL])

        XCTAssertEqual(deletedIds(), ["s-old"], "Tried")
        let record = await projectHooks.record(projectId: "project-guid")
        XCTAssertEqual(record?.previousURLs, [], "Not tried again on every rebuild")
    }

    // MARK: - Fallback (nothing stored)

    func testTheFallbackRemovesOnlyThisUsersStaleRelaySubscriptions() async throws {
        listed([
            ("s-stale-project", "https://relay.test/ci/azure-project/old-2", "PROJECT-GUID", userId),
            ("s-stale-repo", "https://relay.test/ci/azure/old-hook", "project-guid", userId.lowercased()),
            ("s-current", currentProjectURL, "PROJECT-GUID", userId),
            ("s-repo-current", relayURL, "PROJECT-GUID", userId),
            ("s-teammate", "https://relay.test/ci/azure-project/team-1", "PROJECT-GUID", teammateId),
            ("s-foreign", "https://ci.example.com/hook", "PROJECT-GUID", userId),
            ("s-other-path", "https://relay.test/assn/rev-1", "PROJECT-GUID", userId),
            ("s-lookalike", "https://relay.test.evil.com/ci/azure-project/x", "PROJECT-GUID", userId)
        ])
        acceptDeletes(["s-stale-project", "s-stale-repo"])

        let removed = try await makeRegistrar().removeStaleAzureSubscriptions(projectId: "PROJECT-GUID", repository: repository,
                                                                              account: account, keeping: [currentProjectURL, relayURL])

        XCTAssertEqual(removed, 2)
        XCTAssertEqual(Set(deletedIds()), ["s-stale-project", "s-stale-repo"])
    }

    func testTheFallbackDeletesNothingWhenTheUserIsUnknown() async throws {
        transport = StubCodeHostTransport()
        // No repository / connection data: the user can't be read.
        listed([("s-stale-project", "https://relay.test/ci/azure-project/old-2", "PROJECT-GUID", userId)])

        let removed = try await makeRegistrar().removeStaleAzureSubscriptions(projectId: "PROJECT-GUID", repository: repository,
                                                                              account: account, keeping: [currentProjectURL])

        XCTAssertEqual(removed, 0)
        XCTAssertTrue(deletedIds().isEmpty)
    }

    func testRelayAzureURLRecognition() {
        let base = URL(string: "https://relay.test")
        XCTAssertTrue(CodeHostCIWebhookRegistrar.isRelayAzureURL("https://relay.test/ci/azure-project/abc", relayBaseURL: base))
        XCTAssertTrue(CodeHostCIWebhookRegistrar.isRelayAzureURL("https://RELAY.test/ci/azure/abc", relayBaseURL: base))
        XCTAssertFalse(CodeHostCIWebhookRegistrar.isRelayAzureURL("https://relay.test/ci/github/abc", relayBaseURL: base))
        XCTAssertFalse(CodeHostCIWebhookRegistrar.isRelayAzureURL("https://relay.test/ci/azure-project/a/b", relayBaseURL: base))
        XCTAssertFalse(CodeHostCIWebhookRegistrar.isRelayAzureURL("http://relay.test/ci/azure/abc", relayBaseURL: base))
        XCTAssertFalse(CodeHostCIWebhookRegistrar.isRelayAzureURL("https://other.test/ci/azure/abc", relayBaseURL: base))
        XCTAssertFalse(CodeHostCIWebhookRegistrar.isRelayAzureURL("https://relay.test/ci/azure/abc", relayBaseURL: nil))
    }
}
