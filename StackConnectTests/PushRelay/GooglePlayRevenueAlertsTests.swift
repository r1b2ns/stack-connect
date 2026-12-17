import UserNotifications
import XCTest
@testable import StackConnect

// MARK: - Doubles

@MainActor
final class InMemoryGooglePlayRevenueHookStore: GooglePlayRevenueHookStoring {
    var items: [GooglePlayRevenueHookEntry]

    init(_ items: [GooglePlayRevenueHookEntry] = []) {
        self.items = items
    }

    func entries() async -> [GooglePlayRevenueHookEntry] { items }

    func save(_ entry: GooglePlayRevenueHookEntry) async {
        items.removeAll { $0.hookId == entry.hookId || $0.accountId == entry.accountId }
        items.append(entry)
    }

    func remove(hookId: String) async {
        items.removeAll { $0.hookId == hookId }
    }
}

/// `GooglePubSubClienting` that records its calls and fails on demand.
final class MockPubSubClient: GooglePubSubClienting, @unchecked Sendable {
    enum Step: String { case topic, grant, subscription, deleteSubscription }

    private let lock = NSLock()
    private var _calls: [Step] = []
    private var _endpoints: [String] = []
    var errors: [Step: GooglePubSubError] = [:]
    let log: CallLog?

    init(log: CallLog? = nil) {
        self.log = log
    }

    var calls: [Step] { lock.withLock { _calls } }
    var endpoints: [String] { lock.withLock { _endpoints } }

    private func record(_ step: Step, endpoint: String? = nil) throws {
        let error: GooglePubSubError? = lock.withLock {
            _calls.append(step)
            if let endpoint { _endpoints.append(endpoint) }
            return errors[step]
        }
        log?.append("pubsub.\(step.rawValue)")
        if let error { throw error }
    }

    func createTopic(projectId: String, topicId: String) async throws -> Bool {
        try record(.topic)
        return true
    }

    func grantPublisher(projectId: String, topicId: String, member: String) async throws {
        try record(.grant)
    }

    func upsertPushSubscription(projectId: String, subscriptionId: String, topicId: String, pushEndpoint: String) async throws {
        try record(.subscription, endpoint: pushEndpoint)
    }

    func deleteSubscription(projectId: String, subscriptionId: String) async throws {
        try record(.deleteSubscription)
    }
}

@MainActor
final class StubPubSubSessionFactory: GooglePubSubSessionMaking {
    let client: MockPubSubClient
    var error: GooglePubSubError?
    private(set) var makeCalls = 0

    init(client: MockPubSubClient) {
        self.client = client
    }

    func makeSession(for account: AccountModel, keychain: KeyStorable) throws -> GooglePubSubSession {
        makeCalls += 1
        if let error { throw error }
        return GooglePubSubSession(projectId: "acme-play", client: client)
    }
}

/// Google answers in order (the last one repeats), every request kept.
final class ScriptedGoogleTransport: GoogleCloudTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [(Int, String)]
    private var _requests: [URLRequest] = []

    init(_ answers: [(Int, String)]) {
        self.answers = answers
    }

    var requests: [URLRequest] { lock.withLock { _requests } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (status, body): (Int, String) = lock.withLock {
            _requests.append(request)
            return answers.count > 1 ? answers.removeFirst() : answers[0]
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (Data(body.utf8), response)
    }
}

/// The poll's waits, without waiting.
final class SleepRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _durations: [Duration] = []
    var durations: [Duration] { lock.withLock { _durations } }
    func record(_ duration: Duration) { lock.withLock { _durations.append(duration) } }
}

extension GooglePlayRevenueHookEntry {
    static func fixture(hookId: String = "play-hook-1234", accountId: String, testReceived: Bool = false,
                        lastTestAt: Double? = nil) -> GooglePlayRevenueHookEntry {
        GooglePlayRevenueHookEntry(hookId: hookId, accountId: accountId, projectId: "acme-play",
                                   subscriptionId: GooglePlayRevenueHookEntry.subscriptionId(hookId: hookId),
                                   apps: [GooglePlayRevenueHookApp(packageName: "com.acme.trail", name: "Trailhead")],
                                   categories: [:], enabledAt: Date(timeIntervalSince1970: 1_800_000_000),
                                   testReceived: testReceived, lastTestAt: lastTestAt)
    }
}

// MARK: - Pub/Sub requests

/// `GooglePubSubClient`: the exact REST calls of the Phase 5 contract.
final class GooglePubSubClientTests: XCTestCase {

    private func makeClient(_ transport: ScriptedGoogleTransport) -> GooglePubSubClient {
        GooglePubSubClient(transport: transport, accessToken: { "ya29.test" })
    }

