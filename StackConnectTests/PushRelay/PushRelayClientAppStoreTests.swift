import XCTest
@testable import StackConnect

/// `PushRelayClient`, Phase 4 (plan `push-subscription.md`, "Phase 4
/// contract"): the App Store Connect hooks, the review push-to-start token
/// and the review activity tokens.
@MainActor
final class PushRelayClientAppStoreTests: XCTestCase {

    private let base = URL(string: "https://relay.test")!

    private func makeClient(_ transport: StubCodeHostTransport) -> (PushRelayClient, InMemoryPushRelayIdentityStore) {
        let store = InMemoryPushRelayIdentityStore(identity: .fixture)
        return (PushRelayClient(baseURL: base, transport: transport, identityStore: store, environment: .sandbox), store)
    }

    private func json(_ request: URLRequest) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
    }

    // MARK: - Hooks

    func testCreateAppStoreHookPostsAuthenticatedAndDecodes() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/asc-hooks", method: "POST", status: 201,
                     body: #"{"hookId":"h-1","url":"https://relay.test/asc/h-1","secret":"s3"}"#)
        let (client, _) = makeClient(transport)

        let hook = try await client.createAppStoreHook()

        XCTAssertEqual(hook, PushRelayAppStoreHook(hookId: "h-1", url: "https://relay.test/asc/h-1", secret: "s3"))
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer secret-abc")
        XCTAssertEqual(try json(request).count, 0, "No app id or name reaches the relay (D3)")
    }

    func testListAndDeleteAppStoreHooks() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/asc-hooks", method: "GET", body: #"[{"hookId":"h-1","url":"https://relay.test/asc/h-1"}]"#)
        transport.on("/v1/asc-hooks/h-1", method: "DELETE", status: 204, body: "")
        let (client, _) = makeClient(transport)

        let hooks = try await client.appStoreHooks()
        try await client.deleteAppStoreHook(id: "h-1")

        XCTAssertEqual(hooks, [PushRelayAppStoreHookSummary(hookId: "h-1", url: "https://relay.test/asc/h-1")])
        XCTAssertEqual(transport.requests.last?.httpMethod, "DELETE")
        XCTAssertEqual(transport.requests.last?.url?.path, "/v1/asc-hooks/h-1")
    }

    func testCreateAppStoreHookMapsTheStatus() async {
        let transport = StubCodeHostTransport()
        transport.on("/v1/asc-hooks", method: "POST", status: 503, body: "{}")
        let (client, _) = makeClient(transport)

        do {
            _ = try await client.createAppStoreHook()
            XCTFail("Expected a server error")
        } catch {
            XCTAssertEqual(error as? PushRelayError, .server(statusCode: 503))
        }
    }

    // MARK: - Revenue hooks

    func testCreateRevenueHookPostsAuthenticatedWithAnEmptyBodyAndDecodes() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/revenue-hooks", method: "POST", status: 201,
                     body: #"{"hookId":"r-1","url":"https://relay.test/revenue/r-1"}"#)
        let (client, _) = makeClient(transport)

        let hook = try await client.createRevenueHook()

        XCTAssertEqual(hook, PushRelayRevenueHook(hookId: "r-1", url: "https://relay.test/revenue/r-1"))
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/v1/revenue-hooks")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer secret-abc")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(try json(request).count, 0, "No app id or name reaches the relay")
    }

    func testListAndDeleteRevenueHooks() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/revenue-hooks", method: "GET",
                     body: #"[{"hookId":"r-1","url":"https://relay.test/revenue/r-1"},{"hookId":"r-2","url":"https://relay.test/revenue/r-2"}]"#)
        transport.on("/v1/revenue-hooks/r-1", method: "DELETE", status: 204, body: "")
        let (client, _) = makeClient(transport)

        let hooks = try await client.revenueHooks()
        try await client.deleteRevenueHook(id: "r-1")

        XCTAssertEqual(hooks.map(\.hookId), ["r-1", "r-2"])
        XCTAssertEqual(hooks.first?.url, "https://relay.test/revenue/r-1")
        XCTAssertEqual(transport.requests.first?.httpMethod, "GET")
        XCTAssertNil(transport.requests.first?.httpBody)
        XCTAssertEqual(transport.requests.last?.httpMethod, "DELETE")
        XCTAssertEqual(transport.requests.last?.url?.path, "/v1/revenue-hooks/r-1")
        XCTAssertEqual(transport.requests.last?.value(forHTTPHeaderField: "Authorization"), "Bearer secret-abc")
    }

    func testTooManyRevenueHooksIsARejection() async {
        let transport = StubCodeHostTransport()
        transport.on("/v1/revenue-hooks", method: "POST", status: 409, body: #"{"error":"too many revenue hooks"}"#)
        let (client, _) = makeClient(transport)

        do {
            _ = try await client.createRevenueHook()
            XCTFail("Expected a rejection")
        } catch {
            XCTAssertEqual(error as? PushRelayError, .rejected(statusCode: 409))
        }
    }

    func testRevenueHookCallsNeedTheDeviceIdentity() async {
        let transport = StubCodeHostTransport()
        let client = PushRelayClient(baseURL: base, transport: transport, identityStore: InMemoryPushRelayIdentityStore(),
                                     environment: .sandbox)

        do {
            _ = try await client.createRevenueHook()
            XCTFail("Expected notRegistered")
        } catch {
            XCTAssertEqual(error as? PushRelayError, .notRegistered)
        }
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testRevenueHookLogPathHasNoId() {
        XCTAssertEqual(PushRelayClient.logPath("/v1/revenue-hooks/r-1"), "/v1/revenue-hooks")
    }

    // MARK: - Review tokens

    func testReviewPushToStartTokenIsPutAndRemembered() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/devices/me", method: "PUT", body: #"{"ok":true}"#)
        let (client, store) = makeClient(transport)

        try await client.updateReviewPushToStartToken("abcd")

        let body = try json(XCTUnwrap(transport.requests.first))
        XCTAssertEqual(body["reviewPushToStartToken"] as? String, "abcd")
        XCTAssertNil(body["pushToStartToken"], "The CI token is left as is")
        XCTAssertEqual(store.lastReviewPushToStartToken, "abcd")
        XCTAssertEqual(client.lastReviewPushToStartToken, "abcd")
    }

    func testClearReviewPushToStartTokenSendsNull() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/devices/me", method: "PUT", body: #"{"ok":true}"#)
        let (client, store) = makeClient(transport)
        store.lastReviewPushToStartToken = "abcd"

        try await client.clearReviewPushToStartToken()

        let body = try json(XCTUnwrap(transport.requests.first))
        XCTAssertTrue(body["reviewPushToStartToken"] is NSNull)
        XCTAssertNil(body["pushToStartToken"])
        XCTAssertNil(store.lastReviewPushToStartToken)
    }

    func testReviewActivityTokenUsesTheReviewKind() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/activity-tokens", method: "POST", body: #"{"ok":true}"#)
        let (client, _) = makeClient(transport)

        try await client.registerReviewActivityToken(activityKey: "h-1|v-1", token: "00ff")

        let body = try json(XCTUnwrap(transport.requests.first))
        XCTAssertEqual(body["kind"] as? String, "review")
        XCTAssertEqual(body["activityKey"] as? String, "h-1|v-1")
        XCTAssertEqual(body["token"] as? String, "00ff")
        XCTAssertNil(body["runKey"])
    }

    func testDeviceStatusDecodesTheReviewToken() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/devices/me", method: "GET",
                     body: #"{"ownerId":"o","deviceId":"d","environment":"sandbox","canPush":true,"hasPushToStartToken":false,"hasReviewPushToStartToken":true}"#)
        let (client, _) = makeClient(transport)

        let status = try await client.deviceStatus()

        XCTAssertTrue(status.hasReviewPushToStartToken)
    }

    func testDeviceStatusWithoutTheReviewFieldDefaultsToFalse() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/devices/me", method: "GET",
                     body: #"{"ownerId":"o","deviceId":"d","environment":"sandbox","canPush":true,"hasPushToStartToken":false}"#)
        let (client, _) = makeClient(transport)

        let status = try await client.deviceStatus()

        XCTAssertFalse(status.hasReviewPushToStartToken)
    }

    // MARK: - Alert preferences

    func testTheAppStoreConnectCategoriesDecodeFromTheRelay() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/alert-prefs", method: "GET",
                     body: #"{"categories":{"app_version_status":true,"build_processing":false,"testflight_review":true,"testflight_feedback":false,"future_thing":true}}"#)
        let (client, _) = makeClient(transport)

        let preferences = try await client.alertPreferences()

        XCTAssertTrue(preferences.isOn(.appVersionStatus))
        XCTAssertFalse(preferences.isOn(.buildProcessing))
        XCTAssertTrue(preferences.isOn(.testFlightReview))
        XCTAssertFalse(preferences.isOn(.testFlightFeedback))
    }

    func testTheBackgroundSyncCategoryDecodesAndDefaultsToOn() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/alert-prefs", method: "GET",
                     body: #"{"categories":{"background_sync":false}}"#)
        let (client, _) = makeClient(transport)

        let preferences = try await client.alertPreferences()

        XCTAssertFalse(preferences.isOn(.backgroundSync))
        XCTAssertTrue(PushAlertPreferences().isOn(.backgroundSync), "Not listed: the relay's default (on)")
    }

    func testUpdatingBackgroundSyncSendsOnlyThatCategory() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/alert-prefs", method: "PUT", body: #"{"categories":{"background_sync":false}}"#)
        let (client, _) = makeClient(transport)

        let saved = try await client.updateAlertPreferences([.backgroundSync: false])

        XCTAssertFalse(saved.isOn(.backgroundSync))
        let body = try json(XCTUnwrap(transport.requests.first))
        XCTAssertEqual(body["categories"] as? [String: Bool], ["background_sync": false])
    }

    // MARK: - Configuration (host from the build, never in git)

    func testBaseURLComesFromTheInfoPlistHost() {
        XCTAssertEqual(PushRelayConfiguration.baseURL(infoDictionary: ["StackPushRelayHost": "relay.example.test"]),
                       URL(string: "https://relay.example.test"))
        XCTAssertEqual(PushRelayConfiguration.baseURL(infoDictionary: ["StackPushRelayHost": " relay.example.test \n"]),
                       URL(string: "https://relay.example.test"))
    }

    func testAMissingEmptyOrUnexpandedHostMeansNoRelay() {
        XCTAssertNil(PushRelayConfiguration.baseURL(infoDictionary: nil))
        XCTAssertNil(PushRelayConfiguration.baseURL(infoDictionary: [:]))
        XCTAssertNil(PushRelayConfiguration.baseURL(infoDictionary: ["StackPushRelayHost": ""]))
        XCTAssertNil(PushRelayConfiguration.baseURL(infoDictionary: ["StackPushRelayHost": "$(PUSH_RELAY_HOST)"]))
        XCTAssertNil(PushRelayConfiguration.baseURL(infoDictionary: ["StackPushRelayHost": "https://relay.example.test/x"]))
    }

    func testWithoutARelayEveryCallFailsWithoutARequest() async {
        let transport = StubCodeHostTransport()
        let store = InMemoryPushRelayIdentityStore(identity: .fixture)
        let client = PushRelayClient(baseURL: nil, transport: transport, identityStore: store, environment: .sandbox)

        XCTAssertFalse(client.isConfigured)
        do {
            _ = try await client.createAppStoreHook()
            XCTFail("Expected notConfigured")
        } catch {
            XCTAssertEqual(error as? PushRelayError, .notConfigured)
        }
        XCTAssertTrue(transport.requests.isEmpty)
        XCTAssertFalse(PushRelayError.notConfigured.isRetryable)
    }
}
