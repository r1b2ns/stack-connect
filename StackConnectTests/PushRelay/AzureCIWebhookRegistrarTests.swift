import XCTest
@testable import StackConnect

/// `CodeHostCIWebhookRegistrar` on Azure DevOps (plan `push-subscription.md`,
/// "Phase 3 contract: Azure DevOps"): the relay's hook with the repository
/// and project GUIDs, the default branch and the user's identity, then one
/// service hook subscription per event type (publisher inputs, Basic auth
/// with the relay's secret, the input names the organization reports),
/// reconciled by URL, rolled back on failure, deleted on removal.
@MainActor
final class AzureCIWebhookRegistrarTests: XCTestCase {

    private let subscriptionsPath = "/fabrikam/_apis/hooks/subscriptions"
    private let consumerPath = "/fabrikam/_apis/hooks/consumers/webHooks/actions/httpRequest"
    private let repositoryPath = "/fabrikam/Fabrikam/_apis/git/repositories/repo-guid"
    private let connectionPath = "/fabrikam/_apis/connectionData"
    private let relayURL = "https://relay.test/ci/azure/hook-1"

    private var transport: StubCodeHostTransport!
    private var relay: MockPushRelayClient!
    private var keychain: MockKeyStorable!
    private var storage: MockPersistentStorable!
    private let account = CodeHostFixtures.account(.azureDevOps, id: "az.1")
    private let repository = CodeHostFixtures.repository(.azureDevOps, path: "fabrikam/Fabrikam/app", id: "repo-guid")
    private let allEvents = PushWebhookEvents.AzureDevOps.all