    private func json(_ request: URLRequest) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
    }

    func testTheScopeIsPubSub() {
        XCTAssertEqual(GooglePubSubClient.scope, "https://www.googleapis.com/auth/pubsub")
    }

    func testCreateTopicPutsAnEmptyBodyWithTheToken() async throws {
        let transport = ScriptedGoogleTransport([(200, #"{"name":"projects/acme/topics/stackconnect-play-rtdn"}"#)])

        let created = try await makeClient(transport).createTopic(projectId: "acme", topicId: "stackconnect-play-rtdn")

        XCTAssertTrue(created)
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.httpMethod, "PUT")
        XCTAssertEqual(request.url?.absoluteString, "https://pubsub.googleapis.com/v1/projects/acme/topics/stackconnect-play-rtdn")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer ya29.test")
        XCTAssertEqual(try json(request).count, 0)
    }

    func testAnExistingTopicIsReused() async throws {
        let transport = ScriptedGoogleTransport([(409, #"{"error":{"code":409,"status":"ALREADY_EXISTS","message":"Resource already exists"}}"#)])

        let created = try await makeClient(transport).createTopic(projectId: "acme", topicId: "stackconnect-play-rtdn")

        XCTAssertFalse(created)
        XCTAssertEqual(transport.requests.count, 1)
    }

    func testThePublisherGrantMergesWithTheExistingPolicy() async throws {
        let policy = #"""
        {"version":1,"etag":"BwXyz=","bindings":[
          {"role":"roles/pubsub.viewer","members":["user:ops@acme.com"]},
          {"role":"roles/pubsub.publisher","members":["serviceAccount:ci@acme.iam.gserviceaccount.com"]}]}
        """#
        let transport = ScriptedGoogleTransport([(200, policy), (200, "{}")])

        try await makeClient(transport).grantPublisher(projectId: "acme", topicId: "stackconnect-play-rtdn",
                                                       member: GooglePubSubClient.playPublisher)

        XCTAssertEqual(transport.requests.map(\.httpMethod), ["GET", "POST"])
        XCTAssertEqual(transport.requests.map { $0.url?.lastPathComponent }, ["stackconnect-play-rtdn:getIamPolicy", "stackconnect-play-rtdn:setIamPolicy"])
        let sent = try XCTUnwrap(try json(transport.requests[1])["policy"] as? [String: Any])
        XCTAssertEqual(sent["etag"] as? String, "BwXyz=", "The etag read goes back")
        XCTAssertEqual(sent["version"] as? Int, 1)
        let bindings = try XCTUnwrap(sent["bindings"] as? [[String: Any]])
        XCTAssertEqual(bindings.count, 2)
        XCTAssertEqual(bindings[0]["members"] as? [String], ["user:ops@acme.com"], "Other bindings are kept")
        XCTAssertEqual(bindings[1]["members"] as? [String], [
            "serviceAccount:ci@acme.iam.gserviceaccount.com",
            "serviceAccount:google-play-developer-notifications@system.gserviceaccount.com"
        ])
    }

    /// Regression: `topics.getIamPolicy` is a GET with no body; a POST is
    /// answered 404 and turning Play revenue alerts on failed.
    func testThePolicyIsReadWithAGetWithoutBody() async throws {
        let transport = ScriptedGoogleTransport([(200, #"{"etag":"e1"}"#), (200, "{}")])

        try await makeClient(transport).grantPublisher(projectId: "acme", topicId: "stackconnect-play-rtdn",
                                                       member: GooglePubSubClient.playPublisher)

        let read = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(read.httpMethod, "GET")
        XCTAssertEqual(read.url?.absoluteString, "https://pubsub.googleapis.com/v1/projects/acme/topics/stackconnect-play-rtdn:getIamPolicy")
        XCTAssertNil(read.httpBody)
        XCTAssertNil(read.value(forHTTPHeaderField: "Content-Type"))
        let write = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(write.httpMethod, "POST")
        XCTAssertEqual(write.url?.absoluteString, "https://pubsub.googleapis.com/v1/projects/acme/topics/stackconnect-play-rtdn:setIamPolicy")
        XCTAssertNotNil(try json(write)["policy"])
    }

    func testThePublisherGrantAddsTheBindingWhenMissing() {
        let policy: [String: Any] = ["etag": "e1"]

        let updated = GooglePubSubClient.policy(policy, adding: GooglePubSubClient.playPublisher, to: GooglePubSubClient.publisherRole)

        let bindings = updated?["bindings"] as? [[String: Any]]
        XCTAssertEqual(bindings?.count, 1)
        XCTAssertEqual(bindings?.first?["role"] as? String, "roles/pubsub.publisher")
        XCTAssertEqual(bindings?.first?["members"] as? [String], [GooglePubSubClient.playPublisher])
        XCTAssertEqual(updated?["etag"] as? String, "e1")
    }

    func testAnExistingGrantIsNotWrittenAgain() async throws {
        let policy = #"{"etag":"e1","bindings":[{"role":"roles/pubsub.publisher","members":["serviceAccount:google-play-developer-notifications@system.gserviceaccount.com"]}]}"#
        let transport = ScriptedGoogleTransport([(200, policy)])

        try await makeClient(transport).grantPublisher(projectId: "acme", topicId: "stackconnect-play-rtdn",
                                                       member: GooglePubSubClient.playPublisher)

        XCTAssertEqual(transport.requests.count, 1, "getIamPolicy only")
    }

    func testAnEtagConflictReadsThePolicyAgainOnce() async throws {
        let transport = ScriptedGoogleTransport([
            (200, #"{"etag":"e1"}"#),
            (409, #"{"error":{"code":409,"status":"ABORTED","message":"etag mismatch"}}"#),
            (200, #"{"etag":"e2"}"#),
            (200, "{}")
        ])

        try await makeClient(transport).grantPublisher(projectId: "acme", topicId: "stackconnect-play-rtdn",
                                                       member: GooglePubSubClient.playPublisher)

        XCTAssertEqual(transport.requests.count, 4)
        let second = try XCTUnwrap(try json(transport.requests[3])["policy"] as? [String: Any])
        XCTAssertEqual(second["etag"] as? String, "e2")
    }

    func testTheSubscriptionHasTheExactFields() async throws {
        let transport = ScriptedGoogleTransport([(200, "{}")])
        let endpoint = "https://relay.test/rtdn/h1?token=abc"

        try await makeClient(transport).upsertPushSubscription(projectId: "acme", subscriptionId: "stackconnect-play-rtdn-h1",
                                                               topicId: "stackconnect-play-rtdn", pushEndpoint: endpoint)

        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.httpMethod, "PUT")
        XCTAssertEqual(request.url?.absoluteString, "https://pubsub.googleapis.com/v1/projects/acme/subscriptions/stackconnect-play-rtdn-h1")
        let body = try json(request)
        XCTAssertEqual(Set(body.keys), ["topic", "pushConfig", "ackDeadlineSeconds", "messageRetentionDuration", "retryPolicy", "expirationPolicy"])
        XCTAssertEqual(body["topic"] as? String, "projects/acme/topics/stackconnect-play-rtdn")
        XCTAssertEqual(body["pushConfig"] as? [String: String], ["pushEndpoint": endpoint], "No OIDC token")
        XCTAssertEqual(body["ackDeadlineSeconds"] as? Int, 30)
        XCTAssertEqual(body["messageRetentionDuration"] as? String, "604800s")
        XCTAssertEqual(body["retryPolicy"] as? [String: String], ["minimumBackoff": "10s", "maximumBackoff": "600s"])
        XCTAssertEqual((body["expirationPolicy"] as? [String: Any])?.count, 0, "Empty: never expires")
    }

    func testAnExistingSubscriptionIsPointedAtTheNewEndpoint() async throws {
        let transport = ScriptedGoogleTransport([(409, #"{"error":{"code":409,"status":"ALREADY_EXISTS"}}"#), (200, "{}")])
        let endpoint = "https://relay.test/rtdn/h1?token=new"

        try await makeClient(transport).upsertPushSubscription(projectId: "acme", subscriptionId: "stackconnect-play-rtdn-h1",
                                                               topicId: "stackconnect-play-rtdn", pushEndpoint: endpoint)

        let modify = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(modify.httpMethod, "POST")
        XCTAssertEqual(modify.url?.lastPathComponent, "stackconnect-play-rtdn-h1:modifyPushConfig")
        XCTAssertEqual(try json(modify)["pushConfig"] as? [String: String], ["pushEndpoint": endpoint])
    }

    func testDeletingAGoneSubscriptionSucceeds() async throws {
        let transport = ScriptedGoogleTransport([(404, #"{"error":{"code":404,"status":"NOT_FOUND"}}"#)])

        try await makeClient(transport).deleteSubscription(projectId: "acme", subscriptionId: "stackconnect-play-rtdn-h1")

        XCTAssertEqual(transport.requests.first?.httpMethod, "DELETE")
    }

    // MARK: Errors

    func testA403NamesThePubSubAdminRole() async {
        let transport = ScriptedGoogleTransport([(403, #"{"error":{"code":403,"status":"PERMISSION_DENIED","message":"User not authorized to perform this action."}}"#)])

        do {
            _ = try await makeClient(transport).createTopic(projectId: "acme", topicId: "stackconnect-play-rtdn")
            XCTFail("Expected a 403")
        } catch {
            XCTAssertEqual(error as? GooglePubSubError, .permissionDenied(projectId: "acme"))
            XCTAssertTrue(GooglePubSubError.permissionDenied(projectId: "acme").message.contains("Pub/Sub Admin"))
            XCTAssertTrue(GooglePubSubError.permissionDenied(projectId: "acme").message.contains("acme"))
        }
    }

    func testADisabledAPIIsNamed() {
        let body = #"{"error":{"code":403,"status":"PERMISSION_DENIED","message":"Cloud Pub/Sub API has not been used in project 123 before or it is disabled.","details":[{"@type":"type.googleapis.com/google.rpc.ErrorInfo","reason":"SERVICE_DISABLED"}]}}"#

        let error = GooglePubSubError.from(statusCode: 403, body: Data(body.utf8), projectId: "acme")

        XCTAssertEqual(error, .apiDisabled(projectId: "acme"))
        XCTAssertTrue(error.message.contains("Cloud Pub/Sub API"))
    }

    func testAnOrganizationPolicyIsExplained() async {
        let transport = ScriptedGoogleTransport([
            (200, #"{"etag":"e1"}"#),
            (400, #"{"error":{"code":400,"status":"FAILED_PRECONDITION","message":"One or more users named in the policy do not belong to a permitted customer."}}"#)
        ])

        do {
            try await makeClient(transport).grantPublisher(projectId: "acme", topicId: "stackconnect-play-rtdn",
                                                           member: GooglePubSubClient.playPublisher)
            XCTFail("Expected a 400")
        } catch {
            XCTAssertEqual(error as? GooglePubSubError, .organizationPolicy)
            XCTAssertTrue(GooglePubSubError.organizationPolicy.message.contains("Domain restricted sharing"))
        }
    }

    func testATokenFailureIsUnauthenticated() async {
        let transport = ScriptedGoogleTransport([(200, "{}")])
        struct TokenFailure: Error {}
        let client = GooglePubSubClient(transport: transport, accessToken: { throw TokenFailure() })

        do {
            _ = try await client.createTopic(projectId: "acme", topicId: "t")
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? GooglePubSubError, .unauthenticated)
            XCTAssertTrue(transport.requests.isEmpty, "Nothing sent without a token")
        }
    }
}

// MARK: - Service

/// `GooglePlayRevenueAlertService`: the order of the steps on and off, the
/// roll-back, the status poll and the category changes.
@MainActor
final class GooglePlayRevenueAlertServiceTests: XCTestCase {

    private var relay: MockPushRelayClient!
    private var log: CallLog!
    private var pubSub: MockPubSubClient!
    private var factory: StubPubSubSessionFactory!
    private var store: InMemoryGooglePlayRevenueHookStore!
    private var alerts: MockAlertTokenRefresher!
    private var sleepRecorder: SleepRecorder!
    private var sleeps: [Duration] { sleepRecorder.durations }
    private let account = AccountModel(name: "Acme Play", providerType: .googlePlay)
    private let apps = [GooglePlayRevenueHookApp(packageName: "com.acme.trail", name: "Trailhead"),
                        GooglePlayRevenueHookApp(packageName: "com.acme.summit", name: "")]

    override func setUp() async throws {
        try await super.setUp()
        relay = MockPushRelayClient()
        log = CallLog()
        relay.callLog = log
        pubSub = MockPubSubClient(log: log)
        factory = StubPubSubSessionFactory(client: pubSub)
        store = InMemoryGooglePlayRevenueHookStore()
        alerts = MockAlertTokenRefresher()
        sleepRecorder = SleepRecorder()
    }

    private func makeService(timeout: Duration = .seconds(180)) -> GooglePlayRevenueAlertService {
        GooglePlayRevenueAlertService(relay: relay, pubSub: factory, store: store, alerts: alerts, keychain: MockKeyStorable(),
                                      now: { Date(timeIntervalSince1970: 1_800_000_000) },
                                      sleep: { [sleepRecorder] duration in sleepRecorder?.record(duration) },
                                      pollInterval: .seconds(3), pollTimeout: timeout)
    }

    // MARK: On

    func testOnRunsTheStepsInOrder() async throws {
        let entry = try await makeService().enable(account: account, apps: apps, categories: [:])

        XCTAssertEqual(log.calls, ["relay.register", "pubsub.topic", "pubsub.grant", "pubsub.subscription"])
        XCTAssertEqual(pubSub.endpoints, ["https://relay.test/rtdn/play-hook-1234?token=s3cr3t0123456789"],
                       "The subscription pushes to the relay URL with its secret")
        let request = try XCTUnwrap(relay.playHookRequests.first)
        XCTAssertEqual(request.accountId, account.id)
        XCTAssertEqual(request.apps, [PushRelayGooglePlayHookApp(packageName: "com.acme.trail"),
                                      PushRelayGooglePlayHookApp(packageName: "com.acme.summit")])
        XCTAssertEqual(entry.subscriptionId, "stackconnect-play-rtdn-play-hoo")
        XCTAssertEqual(entry.topicName, "projects/acme-play/topics/stackconnect-play-rtdn")
        XCTAssertEqual(store.items, [entry])
        XCTAssertEqual(alerts.refreshCalls, 1)
    }

    func testAFailedGrantDeletesTheRelayHook() async {
        pubSub.errors[.grant] = .permissionDenied(projectId: "acme-play")

        do {
            _ = try await makeService().enable(account: account, apps: apps, categories: [:])
            XCTFail("Expected the 403")
        } catch {
            XCTAssertEqual(error as? GooglePlayRevenueAlertError, .pubSub(.permissionDenied(projectId: "acme-play")))
        }
        XCTAssertEqual(log.calls, ["relay.register", "pubsub.topic", "pubsub.grant", "relay.delete"])
        XCTAssertEqual(relay.deletedRevenueHookIds, ["play-hook-1234"])
        XCTAssertTrue(store.items.isEmpty)
    }

    func testAFailedSubscriptionDeletesTheRelayHookAndKeepsTheTopic() async {
        pubSub.errors[.subscription] = .server(statusCode: 503)

        do {
            _ = try await makeService().enable(account: account, apps: apps, categories: [:])
            XCTFail("Expected the 503")
        } catch {
            XCTAssertEqual(error as? GooglePlayRevenueAlertError, .pubSub(.server(statusCode: 503)))
        }
        XCTAssertEqual(log.calls.last, "relay.delete")
        XCTAssertTrue(store.items.isEmpty)
    }

    func testAFailedRegistrationTouchesNoGoogleProject() async {
        relay.registerPlayHookError = .rejected(statusCode: 409)

        do {
            _ = try await makeService().enable(account: account, apps: apps, categories: [:])
            XCTFail("Expected the cap")
        } catch {
            XCTAssertEqual(error as? GooglePlayRevenueAlertError, .relay(.rejected(statusCode: 409)))
            XCTAssertTrue((error as? GooglePlayRevenueAlertError)?.message.contains("20") == true)
        }
        XCTAssertTrue(pubSub.calls.isEmpty)
    }

    func testAGoogleSignInAccountCallsNothing() async {
        factory.error = .serviceAccountRequired

        do {
            _ = try await makeService().enable(account: account, apps: apps, categories: [:])
            XCTFail("Expected the error")
        } catch {
            XCTAssertEqual(error as? GooglePlayRevenueAlertError, .pubSub(.serviceAccountRequired))
        }
        XCTAssertTrue(log.calls.isEmpty)
    }

    func testAnImportedAccountCannotTurnItOn() async {
        var imported = account
        imported.origin = .imported

        do {
            _ = try await makeService().enable(account: imported, apps: apps, categories: [:])
            XCTFail("Expected the error")
        } catch {
            XCTAssertEqual(error as? GooglePlayRevenueAlertError, .importedAccount)
        }
        XCTAssertTrue(log.calls.isEmpty)
    }

    // MARK: Off

    func testOffDeletesTheSubscriptionThenTheHookAndKeepsTheTopic() async throws {
        let entry = GooglePlayRevenueHookEntry.fixture(accountId: account.id)
        store.items = [entry]

        try await makeService().disable(entry, account: account)

        XCTAssertEqual(log.calls, ["pubsub.deleteSubscription", "relay.delete"])
        XCTAssertFalse(pubSub.calls.contains(.topic))
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertEqual(alerts.refreshCalls, 1)
    }

    func testOffKeepsEverythingWhenGoogleDidNotAnswer() async {
        let entry = GooglePlayRevenueHookEntry.fixture(accountId: account.id)
        store.items = [entry]
        pubSub.errors[.deleteSubscription] = .server(statusCode: 500)

        do {
            try await makeService().disable(entry, account: account)
            XCTFail("Expected the 500")
        } catch {
            XCTAssertEqual(error as? GooglePlayRevenueAlertError, .pubSub(.server(statusCode: 500)))
        }
        XCTAssertTrue(relay.deletedRevenueHookIds.isEmpty)
        XCTAssertEqual(store.items, [entry])
    }

    func testOffStillDeletesTheHookWhenTheKeyLostItsRole() async throws {
        let entry = GooglePlayRevenueHookEntry.fixture(accountId: account.id)
        store.items = [entry]
        pubSub.errors[.deleteSubscription] = .permissionDenied(projectId: "acme-play")

        try await makeService().disable(entry, account: account)

        XCTAssertEqual(relay.deletedRevenueHookIds, ["play-hook-1234"])
        XCTAssertTrue(store.items.isEmpty)
    }

    // MARK: Status poll

    func testThePollStopsAtTheFirstNewTest() async {
        let entry = GooglePlayRevenueHookEntry.fixture(accountId: account.id, lastTestAt: 100)
        store.items = [entry]
        relay.playStatuses = [
            .success(PushRelayGooglePlayHook(hookId: entry.hookId, url: nil, testReceived: true, lastTestAt: 100)),
            .failure(.server(statusCode: 502)),
            .success(PushRelayGooglePlayHook(hookId: entry.hookId, url: nil, testReceived: true, lastTestAt: 250))
        ]

        let outcome = await makeService().waitForTest(entry)

        guard case .received(let updated) = outcome else { return XCTFail("Expected the test, got \(outcome)") }
        XCTAssertEqual(updated.lastTestAt, 250)
        XCTAssertTrue(updated.testReceived)
        XCTAssertEqual(relay.playStatusReads, 3, "The old test and a failed read don't stop it")
        XCTAssertEqual(sleeps, [.seconds(3), .seconds(3)])
        XCTAssertEqual(store.items.first?.lastTestAt, 250)
    }

    func testThePollTimesOut() async {
        let entry = GooglePlayRevenueHookEntry.fixture(accountId: account.id)
        relay.playStatuses = [.success(PushRelayGooglePlayHook(hookId: entry.hookId, url: nil))]

        let outcome = await makeService(timeout: .seconds(12)).waitForTest(entry)

        XCTAssertEqual(outcome, .timedOut)
        XCTAssertEqual(relay.playStatusReads, 4, "Every 3 s for 12 s")
        XCTAssertEqual(sleeps.count, 3)
    }

    func testTheDefaultPollIsEvery3SecondsFor3Minutes() {
        let service = GooglePlayRevenueAlertService()

        XCTAssertEqual(service.pollInterval, .seconds(3))
        XCTAssertEqual(service.pollTimeout, .seconds(180))
    }

    func testAGoneHookStopsThePoll() async {
        let entry = GooglePlayRevenueHookEntry.fixture(accountId: account.id)
        relay.playStatuses = [.failure(.notFound)]

        let outcome = await makeService().waitForTest(entry)

        XCTAssertEqual(outcome, .failed(.relay(.notFound)))
        XCTAssertEqual(relay.playStatusReads, 1)
    }

    // MARK: Categories

    func testACategoryChangeIsAPatch() async throws {
        let entry = GooglePlayRevenueHookEntry.fixture(accountId: account.id)
        store.items = [entry]

        let updated = try await makeService().updateCategories([.renewal: true], of: entry)

        XCTAssertEqual(relay.playHookChanges.count, 1)
        XCTAssertEqual(relay.playHookChanges.first?.id, entry.hookId)
        XCTAssertEqual(relay.playHookChanges.first?.changes, PushRelayGooglePlayHookChanges(apps: nil, categories: ["renewal": true]))
        XCTAssertTrue(updated.isOn(.renewal))
        XCTAssertEqual(store.items.first?.isOn(.renewal), true)
        XCTAssertTrue(relay.playHookRequests.isEmpty, "Not a new registration")
    }

    // MARK: Account deletion

    func testDeletingTheAccountRemovesItsHook() async {
        store.items = [GooglePlayRevenueHookEntry.fixture(accountId: account.id),
                       GooglePlayRevenueHookEntry.fixture(hookId: "other-hook", accountId: "other")]

        await makeService().removeAll(of: account)

        XCTAssertEqual(relay.deletedRevenueHookIds, ["play-hook-1234"])
        XCTAssertEqual(store.items.map(\.hookId), ["other-hook"])
    }
}

// MARK: - No secret on disk

/// The relay URL carries the hook's secret (`?token=`): it reaches the
/// Pub/Sub subscription only, never the App Group file nor the Keychain.
@MainActor
final class GooglePlayRevenueSecretTests: XCTestCase {

    func testTheHookURLIsNeverPersisted() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent(GooglePlayRevenueHookDirectory.fileName)
        let store = GooglePlayRevenueHookStore(directory: GooglePlayRevenueHookDirectory(fileURL: fileURL))
        let keychain = MockKeyStorable()
        let relay = MockPushRelayClient()
        let service = GooglePlayRevenueAlertService(relay: relay, pubSub: StubPubSubSessionFactory(client: MockPubSubClient()),
                                                    store: store, alerts: MockAlertTokenRefresher(), keychain: keychain)
        let keysBefore = keychain.storedKeys

        _ = try await service.enable(account: AccountModel(name: "Acme", providerType: .googlePlay),
                                     apps: [GooglePlayRevenueHookApp(packageName: "com.acme.trail", name: "Trailhead")], categories: [:])

        let written = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertTrue(written.contains("play-hook-1234"), "The hook id is stored")
        XCTAssertFalse(written.contains("s3cr3t0123456789"))
        XCTAssertFalse(written.contains("token"))
        XCTAssertFalse(written.contains("relay.test"))
        XCTAssertEqual(keychain.storedKeys, keysBefore, "Nothing kept in the Keychain either")
        XCTAssertEqual(GooglePlayRevenueHookDirectory(fileURL: fileURL).entry(hookId: "play-hook-1234")?.apps.first?.name, "Trailhead")
    }

    func testTheNetworkAuditMasksTheEndpointInSubscriptionBodies() throws {
        let masker = NetworkAuditRelayMasker(relayHost: "relay.test")
        let body = try XCTUnwrap(String(data: JSONSerialization.data(withJSONObject: GooglePubSubClient.subscriptionBody(
            projectId: "acme", topicId: "stackconnect-play-rtdn", pushEndpoint: "https://relay.test/rtdn/h1?token=s3cr3t"
        )), encoding: .utf8))

        let masked = masker.maskRelayURLs(in: body)

        XCTAssertFalse(masked.contains("s3cr3t"))
        XCTAssertFalse(masked.contains("relay.test"))
        XCTAssertTrue(masked.contains(NetworkAuditRelayMasker.placeholder))
    }
}

// MARK: - Relay wire

/// `PushRelayClient`'s Google Play hook calls.
@MainActor
final class PushRelayClientGooglePlayTests: XCTestCase {

    private func makeClient(_ transport: StubCodeHostTransport) -> PushRelayClient {
        PushRelayClient(baseURL: URL(string: "https://relay.test")!, transport: transport,
                        identityStore: InMemoryPushRelayIdentityStore(identity: .fixture), environment: .sandbox)
    }

    private let hookJSON = #"{"hookId":"h-1","store":"googlePlay","accountId":"acc","url":"https://relay.test/rtdn/h-1?token=ab","audience":"https://relay.test/rtdn/h-1","oidcServiceAccount":null,"apps":[{"packageName":"com.acme.trail","appId":"com.acme.trail"}],"categories":{"purchase":true,"renewal":false},"testReceived":false,"lastTestAt":null,"lastNotificationAt":null}"#

    func testRegistrationSendsTheStoreAppsAndCategories() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/revenue-hooks", method: "POST", status: 201, body: hookJSON)

        let hook = try await makeClient(transport).registerGooglePlayRevenueHook(PushRelayGooglePlayHookRequest(
            accountId: "acc", apps: [PushRelayGooglePlayHookApp(packageName: "com.acme.trail")], categories: ["renewal": true]
        ))

        XCTAssertTrue(hook.isNew)
        XCTAssertEqual(hook.hookId, "h-1")
        XCTAssertFalse(hook.testReceived)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(transport.requests.first?.httpBody)) as? [String: Any])
        XCTAssertEqual(body["store"] as? String, "googlePlay")
        XCTAssertEqual(body["accountId"] as? String, "acc")
        XCTAssertEqual(body["categories"] as? [String: Bool], ["renewal": true])
        XCTAssertEqual((body["apps"] as? [[String: String]])?.first?["packageName"], "com.acme.trail")
        XCTAssertNil(body["oidcServiceAccount"], "Token-in-URL only")
    }

    func testAnExistingHookIsNotNew() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/revenue-hooks", method: "POST", status: 200, body: hookJSON)

        let hook = try await makeClient(transport).registerGooglePlayRevenueHook(PushRelayGooglePlayHookRequest(
            accountId: "acc", apps: [PushRelayGooglePlayHookApp(packageName: "com.acme.trail")], categories: nil
        ))

        XCTAssertFalse(hook.isNew)
    }

    func testCategoriesArePatchedAlone() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/revenue-hooks/h-1", method: "PATCH", body: hookJSON)

        _ = try await makeClient(transport).updateGooglePlayRevenueHook(id: "h-1", PushRelayGooglePlayHookChanges(categories: ["refund": false]))

        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.httpMethod, "PATCH")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(Set(body.keys), ["categories"])
    }

    func testTheStatusReadsTheTestTime() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/revenue-hooks/h-1", method: "GET",
                     body: #"{"hookId":"h-1","store":"googlePlay","url":"https://relay.test/rtdn/h-1?token=ab","apps":[],"categories":{},"testReceived":true,"lastTestAt":1765600000,"lastNotificationAt":1765600001}"#)

        let hook = try await makeClient(transport).googlePlayRevenueHook(id: "h-1")

        XCTAssertTrue(hook.testReceived)
        XCTAssertEqual(hook.lastTestAt, 1_765_600_000)
        XCTAssertEqual(hook.lastNotificationAt, 1_765_600_001)
    }
}

// MARK: - Notification Service Extension

/// `GooglePlayRevenueAlertContent`: what a Google Play revenue push says on
/// the device.
final class GooglePlayRevenueAlertContentTests: XCTestCase {

    private let entry = GooglePlayRevenueHookEntry.fixture(accountId: "acc-1")

    private func userInfo(event: String, category: String?, productId: String? = nil, appId: String = "com.acme.trail",
                          host: String = "googlePlay") -> [AnyHashable: Any] {
        var sc: [String: Any] = ["v": 1, "kind": "revenue", "host": host, "store": host, "hookId": "play-hook-1234", "event": event,
                                 "accountId": "acc-1", "appId": appId, "deepLink": "stackconnect://app/acc-1/\(appId)"]
        sc["category"] = category
        sc["productId"] = productId
        return ["aps": ["category": "ASC_REVENUE"], "sc": sc]
    }

    func testAPurchaseNamesTheAppAndTheProduct() throws {
        let payload = try XCTUnwrap(GooglePlayRevenueAlertPayload(userInfo: userInfo(event: "ONE_TIME_PRODUCT_PURCHASED",
                                                                                     category: "purchase", productId: "coins.100")))

        let text = try XCTUnwrap(GooglePlayRevenueAlertContent.resolve(payload, entry: entry, fallbackBody: "relay"))

        XCTAssertEqual(text.title, "Google Play")
        XCTAssertEqual(text.body, "New purchase: Trailhead · coins.100")
        XCTAssertEqual(text.deepLink, DeepLink.revenue(accountId: "acc-1", appId: "com.acme.trail").url)
        XCTAssertEqual(DeepLink(url: text.deepLink), .revenue(accountId: "acc-1", appId: "com.acme.trail"), "Opens the app's Revenue screen")
    }

    func testASubscriptionWithoutAProductNamesTheApp() throws {
        let payload = try XCTUnwrap(GooglePlayRevenueAlertPayload(userInfo: userInfo(event: "SUBSCRIPTION_PURCHASED", category: "subscription")))

        let text = try XCTUnwrap(GooglePlayRevenueAlertContent.resolve(payload, entry: entry, fallbackBody: "relay"))

        XCTAssertEqual(text.body, "New subscription: Trailhead", "Never the raw event name")
    }

    func testEveryEventIsWorded() {
        let expected: [(String, String)] = [
            ("SUBSCRIPTION_RENEWED", "Subscription renewed: Trailhead"),
            ("SUBSCRIPTION_RECOVERED", "Subscription renewed: Trailhead"),
            ("SUBSCRIPTION_CANCELED", "Subscription canceled: Trailhead"),
            ("SUBSCRIPTION_CANCELLATION_SCHEDULED", "Subscription canceled: Trailhead"),
            ("SUBSCRIPTION_IN_GRACE_PERIOD", "Billing problem: Trailhead"),
            ("SUBSCRIPTION_ON_HOLD", "Billing problem: Trailhead"),
            ("VOIDED_PURCHASE", "Refund: Trailhead")
        ]
        for (event, body) in expected {
            let payload = GooglePlayRevenueAlertPayload(hookId: "h", event: event, appId: "com.acme.trail")
            XCTAssertEqual(GooglePlayRevenueAlertContent.body(for: payload, appName: "Trailhead"), body, event)
        }
    }

    func testAnAppMissingFromTheHookShowsItsPackageName() throws {
        let payload = try XCTUnwrap(GooglePlayRevenueAlertPayload(userInfo: userInfo(event: "VOIDED_PURCHASE", category: "refund",
                                                                                     appId: "com.acme.other")))

        let text = try XCTUnwrap(GooglePlayRevenueAlertContent.resolve(payload, entry: entry, fallbackBody: "relay"))

        XCTAssertEqual(text.body, "Refund: com.acme.other")
    }

    func testAnUnknownHookKeepsTheRelayText() throws {
        let payload = try XCTUnwrap(GooglePlayRevenueAlertPayload(userInfo: userInfo(event: "ONE_TIME_PRODUCT_PURCHASED", category: "purchase")))

        XCTAssertNil(GooglePlayRevenueAlertContent.resolve(payload, entry: nil, fallbackBody: "relay"))
    }

    func testAnUnmappedEventKeepsTheRelayBody() throws {
        let payload = GooglePlayRevenueAlertPayload(hookId: "play-hook-1234", event: "SOMETHING_NEW", appId: "com.acme.trail")

        let text = try XCTUnwrap(GooglePlayRevenueAlertContent.resolve(payload, entry: entry, fallbackBody: "relay text"))

        XCTAssertEqual(text.body, "relay text")
    }

    func testTheStoresAreToldApart() {
        let play = userInfo(event: "ONE_TIME_PRODUCT_PURCHASED", category: "purchase")
        let appStore = userInfo(event: "SUBSCRIBED", category: nil, host: "appStoreConnect")

        XCTAssertNil(AppStoreRevenueAlertPayload(userInfo: play), "The App Store path ignores Google Play pushes")
        XCTAssertNotNil(GooglePlayRevenueAlertPayload(userInfo: play))
        XCTAssertNil(GooglePlayRevenueAlertPayload(userInfo: appStore))
    }

    func testATapOpensTheAppScreen() {
        let outcome = NotificationResponseRouter.outcome(userInfo: userInfo(event: "ONE_TIME_PRODUCT_PURCHASED", category: "purchase"),
                                                         actionIdentifier: UNNotificationDefaultActionIdentifier)

        XCTAssertEqual(outcome, .open(URL(string: "stackconnect://app/acc-1/com.acme.trail")!))
        XCTAssertEqual(DeepLink(url: URL(string: "stackconnect://app/acc-1/com.acme.trail")!), .app(accountId: "acc-1", appId: "com.acme.trail"))
    }
}

// MARK: - Settings

/// Settings › Push › Google Play (`GooglePlayPushSettingsViewModel`).
@MainActor
final class GooglePlayPushSettingsViewModelTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var relay: MockPushRelayClient!
    private var pubSub: MockPubSubClient!
    private var store: InMemoryGooglePlayRevenueHookStore!
    private var keychain: MockKeyStorable!
    private var service: GooglePlayRevenueAlertService!
    private let account = AccountModel(name: "Acme Play", providerType: .googlePlay)

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        relay = MockPushRelayClient(identity: .fixture)
        relay.preferences = PushAlertPreferences(categories: [.revenue: true, .revenueRenewals: false])
        pubSub = MockPubSubClient()
        store = InMemoryGooglePlayRevenueHookStore()
        keychain = MockKeyStorable()
        service = GooglePlayRevenueAlertService(relay: relay, pubSub: StubPubSubSessionFactory(client: pubSub), store: store,
                                                alerts: MockAlertTokenRefresher(), keychain: keychain,
                                                sleep: { _ in }, pollInterval: .seconds(3), pollTimeout: .seconds(6))
        try await storage.save(account, id: account.id)
        let items = [GooglePlayAppItem(id: "1", packageName: "com.acme.trail", title: "Trailhead", isManuallyAdded: false),
                     GooglePlayAppItem(id: "2", packageName: "com.acme.old", title: "Old", isManuallyAdded: false, isArchived: true)]
        try await storage.save(items, id: GooglePlayAppItem.cacheKey(accountId: account.id))
    }

    private func makeViewModel(accountScope: String? = nil) -> GooglePlayPushSettingsViewModel {
        GooglePlayPushSettingsViewModel(storage: storage, service: service, relay: relay, keychain: keychain,
                                        analytics: MockAnalyticsTracker(),
                                        notificationAuthorization: StubNotificationAuthorizationCenter(status: .authorized),
                                        showsOwnerId: false, accountScope: accountScope)
    }

    // MARK: - Account scope (Settings › Accounts › an account › Push Notifications)

    /// A second Google Play account ("Beacon Play", app "com.beacon.app").
    private func addSecondAccount() async throws -> AccountModel {
        let second = AccountModel(name: "Beacon Play", providerType: .googlePlay)
        try await storage.save(second, id: second.id)
        try await storage.save([GooglePlayAppItem(id: "3", packageName: "com.beacon.app", title: "Beacon", isManuallyAdded: false)],
                               id: GooglePlayAppItem.cacheKey(accountId: second.id))
        return second
    }

    func testWithoutAScopeEveryGooglePlayAccountIsListed() async throws {
        let second = try await addSecondAccount()
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.accounts.map(\.id), [account.id, second.id], "By name: Acme Play, Beacon Play")
        XCTAssertNil(sut.uiState.scopedAccountName)
    }

    func testAScopeListsOnlyThatAccountAndItsApps() async throws {
        let second = try await addSecondAccount()
        let sut = makeViewModel(accountScope: second.id)

        await sut.load()

        XCTAssertEqual(sut.uiState.accounts.map(\.id), [second.id], "No other account's section")
        XCTAssertEqual(sut.uiState.accounts.first?.apps.map(\.packageName), ["com.beacon.app"])
        XCTAssertEqual(sut.uiState.scopedAccountName, "Beacon Play", "Titled with the account")
    }

    func testAScopedImportedAccountShowsItsOwnReason() async throws {
        _ = try await addSecondAccount()
        var imported = AccountModel(name: "Shared Play", providerType: .googlePlay)
        imported.origin = .imported
        try await storage.save(imported, id: imported.id)
        let sut = makeViewModel(accountScope: imported.id)

        await sut.load()

        XCTAssertEqual(sut.uiState.accounts.map(\.id), [imported.id])
        XCTAssertEqual(sut.uiState.accounts.first?.apps, [], "No apps: the account's empty state")
        XCTAssertNotNil(sut.uiState.accounts.first?.unavailableReason)
    }

    func testReleaseAlertsToggleInAScopedScreenActsOnTheAccount() async throws {
        let second = try await addSecondAccount()
        let sut = makeViewModel(accountScope: second.id)
        await sut.load()
        let before = sut.uiState.accounts.first?.releaseAlertsOn ?? false

        await sut.setReleaseAlerts(!before, accountId: second.id)

        XCTAssertEqual(sut.uiState.accounts.first?.releaseAlertsOn, !before)
    }

    func testLoadListsTheAccountWithItsActiveApps() async throws {
        let sut = makeViewModel()

        await sut.load()

        let section = try XCTUnwrap(sut.uiState.accounts.first)
        XCTAssertEqual(section.apps.map(\.packageName), ["com.acme.trail"], "Archived apps are left out")
        XCTAssertFalse(section.isOn)
        XCTAssertTrue(section.isEligible)
    }

    func testTurningOnOpensThePlayConsoleStepAndWaitsForTheTest() async throws {
        relay.playStatuses = [.success(PushRelayGooglePlayHook(hookId: "play-hook-1234", url: nil, testReceived: true, lastTestAt: 42))]
        let sut = makeViewModel()
        await sut.load()

        await sut.setRevenueAlerts(true, accountId: account.id)

        XCTAssertEqual(sut.uiState.setup?.topicName, "projects/acme-play/topics/stackconnect-play-rtdn")
        XCTAssertEqual(sut.uiState.setup?.state, .waiting)
        await sut.waitForTestNotification()
        XCTAssertEqual(sut.uiState.setup?.state, .received)
        XCTAssertEqual(sut.uiState.accounts.first?.entry?.testReceived, true)
    }

    func testNoTestInTimeOffersRetry() async throws {
        relay.playStatuses = [.success(PushRelayGooglePlayHook(hookId: "play-hook-1234", url: nil))]
        let sut = makeViewModel()
        await sut.load()
        await sut.setRevenueAlerts(true, accountId: account.id)

        await sut.waitForTestNotification()

        XCTAssertEqual(sut.uiState.setup?.state, .timedOut)
    }

    func testAPermissionErrorIsShownWithRetry() async throws {
        pubSub.errors[.topic] = .permissionDenied(projectId: "acme-play")
        let sut = makeViewModel()
        await sut.load()

        await sut.setRevenueAlerts(true, accountId: account.id)

        let section = try XCTUnwrap(sut.uiState.accounts.first)
        XCTAssertFalse(section.isOn)
        XCTAssertEqual(section.failedAction, .enable)
        XCTAssertTrue(section.errorMessage?.contains("Pub/Sub Admin") == true)
        XCTAssertNil(sut.uiState.setup)
    }

    func testTurningRenewalsOnPatchesTheHookAndTheOwnerSwitch() async throws {
        store.items = [GooglePlayRevenueHookEntry.fixture(accountId: account.id)]
        let sut = makeViewModel()
        await sut.load()

        await sut.setCategory(.renewal, isOn: true, accountId: account.id)

        XCTAssertEqual(relay.playHookChanges.map { $0.changes }, [PushRelayGooglePlayHookChanges(categories: ["renewal": true])])
        XCTAssertEqual(relay.preferenceChanges, [[.revenueRenewals: true]], "Renewals need the owner's switch too")
        XCTAssertEqual(sut.uiState.accounts.first?.isCategoryOn(.renewal), true)
    }

    func testTurningARefundOffIsOnlyAPatch() async throws {
        store.items = [GooglePlayRevenueHookEntry.fixture(accountId: account.id)]
        let sut = makeViewModel()
        await sut.load()

        await sut.setCategory(.refund, isOn: false, accountId: account.id)

        XCTAssertEqual(relay.playHookChanges.map { $0.changes }, [PushRelayGooglePlayHookChanges(categories: ["refund": false])])
        XCTAssertTrue(relay.preferenceChanges.isEmpty)
    }

    func testAFailedCategoryChangeIsUndone() async throws {
        store.items = [GooglePlayRevenueHookEntry.fixture(accountId: account.id)]
        relay.updatePlayHookError = .server(statusCode: 500)
        let sut = makeViewModel()
        await sut.load()

        await sut.setCategory(.refund, isOn: false, accountId: account.id)

        XCTAssertEqual(sut.uiState.accounts.first?.isCategoryOn(.refund), true)
        XCTAssertNotNil(sut.uiState.accounts.first?.categoryError)
    }

    func testAGoogleSignInAccountSaysWhy() async throws {
        keychain.setObject(GooglePlayCredentials(googleLoginId: "login-1"), forKey: "credentials.\(account.id)")
        let sut = makeViewModel()

        await sut.load()

        let section = try XCTUnwrap(sut.uiState.accounts.first)
        XCTAssertFalse(section.isEligible)
        XCTAssertEqual(section.unavailableReason, GooglePubSubError.serviceAccountRequired.message)
    }

    func testTurningOffRemovesTheEntry() async throws {
        store.items = [GooglePlayRevenueHookEntry.fixture(accountId: account.id)]
        let sut = makeViewModel()
        await sut.load()

        await sut.setRevenueAlerts(false, accountId: account.id)

        XCTAssertFalse(try XCTUnwrap(sut.uiState.accounts.first).isOn)
        XCTAssertEqual(pubSub.calls, [.deleteSubscription])
        XCTAssertEqual(relay.deletedRevenueHookIds, ["play-hook-1234"])
    }

    // MARK: - Receiving alerts group

    func testAccountsWithRevenueAlertsOnComeFirstAndLeaveTheOthers() async throws {
        let second = try await addSecondAccount()
        await store.save(.fixture(accountId: second.id))
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.receivingAccounts.map(\.id), [second.id])
        XCTAssertEqual(sut.uiState.otherAccounts.map(\.id), [account.id], "Beacon Play is on: its own group hides")
    }

    func testNothingOnHidesTheReceivingGroup() async throws {
        let second = try await addSecondAccount()
        let sut = makeViewModel()

        await sut.load()

        XCTAssertTrue(sut.uiState.receivingAccounts.isEmpty)
        XCTAssertEqual(sut.uiState.otherAccounts.map(\.id), [account.id, second.id], "By name, as before")
    }

    func testReleaseAlertsAloneDoNotCountAsReceiving() async throws {
        let sut = makeViewModel()

        await sut.load()

        XCTAssertTrue(sut.uiState.accounts.first?.releaseAlertsOn ?? false, "On by default")
        XCTAssertTrue(sut.uiState.receivingAccounts.isEmpty, "Local alerts of the sync, not push")
    }

    func testTurningOnMovesTheAccountAndOffMovesItBack() async throws {
        relay.playStatuses = [.success(PushRelayGooglePlayHook(hookId: "play-hook-1234", url: nil, testReceived: true, lastTestAt: 42))]
        let second = try await addSecondAccount()
        let sut = makeViewModel()
        await sut.load()

        await sut.setRevenueAlerts(true, accountId: second.id)

        XCTAssertEqual(sut.uiState.receivingAccounts.map(\.id), [second.id])
        XCTAssertEqual(sut.uiState.otherAccounts.map(\.id), [account.id])

        await sut.setRevenueAlerts(false, accountId: second.id)

        XCTAssertTrue(sut.uiState.receivingAccounts.isEmpty)
        XCTAssertEqual(sut.uiState.otherAccounts.map(\.id), [account.id, second.id], "Back in its place")
    }

    func testAFailedTurnOnStaysWithItsError() async throws {
        pubSub.errors[.topic] = .permissionDenied(projectId: "acme-play")
        let sut = makeViewModel()
        await sut.load()

        await sut.setRevenueAlerts(true, accountId: account.id)

        XCTAssertTrue(sut.uiState.receivingAccounts.isEmpty)
        XCTAssertNotNil(sut.uiState.otherAccounts.first?.errorMessage, "The message stays with the account")
    }

    func testAPendingTurnOnKeepsTheAccountWhereItWas() {
        var section = GooglePlayPushAccountSection(account: account)
        section.inFlight = .enable

        XCTAssertTrue(GooglePlayPushSettingsUiState.grouped([section]).receiving.isEmpty)
    }
}

// MARK: - Ask an Admin (Google Play)

/// The Google Play errors only someone else fixes offer "Ask an Admin" with
/// the steps; the others don't. The Play Console step offers "Share Steps".
@MainActor
final class GooglePlayPushSettingsPermissionRequestTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var relay: MockPushRelayClient!
    private var pubSub: MockPubSubClient!
    private var factory: StubPubSubSessionFactory!
    private var keychain: MockKeyStorable!
    private let account = AccountModel(name: "Contoso", providerType: .googlePlay)

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        relay = MockPushRelayClient(identity: .fixture)
        relay.preferences = PushAlertPreferences(categories: [.revenue: true, .revenueRenewals: false])
        pubSub = MockPubSubClient()
        factory = StubPubSubSessionFactory(client: pubSub)
        keychain = MockKeyStorable()
        keychain.setObject(GooglePlayCredentials(serviceAccountJSON: GooglePlayTestFixtures.serviceAccountJSON(projectId: "acme-play")),
                           forKey: "credentials.\(account.id)")
        try await storage.save(account, id: account.id)
        let items = [GooglePlayAppItem(id: "1", packageName: "com.acme.trail", title: "Trailhead", isManuallyAdded: false),
                     GooglePlayAppItem(id: "2", packageName: "com.acme.summit", title: "", isManuallyAdded: false)]
        try await storage.save(items, id: GooglePlayAppItem.cacheKey(accountId: account.id))
    }

    private func makeViewModel() -> GooglePlayPushSettingsViewModel {
        let service = GooglePlayRevenueAlertService(relay: relay, pubSub: factory, store: InMemoryGooglePlayRevenueHookStore(),
                                                    alerts: MockAlertTokenRefresher(), keychain: keychain,
                                                    sleep: { _ in }, pollInterval: .seconds(3), pollTimeout: .seconds(6))
        return GooglePlayPushSettingsViewModel(storage: storage, service: service, relay: relay, keychain: keychain,
                                               analytics: MockAnalyticsTracker(),
                                               notificationAuthorization: StubNotificationAuthorizationCenter(status: .authorized),
                                               showsOwnerId: false)
    }

    private func turnOn(failingAt step: MockPubSubClient.Step, with error: GooglePubSubError) async throws -> GooglePlayPushAccountSection {
        pubSub.errors[step] = error
        let sut = makeViewModel()
        await sut.load()
        await sut.setRevenueAlerts(true, accountId: account.id)
        return try XCTUnwrap(sut.uiState.accounts.first)
    }

    /// Regression (found on a device): "The service account can't manage
    /// Pub/Sub in project …" offered no way to send the fix to the project's
    /// admin.
    func testMissingPubSubRightsAskForPubSubAdminWithTheProjectAndTheServiceAccount() async throws {
        let section = try await turnOn(failingAt: .topic, with: .permissionDenied(projectId: "acme-play"))

        XCTAssertEqual(section.permissionRequest,
                       .pubSubAdmin(projectId: "acme-play", serviceAccountEmail: GooglePlayTestFixtures.clientEmail))
        XCTAssertNotNil(section.errorMessage)
    }

    func testADisabledAPIAsksToEnableIt() async throws {
        let section = try await turnOn(failingAt: .topic, with: .apiDisabled(projectId: "acme-play"))

        XCTAssertEqual(section.permissionRequest, .enablePubSubAPI(projectId: "acme-play"))
    }

    func testAnOrganizationPolicyAsksTheOrgAdminForTheKeysProject() async throws {
        let section = try await turnOn(failingAt: .grant, with: .organizationPolicy)

        XCTAssertEqual(section.permissionRequest, .allowGooglePlayPublisher(projectId: "acme-play"))
    }

    func testErrorsThePersonFixesAloneAskNobody() async throws {
        let errors: [GooglePubSubError] = [.offline, .network, .server(statusCode: 503), .unauthenticated, .missingCredentials,
                                           .missingProjectId, .notFound, .rejected(statusCode: 400), .invalidResponse]
        for error in errors {
            pubSub.errors = [:]
            let section = try await turnOn(failingAt: .topic, with: error)
            XCTAssertNotNil(section.errorMessage, "\(error)")
            XCTAssertNil(section.permissionRequest, "\(error)")
        }
    }

    func testARelayFailureAsksNobody() async throws {
        relay.registerPlayHookError = .server(statusCode: 500)
        let sut = makeViewModel()
        await sut.load()

        await sut.setRevenueAlerts(true, accountId: account.id)

        let section = try XCTUnwrap(sut.uiState.accounts.first)
        XCTAssertNotNil(section.errorMessage)
        XCTAssertNil(section.permissionRequest)
    }

    func testRetryClearsTheRequestUntilTheNextFailure() async throws {
        pubSub.errors[.topic] = .permissionDenied(projectId: "acme-play")
        let sut = makeViewModel()
        await sut.load()
        await sut.setRevenueAlerts(true, accountId: account.id)
        XCTAssertNotNil(sut.uiState.accounts.first?.permissionRequest)

        pubSub.errors = [:]
        await sut.retry(accountId: account.id)

        XCTAssertNil(sut.uiState.accounts.first?.permissionRequest)
        XCTAssertNil(sut.uiState.accounts.first?.errorMessage)
    }

    func testThePlayConsoleStepSharesTheTopicAndEveryApp() async throws {
        let sut = makeViewModel()
        await sut.load()

        await sut.setRevenueAlerts(true, accountId: account.id)

        let setup = try XCTUnwrap(sut.uiState.setup)
        XCTAssertEqual(setup.shareRequest, .playConsoleNotifications(topicName: "projects/acme-play/topics/stackconnect-play-rtdn",
                                                                     appNames: ["com.acme.summit", "Trailhead"]))
    }
}

// MARK: - Push hub

/// Settings › Push: the Google Play row counts the apps with revenue alerts
/// on.
@MainActor
final class PushSettingsHubGooglePlayTests: XCTestCase {

    func testTheGooglePlayRowCountsTheAppsOfAccountsWithRevenueAlertsOn() async throws {
        let storage = MockPersistentStorable()
        let play = AccountModel(name: "Acme Play", providerType: .googlePlay)
        try await storage.save(play, id: play.id)
        var entry = GooglePlayRevenueHookEntry.fixture(accountId: play.id)
        entry.apps.append(GooglePlayRevenueHookApp(packageName: "com.acme.summit", name: "Summit"))
        let orphan = GooglePlayRevenueHookEntry.fixture(hookId: "gone-hook", accountId: "deleted-account")
        let sut = PushSettingsHubViewModel(storage: storage, service: MockCIPushSubscriptionService(), appStorePush: MockAppStorePushService(),
                                           revenueHooks: InMemoryAppStoreRevenueHookStore(),
                                           playRevenueHooks: InMemoryGooglePlayRevenueHookStore([entry, orphan]),
                                           relay: MockPushRelayClient())

        await sut.load()

        XCTAssertEqual(sut.uiState.googlePlay, .appsOn(2))
        XCTAssertEqual(sut.uiState.appStoreConnect, .noAccount, "App Store Connect counts apart")
    }

    func testNoGooglePlayAccountSaysSo() async {
        let sut = PushSettingsHubViewModel(storage: MockPersistentStorable(), service: MockCIPushSubscriptionService(),
                                           appStorePush: MockAppStorePushService(), revenueHooks: InMemoryAppStoreRevenueHookStore(),
                                           playRevenueHooks: InMemoryGooglePlayRevenueHookStore(), relay: MockPushRelayClient())

        await sut.load()

        XCTAssertEqual(sut.uiState.googlePlay, .noAccount)
    }

    func testTheGooglePlayRowPushesItsScreen() async {
        let sut = HomeCoordinator(pushGate: StubPushFeatureGate(isSubscribed: true))
        var routes: [HomeRoute] = []
        sut.routeHandler = { routes.append($0) }

        await sut.navigateToPushSettingsGooglePlay().value

        XCTAssertEqual(routes, [.pushSettingsGooglePlay])
    }
}

// MARK: - No account (empty state)

/// Settings › Push › Google Play without an account: the empty state and its
/// "Connect Google Play Account", which opens the wizard on Google Play
/// (only while `googlePlayAccounts` lets new accounts be added).
extension GooglePlayPushSettingsViewModelTests {

    private func makeViewModel(storage: MockPersistentStorable, analytics: MockAnalyticsTracker = MockAnalyticsTracker(),
                               flags: FeatureFlags = .googlePlayOn, accountScope: String? = nil) -> GooglePlayPushSettingsViewModel {
        GooglePlayPushSettingsViewModel(storage: storage, service: service, relay: relay, keychain: keychain,
                                        analytics: analytics,
                                        notificationAuthorization: StubNotificationAuthorizationCenter(status: .authorized),
                                        showsOwnerId: false, accountScope: accountScope, featureFlags: flags)
    }

    func testNoAccountShowsTheEmptyStateOnceLoaded() async {
        let sut = makeViewModel(storage: MockPersistentStorable())
        XCTAssertFalse(sut.uiState.showsEmptyState, "Never before the accounts are read")

        await sut.load()

        XCTAssertTrue(sut.uiState.showsEmptyState)
        XCTAssertTrue(sut.uiState.canConnectAccount)
        XCTAssertEqual(sut.uiState.provider, .googlePlay)
    }

    func testAnAccountShowsTheContent() async {
        let sut = makeViewModel(storage: storage)

        await sut.load()

        XCTAssertFalse(sut.uiState.showsEmptyState)
        XCTAssertTrue(sut.uiState.hasAccounts)
    }

    func testAScopedScreenWithoutItsAccountShowsNoEmptyState() async {
        let sut = makeViewModel(storage: MockPersistentStorable(), accountScope: "gone")

        await sut.load()

        XCTAssertFalse(sut.uiState.showsEmptyState)
    }

    /// 2.3.10: no new Google Play account while the flag is OFF, so no button.
    func testNoConnectButtonWhileGooglePlayAccountsIsOff() async {
        let sut = makeViewModel(storage: MockPersistentStorable(), flags: .googlePlayOff)

        await sut.load()

        XCTAssertTrue(sut.uiState.showsEmptyState)
        XCTAssertFalse(sut.uiState.canConnectAccount)
    }

    func testConnectOpensTheWizardOnGooglePlayAndIsTracked() async {
        let analytics = MockAnalyticsTracker()
        let sut = makeViewModel(storage: MockPersistentStorable(), analytics: analytics)
        await sut.load()

        XCTAssertEqual(sut.connectAccount(), .kind(.provider(.googlePlay)))

        let tap = analytics.taps(of: .pushSettingsConnectAccount).first
        XCTAssertEqual(tap?.parameters[AnalyticsParameterKey.screenName], .string(AnalyticsScreen.pushSettingsGooglePlay.rawValue))
        XCTAssertEqual(tap?.parameters[AnalyticsParameterKey.kind], .string(ProviderType.googlePlay.rawValue))
    }

    /// Back from the wizard with a new account: the next load shows it.
    func testLoadingAgainAfterConnectingShowsTheContent() async throws {
        let emptyStorage = MockPersistentStorable()
        let sut = makeViewModel(storage: emptyStorage)
        await sut.load()
        XCTAssertTrue(sut.uiState.showsEmptyState)

        try await emptyStorage.save(account, id: account.id)
        await sut.load()

        XCTAssertFalse(sut.uiState.showsEmptyState)
        XCTAssertEqual(sut.uiState.accounts.map(\.id), [account.id])
    }
}