    override func setUp() async throws {
        try await super.setUp()
        transport = StubCodeHostTransport()
        relay = MockPushRelayClient()
        relay.hookToReturn = PushRelayHook(hookId: "hook-1", url: relayURL, secret: "whsec")
        keychain = MockKeyStorable()
        storage = MockPersistentStorable()
        CodeHostCredentials(host: .azureDevOps, token: "azpat", organization: "fabrikam").save(accountId: account.id, keychain: keychain)
        transport.on(repositoryPath, method: "GET",
                     body: #"{"id":"repo-guid","name":"app","defaultBranch":"refs/heads/main","project":{"id":"PROJECT-GUID","name":"Fabrikam"}}"#)
        transport.on(connectionPath, method: "GET",
                     body: #"{"authenticatedUser":{"id":"22CC22CC-DD33-EE44-FF55-66AA66AA66AA","properties":{"Account":{"$type":"System.String","$value":"Jamal@Fabrikam.com"}}}}"#)
    }

    private func makeRegistrar() -> CodeHostCIWebhookRegistrar {
        CodeHostCIWebhookRegistrar(relay: relay, providers: LiveCodeHostProviderFactory(transport: transport),
                                   keychain: keychain, storage: storage, now: { Date(timeIntervalSince1970: 1_800_000_000) })
    }

    private func subscription() -> CIPushSubscription {
        CIPushSubscription(accountId: account.id, host: .azureDevOps, repositoryId: "azureDevOps:fabrikam/Fabrikam/app",
                           repositoryName: "fabrikam/Fabrikam/app", scope: .mine, hookId: "hook-1", hookURL: relayURL,
                           enabledAt: Date(timeIntervalSince1970: 1_800_000_000), externalId: "repo-guid", externalProjectId: "project-guid")
    }

    private func consumerAction(_ ids: [String]) {
        let descriptors = ids.map { #"{"id":"\#($0)"}"# }.joined(separator: ",")
        transport.on(consumerPath, method: "GET", body: #"{"id":"httpRequest","inputDescriptors":[\#(descriptors)]}"#)
    }

    /// The subscriptions as Azure lists them.
    private func listed(_ items: [(id: String, event: String, url: String)]) {
        let values = items.map { #"{"id":"\#($0.id)","eventType":"\#($0.event)","status":"enabled","consumerInputs":{"url":"\#($0.url)","basicAuthPassword":"********"}}"# }
        transport.on(subscriptionsPath, method: "GET", body: #"{"count":\#(items.count),"value":[\#(values.joined(separator: ","))]}"#)
    }

    /// Each POST answers its own subscription id (`sub-<event>`).
    private func acceptCreates(failing failingEvent: String? = nil, status failingStatus: Int = 403) {
        for event in allEvents {
            if event == failingEvent {
                transport.on(subscriptionsPath, method: "POST", status: failingStatus, body: #"{"message":"denied"}"#, bodyContains: #""eventType":"\#(event)""#)
            } else {
                transport.on(subscriptionsPath, method: "POST", body: #"{"id":"sub-\#(event)","eventType":"\#(event)"}"#,
                             bodyContains: #""eventType":"\#(event)""#)
            }
        }
    }

    private func posts() throws -> [[String: Any]] {
        try transport.requests(to: subscriptionsPath).filter { $0.httpMethod == "POST" }.map { request in
            try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        }
    }

    private func deletedIds() -> [String] {
        transport.requests.filter { $0.httpMethod == "DELETE" }.compactMap { $0.url?.lastPathComponent }
    }

    // MARK: - Register

    func testRegisterSendsTheAzureIdsToTheRelay() async throws {
        consumerAction(["url", "basicAuthUsername", "basicAuthPassword"])
        listed([])
        acceptCreates()

        let subscription = try await makeRegistrar().register(repository: repository, account: account, scope: .mine, events: allEvents)

        var expected = PushRelayHookRequest(host: "azureDevOps", accountId: "az.1", repositoryId: "azureDevOps:fabrikam/Fabrikam/app",
                                            repositoryName: "fabrikam/Fabrikam/app", scope: .mine, actorLogins: ["jamal@fabrikam.com"],
                                            actorIds: ["22cc22cc-dd33-ee44-ff55-66aa66aa66aa"], externalRepositoryId: "repo-guid")
        expected.externalProjectId = "PROJECT-GUID"
        expected.defaultBranch = "main"
        XCTAssertEqual(relay.createdHooks, [expected])
        XCTAssertEqual(subscription.host, .azureDevOps)
        XCTAssertEqual(subscription.externalId, "repo-guid")
        XCTAssertEqual(subscription.externalProjectId, "PROJECT-GUID")
        XCTAssertEqual(subscription.hookURL, relayURL)
    }

    func testTheRelayBodyCarriesTheAzureFields() throws {
        var request = PushRelayHookRequest(host: "azureDevOps", accountId: "az.1", repositoryId: "azureDevOps:o/p/r", repositoryName: "o/p/r",
                                           scope: .mine, actorLogins: ["jamal@fabrikam.com"], actorIds: ["22cc22cc-dd33-ee44-ff55-66aa66aa66aa"],
                                           externalRepositoryId: "repo-guid")
        request.externalProjectId = "project-guid"
        request.defaultBranch = "main"
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])

        XCTAssertEqual(json["host"] as? String, "azureDevOps")
        XCTAssertEqual(json["actorIds"] as? [String], ["22cc22cc-dd33-ee44-ff55-66aa66aa66aa"])
        XCTAssertEqual(json["externalRepositoryId"] as? String, "repo-guid")
        XCTAssertEqual(json["externalProjectId"] as? String, "project-guid")
        XCTAssertEqual(json["defaultBranch"] as? String, "main")
    }

    func testRegisterCreatesElevenSubscriptionsWithTheirPublishersAndBasicAuth() async throws {
        consumerAction(["url", "httpHeaders", "basicAuthUsername", "basicAuthPassword", "resourceDetailsToSend"])
        listed([])
        acceptCreates()

        _ = try await makeRegistrar().register(repository: repository, account: account, scope: .all, events: allEvents)

        let bodies = try posts()
        XCTAssertEqual(bodies.compactMap { $0["eventType"] as? String }, allEvents, "One subscription per event type, in order")
        XCTAssertEqual(bodies.count, 11)
        let expected: [String: (publisher: String, version: String, byRepository: Bool)] = [
            "ms.vss-pipelines.run-state-changed-event": ("pipelines", "5.1-preview.1", false),
            "ms.vss-pipelines.stage-state-changed-event": ("pipelines", "5.1-preview.1", false),
            "ms.vss-pipelines.job-state-changed-event": ("pipelines", "5.1-preview.1", false),
            "build.complete": ("tfs", "2.0", false),
            "ms.vss-pipelinechecks-events.approval-pending": ("pipelines", "5.1-preview.1", false),
            "ms.vss-pipelinechecks-events.approval-completed": ("pipelines", "5.1-preview.1", false),
            "git.pullrequest.created": ("tfs", "1.0", true),
            "git.pullrequest.updated": ("tfs", "1.0", true),
            "git.pullrequest.merged": ("tfs", "1.0", true),
            "ms.vss-code.git-pullrequest-comment-event": ("tfs", "2.0", true),
            "git.push": ("tfs", "1.0", true)
        ]
        for body in bodies {
            let event = try XCTUnwrap(body["eventType"] as? String)
            let want = try XCTUnwrap(expected[event], event)
            XCTAssertEqual(body["publisherId"] as? String, want.publisher, event)
            XCTAssertEqual(body["resourceVersion"] as? String, want.version, event)
            XCTAssertEqual(body["consumerId"] as? String, "webHooks", event)
            XCTAssertEqual(body["consumerActionId"] as? String, "httpRequest", event)
            let publisher = try XCTUnwrap(body["publisherInputs"] as? [String: String], event)
            XCTAssertEqual(publisher["projectId"], "PROJECT-GUID", event)
            XCTAssertEqual(publisher["repository"], want.byRepository ? "repo-guid" : nil, event)
            let consumer = try XCTUnwrap(body["consumerInputs"] as? [String: String], event)
            XCTAssertEqual(consumer["url"], relayURL, event)
            XCTAssertEqual(consumer["basicAuthUsername"], "stackconnect", event)
            XCTAssertEqual(consumer["basicAuthPassword"], "whsec", "The relay's secret is the Basic auth password")
            XCTAssertNil(consumer["basicAuthCredentials"], event)
            XCTAssertNil(consumer["httpHeaders"], "The secret never goes in a header (viewable by anyone)")
            XCTAssertEqual(consumer["resourceDetailsToSend"], "all", event)
            XCTAssertEqual(consumer["messagesToSend"], "none", event)
            XCTAssertEqual(consumer["detailedMessagesToSend"], "none", event)
        }
        let authorization = transport.requests.first?.value(forHTTPHeaderField: "Authorization")
        XCTAssertEqual(authorization, "Basic " + Data(":azpat".utf8).base64EncodedString())
    }

    func testOnlyTheEventsItIsGivenAreSubscribed() async throws {
        consumerAction(["basicAuthUsername", "basicAuthPassword"])
        listed([])
        acceptCreates()

        _ = try await makeRegistrar().register(repository: repository, account: account, scope: .mine,
                                               events: PushWebhookEvents.AzureDevOps.base)

        XCTAssertEqual(try posts().compactMap { $0["eventType"] as? String }, PushWebhookEvents.AzureDevOps.base)
    }

    func testBasicAuthCredentialsAsOneInputWhenTheOrganizationReportsIt() async throws {
        consumerAction(["url", "basicAuthCredentials", "resourceDetailsToSend"])
        listed([])
        acceptCreates()

        _ = try await makeRegistrar().register(repository: repository, account: account, scope: .mine,
                                               events: PushWebhookEvents.AzureDevOps.base)

        let consumer = try XCTUnwrap(try posts().first?["consumerInputs"] as? [String: String])
        XCTAssertEqual(consumer["basicAuthCredentials"], "stackconnect:whsec")
        XCTAssertNil(consumer["basicAuthUsername"])
        XCTAssertNil(consumer["basicAuthPassword"])
    }

    func testBasicAuthInputNamesFallBackToTheContract() {
        XCTAssertEqual(AzureBasicAuthInputs.from(inputIds: []), .contract)
        XCTAssertEqual(AzureBasicAuthInputs.from(inputIds: ["url", "httpHeaders"]), .contract)
        XCTAssertEqual(AzureBasicAuthInputs.from(inputIds: ["basicAuthUsername", "basicAuthPassword", "basicAuthCredentials"]), .contract)
        XCTAssertEqual(AzureBasicAuthInputs.from(inputIds: ["authUsername", "authPassword"]),
                       .separate(username: "authUsername", password: "authPassword"))
    }

    func testAnUnreadableConsumerActionKeepsTheContractNames() async throws {
        transport.on(consumerPath, method: "GET", status: 500, body: "{}")
        listed([])
        acceptCreates()

        _ = try await makeRegistrar().register(repository: repository, account: account, scope: .mine,
                                               events: PushWebhookEvents.AzureDevOps.base)

        let consumer = try XCTUnwrap(try posts().first?["consumerInputs"] as? [String: String])
        XCTAssertEqual(consumer["basicAuthPassword"], "whsec")
    }

    func testRegisterReconcilesTheSubscriptionsAlreadyDeliveringToTheRelay() async throws {
        consumerAction(["basicAuthUsername", "basicAuthPassword"])
        var items = PushWebhookEvents.AzureDevOps.base.map { (id: "old-\($0)", event: $0, url: relayURL) }
        items.append((id: "stale-push", event: "git.push", url: relayURL))
        items.append((id: "dup-run", event: "ms.vss-pipelines.run-state-changed-event", url: relayURL))
        items.append((id: "other-hook", event: "git.push", url: "https://other.example/hook"))
        listed(items)
        transport.on(subscriptionsPath + "/stale-push", method: "DELETE", status: 204, body: "")
        transport.on(subscriptionsPath + "/dup-run", method: "DELETE", status: 204, body: "")
        acceptCreates()
        let wanted = PushWebhookEvents.AzureDevOps.base + ["git.pullrequest.created"]

        _ = try await makeRegistrar().register(repository: repository, account: account, scope: .mine, events: wanted)

        XCTAssertEqual(try posts().compactMap { $0["eventType"] as? String }, ["git.pullrequest.created"], "Only the missing one is created")
        XCTAssertEqual(Set(deletedIds()), ["stale-push", "dup-run"], "Unwanted and duplicate subscriptions go; another hook's stays")
    }

    func testAFailedCreateRemovesTheSubscriptionsCreatedBeforeItAndTheNewRelayHook() async throws {
        consumerAction(["basicAuthUsername", "basicAuthPassword"])
        listed([])
        acceptCreates(failing: "build.complete")
        for event in allEvents {
            transport.on(subscriptionsPath + "/sub-\(event)", method: "DELETE", status: 204, body: "")
        }

        do {
            _ = try await makeRegistrar().register(repository: repository, account: account, scope: .mine, events: allEvents)
            XCTFail("Expected missingProjectPermission")
        } catch {
            XCTAssertEqual(error as? CIWebhookError, .missingProjectPermission(.azureDevOps),
                           "The list worked: a refused create is the project permission, not the token's scope")
            XCTAssertFalse((error as? CIWebhookError)?.message.isEmpty ?? true)
        }
        XCTAssertEqual(Set(deletedIds()), [
            "sub-ms.vss-pipelines.run-state-changed-event",
            "sub-ms.vss-pipelines.stage-state-changed-event",
            "sub-ms.vss-pipelines.job-state-changed-event"
        ])
        XCTAssertEqual(relay.deletedHookIds, ["hook-1"], "The relay hook created just now goes")
    }

    /// Regression: a Full access token (the list answers 200) whose user
    /// lacks the project's service hook permissions got a 403 on the create
    /// and was told to add the Service Hooks scope. The message names View,
    /// Edit and Delete subscriptions: on a device, an admin granted only Edit
    /// and the create still answered 403 (View is needed too, and Delete for
    /// the rollback and turning push off).
    func testACreateForbiddenAfterTheListIsTheEditSubscriptionsPermission() async throws {
        try await assertCreateRefusedIsTheProjectPermission(status: 403)
    }

    func testACreateUnauthorizedAfterTheListIsTheEditSubscriptionsPermission() async throws {
        try await assertCreateRefusedIsTheProjectPermission(status: 401)
    }

    private func assertCreateRefusedIsTheProjectPermission(status: Int, file: StaticString = #filePath, line: UInt = #line) async throws {
        consumerAction(["basicAuthUsername", "basicAuthPassword"])
        listed([])
        acceptCreates(failing: "ms.vss-pipelines.stage-state-changed-event", status: status)
        transport.on(subscriptionsPath + "/sub-ms.vss-pipelines.run-state-changed-event", method: "DELETE", status: 204, body: "")

        do {
            _ = try await makeRegistrar().register(repository: repository, account: account, scope: .mine, events: allEvents)
            XCTFail("Expected missingProjectPermission", file: file, line: line)
        } catch {
            let webhookError = try XCTUnwrap(error as? CIWebhookError, file: file, line: line)
            XCTAssertEqual(webhookError, .missingProjectPermission(.azureDevOps), file: file, line: line)
            XCTAssertEqual(webhookError.analyticsCategory, .forbidden, file: file, line: line)
            XCTAssertFalse(webhookError.isRetryable, file: file, line: line)
            for permission in ["View subscriptions", "Edit subscriptions", "Delete subscriptions"] {
                XCTAssertTrue(webhookError.message.contains(permission), "\(permission): \(webhookError.message)", file: file, line: line)
            }
            XCTAssertTrue(webhookError.message.contains("Project Administrator"), webhookError.message, file: file, line: line)
            XCTAssertFalse(webhookError.message.contains("Service Hooks (Read & write)"), "Not the token's scope", file: file, line: line)
        }
        XCTAssertEqual(deletedIds(), ["sub-ms.vss-pipelines.run-state-changed-event"], "The subscription created before goes", file: file, line: line)
        XCTAssertEqual(relay.deletedHookIds, ["hook-1"], "The relay hook created just now goes", file: file, line: line)
    }

    func testForbiddenListIsMissingPermission() async {
        consumerAction(["basicAuthUsername", "basicAuthPassword"])
        transport.on(subscriptionsPath, method: "GET", status: 403, body: #"{"message":"denied"}"#)

        do {
            _ = try await makeRegistrar().register(repository: repository, account: account, scope: .mine, events: allEvents)
            XCTFail("Expected missingPermission")
        } catch {
            XCTAssertEqual(error as? CIWebhookError, .missingPermission(.azureDevOps))
        }
        XCTAssertTrue(transport.requests.filter { $0.httpMethod == "POST" }.isEmpty)
    }

    func testTheEmailComesFromTheProfileWhenConnectionDataHasNone() async throws {
        // The first matching route wins: a transport without setUp's.
        let fresh = StubCodeHostTransport()
        fresh.on(repositoryPath, method: "GET",
                 body: #"{"id":"repo-guid","name":"app","defaultBranch":"refs/heads/main","project":{"id":"PROJECT-GUID","name":"Fabrikam"}}"#)
        fresh.on(connectionPath, method: "GET", body: #"{"authenticatedUser":{"id":"22cc22cc-dd33-ee44-ff55-66aa66aa66aa"}}"#)
        fresh.on("/_apis/profile/profiles/me", method: "GET", body: #"{"emailAddress":"Norma@Fabrikam.com"}"#)
        let provider = AzureDevOpsCodeHostProvider(token: "azpat", organization: "fabrikam", transport: fresh)

        let details = try await provider.pushHookDetails(for: repository)

        XCTAssertEqual(details.actorLogins, ["norma@fabrikam.com"])
        XCTAssertEqual(details.actorIds, ["22cc22cc-dd33-ee44-ff55-66aa66aa66aa"])
        XCTAssertEqual(details.externalProjectId, "PROJECT-GUID")
        XCTAssertEqual(details.defaultBranch, "main")
    }

    // MARK: - Events

    func testAddingEventsAsksTheRelayForTheHookAgainAndCreatesOnlyTheMissingSubscriptions() async throws {
        consumerAction(["basicAuthUsername", "basicAuthPassword"])
        listed(PushWebhookEvents.AzureDevOps.base.map { (id: "old-\($0)", event: $0, url: relayURL) })
        acceptCreates()
        relay.hookIsNew = false

        let updated = try await makeRegistrar().updateEvents(of: subscription(), account: account, events: allEvents)

        XCTAssertTrue(updated)
        XCTAssertEqual(relay.createdHooks.count, 1, "The secret comes from the relay again (the device never stores it)")
        XCTAssertEqual(try posts().compactMap { $0["eventType"] as? String }, Array(allEvents.dropFirst(6)))
        XCTAssertEqual(try posts().first.flatMap { $0["consumerInputs"] as? [String: String] }?["basicAuthPassword"], "whsec")
        XCTAssertTrue(deletedIds().isEmpty)
        XCTAssertTrue(relay.deletedHookIds.isEmpty, "A hook found again is never removed")
    }

    func testRemovingEventsOnlyDeletesTheirSubscriptions() async throws {
        var items = PushWebhookEvents.AzureDevOps.base.map { (id: "old-\($0)", event: $0, url: relayURL) }
        items.append((id: "old-push", event: "git.push", url: relayURL))
        listed(items)
        transport.on(subscriptionsPath + "/old-push", method: "DELETE", status: 204, body: "")

        let updated = try await makeRegistrar().updateEvents(of: subscription(), account: account, events: PushWebhookEvents.AzureDevOps.base)

        XCTAssertTrue(updated)
        XCTAssertEqual(deletedIds(), ["old-push"])
        XCTAssertTrue(relay.createdHooks.isEmpty, "No secret needed to remove")
        XCTAssertTrue(transport.requests.filter { $0.httpMethod == "POST" }.isEmpty)
    }

    func testUpdateEventsLeavesUpToDateSubscriptionsAlone() async throws {
        listed(allEvents.map { (id: "old-\($0)", event: $0, url: relayURL) })

        let updated = try await makeRegistrar().updateEvents(of: subscription(), account: account, events: allEvents)

        XCTAssertFalse(updated)
        XCTAssertTrue(transport.requests.filter { $0.httpMethod != "GET" }.isEmpty)
    }

    // MARK: - Unregister

    func testUnregisterDeletesEverySubscriptionOfTheHookThenTheRelayHook() async throws {
        listed([
            (id: "a", event: "build.complete", url: relayURL),
            (id: "b", event: "git.push", url: relayURL),
            (id: "c", event: "git.push", url: "https://other.example/hook")
        ])
        transport.on(subscriptionsPath + "/a", method: "DELETE", status: 204, body: "")
        transport.on(subscriptionsPath + "/b", method: "DELETE", status: 404, body: #"{"message":"gone"}"#)

        try await makeRegistrar().unregister(subscription(), account: account)

        XCTAssertEqual(deletedIds(), ["a", "b"], "Another hook's subscription stays; one already gone counts as deleted")
        let delete = try XCTUnwrap(transport.requests.first { $0.httpMethod == "DELETE" })
        XCTAssertTrue(delete.url?.query?.contains("api-version=7.1") ?? false)
        XCTAssertEqual(relay.deletedHookIds, ["hook-1"])
    }

    // MARK: - Scope probe

    func testScopeProbe() async throws {
        let granted = StubCodeHostTransport()
        granted.on(subscriptionsPath, method: "GET", body: #"{"count":0,"value":[]}"#)
        let missing401 = StubCodeHostTransport()
        missing401.on(subscriptionsPath, method: "GET", status: 401, body: "")
        let missing403 = StubCodeHostTransport()
        missing403.on(subscriptionsPath, method: "GET", status: 403, body: "")
        let signInPage = StubCodeHostTransport()
        signInPage.on(subscriptionsPath, method: "GET", status: 203, headers: ["Content-Type": "text/html"], body: "<html>")

        func check(_ transport: StubCodeHostTransport) async throws -> CodeHostPushScopeCheck {
            try await AzureDevOpsCodeHostProvider(token: "azpat", organization: "fabrikam", transport: transport).checkPushScopes()
        }

        let grantedResult = try await check(granted)
        let missing401Result = try await check(missing401)
        let missing403Result = try await check(missing403)
        let signInPageResult = try await check(signInPage)
        XCTAssertEqual(grantedResult, .granted)
        XCTAssertEqual(missing401Result, .missing)
        XCTAssertEqual(missing403Result, .missing)
        XCTAssertEqual(signInPageResult, .missing)
        let listQuery = granted.requests.first?.url?.query ?? ""
        XCTAssertTrue(listQuery.contains("consumerId=webHooks"), listQuery)
    }

    func testScopeProbeThrowsWhenAzureIsDown() async {
        let down = StubCodeHostTransport()
        down.on(subscriptionsPath, method: "GET", status: 503, body: "")

        do {
            _ = try await AzureDevOpsCodeHostProvider(token: "azpat", organization: "fabrikam", transport: down).checkPushScopes()
            XCTFail("Expected an error")
        } catch {
            XCTAssertNotEqual(CodeHostError.from(error), .missingScope)
        }
    }
}
