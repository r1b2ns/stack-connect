import XCTest
@testable import StackConnect

/// `PushRelayClient`: the relay's device API (plan `push-subscription.md`,
/// Phase 2 T1), against a stub transport.
@MainActor
final class PushRelayClientTests: XCTestCase {

    private let base = URL(string: "https://relay.test")!

    private func makeClient(_ transport: StubCodeHostTransport, identity: PushRelayIdentity? = nil,
                            environment: PushRelayEnvironment = .sandbox) -> (PushRelayClient, InMemoryPushRelayIdentityStore) {
        let store = InMemoryPushRelayIdentityStore(identity: identity)
        return (PushRelayClient(baseURL: base, transport: transport, identityStore: store, environment: environment), store)
    }

    private func json(_ request: URLRequest) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
    }

    // MARK: - Registration

    func testEnsureRegisteredPostsDeviceAndStoresTheIdentity() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/devices", method: "POST", status: 201,
                     body: #"{"ownerId":"o-1","deviceId":"d-1","deviceSecret":"s3cr3t"}"#)
        let (client, store) = makeClient(transport, environment: .production)

        let identity = try await client.ensureRegistered(pushToStartToken: "abcd")

        XCTAssertEqual(identity, PushRelayIdentity(ownerId: "o-1", deviceId: "d-1", deviceSecret: "s3cr3t", environment: .production))
        XCTAssertEqual(store.identity, identity)
        XCTAssertEqual(store.lastPushToStartToken, "abcd")
        XCTAssertTrue(client.isRegistered)
        XCTAssertEqual(client.ownerId, "o-1")
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"), "Registration is unauthenticated")
        let body = try json(request)
        XCTAssertEqual(body["environment"] as? String, "production")
        XCTAssertEqual(body["pushToStartToken"] as? String, "abcd")
    }

    func testEnsureRegisteredReusesTheStoredIdentity() async throws {
        let transport = StubCodeHostTransport()
        let (client, _) = makeClient(transport, identity: .fixture)

        let identity = try await client.ensureRegistered(pushToStartToken: nil)

        XCTAssertEqual(identity, .fixture)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testAuthenticatedCallsWithoutIdentityThrowNotRegistered() async {
        let (client, _) = makeClient(StubCodeHostTransport())

        do {
            _ = try await client.deviceStatus()
            XCTFail("Expected notRegistered")
        } catch {
            XCTAssertEqual(error as? PushRelayError, .notRegistered)
        }
    }

    // MARK: - Device

    func testDeviceStatusDecodesAndSendsTheBearerSecret() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/devices/me", method: "GET",
                     body: #"{"ownerId":"owner-1","deviceId":"device-1","environment":"sandbox","canPush":false,"hasPushToStartToken":true}"#)
        let (client, _) = makeClient(transport, identity: .fixture)

        let status = try await client.deviceStatus()

        XCTAssertEqual(status, PushRelayDeviceStatus(ownerId: "owner-1", deviceId: "device-1", environment: .sandbox,
                                                     canPush: false, hasPushToStartToken: true))
        XCTAssertEqual(transport.requests.first?.value(forHTTPHeaderField: "Authorization"), "Bearer secret-abc")
    }

    func testUpdatePushToStartTokenPutsAndRemembersIt() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/devices/me", method: "PUT", body: #"{"ok":true}"#)
        let (client, store) = makeClient(transport, identity: .fixture)

        try await client.updatePushToStartToken("00ff")

        let request = try XCTUnwrap(transport.requests(to: "/v1/devices/me").first)
        XCTAssertEqual(request.httpMethod, "PUT")
        XCTAssertEqual(try json(request)["pushToStartToken"] as? String, "00ff")
        XCTAssertEqual(store.lastPushToStartToken, "00ff")
        XCTAssertEqual(client.lastPushToStartToken, "00ff")
    }

    func testClearPushToStartTokenSendsNull() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/devices/me", method: "PUT", body: #"{"ok":true}"#)
        let (client, store) = makeClient(transport, identity: .fixture)
        store.lastPushToStartToken = "00ff"

        try await client.clearPushToStartToken()

        let body = try json(XCTUnwrap(transport.requests.first))
        XCTAssertTrue(body["pushToStartToken"] is NSNull, "null clears the token on the relay")
        XCTAssertNil(store.lastPushToStartToken)
    }

    // MARK: - Alert pushes (Phase 3)

    func testEnsureRegisteredSendsTheAlertTokenWhenKnown() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/devices", method: "POST", status: 201, body: #"{"ownerId":"o-1","deviceId":"d-1","deviceSecret":"s"}"#)
        let (client, store) = makeClient(transport)

        try await client.ensureRegistered(pushToStartToken: nil, alertToken: "beef")

        XCTAssertEqual(try json(XCTUnwrap(transport.requests.first))["alertToken"] as? String, "beef")
        XCTAssertEqual(store.lastAlertToken, "beef")
    }

    func testEnsureRegisteredWithoutAlertTokenLeavesItOut() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/devices", method: "POST", status: 201, body: #"{"ownerId":"o-1","deviceId":"d-1","deviceSecret":"s"}"#)
        let (client, store) = makeClient(transport)

        try await client.ensureRegistered(pushToStartToken: nil)

        XCTAssertNil(try json(XCTUnwrap(transport.requests.first))["alertToken"])
        XCTAssertNil(store.lastAlertToken)
    }

    func testUpdateAlertTokenPutsAndRemembersIt() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/devices/me", method: "PUT", body: #"{"ok":true}"#)
        let (client, store) = makeClient(transport, identity: .fixture)

        try await client.updateAlertToken("a1b2")

        let request = try XCTUnwrap(transport.requests(to: "/v1/devices/me").first)
        XCTAssertEqual(request.httpMethod, "PUT")
        XCTAssertEqual(try json(request)["alertToken"] as? String, "a1b2")
        XCTAssertEqual(store.lastAlertToken, "a1b2")
        XCTAssertEqual(client.lastAlertToken, "a1b2")
    }

    func testClearAlertTokenSendsNull() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/devices/me", method: "PUT", body: #"{"ok":true}"#)
        let (client, store) = makeClient(transport, identity: .fixture)
        store.lastAlertToken = "a1b2"

        try await client.updateAlertToken(nil)

        let body = try json(XCTUnwrap(transport.requests.first))
        XCTAssertTrue(body["alertToken"] is NSNull, "null clears the token on the relay")
        XCTAssertNil(store.lastAlertToken)
    }

    func testDeviceStatusReadsHasAlertTokenAndDefaultsToFalse() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/devices/me", method: "GET",
                     body: #"{"ownerId":"o","deviceId":"d","environment":"sandbox","canPush":true,"hasPushToStartToken":false,"hasAlertToken":true}"#)
        let (client, _) = makeClient(transport, identity: .fixture)
        let status = try await client.deviceStatus()
        XCTAssertTrue(status.hasAlertToken)

        let older = StubCodeHostTransport()
        older.on("/v1/devices/me", method: "GET",
                 body: #"{"ownerId":"o","deviceId":"d","environment":"sandbox","canPush":true,"hasPushToStartToken":false}"#)
        let (olderClient, _) = makeClient(older, identity: .fixture)
        let olderStatus = try await olderClient.deviceStatus()
        XCTAssertFalse(olderStatus.hasAlertToken)
    }

    func testAlertPreferencesReadAndUpdateIgnoringUnknownCategories() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/alert-prefs", method: "GET", body: #"{"categories":{"review_requested":true,"pr_merged":false,"future_kind":true}}"#)
        transport.on("/v1/alert-prefs", method: "PUT", body: #"{"categories":{"review_requested":true,"pr_merged":true}}"#)
        let (client, _) = makeClient(transport, identity: .fixture)

        let read = try await client.alertPreferences()
        XCTAssertEqual(read.categories, [.reviewRequested: true, .prMerged: false])
        XCTAssertTrue(read.isOn(.release), "A category the relay leaves out is on")

        let updated = try await client.updateAlertPreferences([.prMerged: true])

        XCTAssertEqual(updated.categories, [.reviewRequested: true, .prMerged: true])
        let put = try XCTUnwrap(transport.requests.first { $0.httpMethod == "PUT" })
        XCTAssertEqual(try json(put)["categories"] as? [String: Bool], ["pr_merged": true], "Only the change is sent")
        XCTAssertEqual(put.value(forHTTPHeaderField: "Authorization"), "Bearer secret-abc")
    }

    func testDeleteDeviceForgetsTheIdentityEvenWhenAlreadyGone() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/devices/me", method: "DELETE", status: 401, body: #"{"error":"unauthorized"}"#)
        let (client, store) = makeClient(transport, identity: .fixture)

        try await client.deleteDevice()

        XCTAssertNil(store.identity)
        XCTAssertFalse(client.isRegistered)
    }

    // MARK: - Activities

    func testRegisterActivityTokenPostsRunKeyAndToken() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/activity-tokens", method: "POST", body: #"{"ok":true,"updated":false}"#)
        let (client, _) = makeClient(transport, identity: .fixture)

        try await client.registerActivityToken(runKey: "acc|github:octo/hello|42", token: "beef")

        let body = try json(XCTUnwrap(transport.requests.first))
        XCTAssertEqual(body["runKey"] as? String, "acc|github:octo/hello|42")
        XCTAssertEqual(body["token"] as? String, "beef")
    }

    // MARK: - Hooks

    func testCreateHookSendsTheRequestAndTellsNewFromRepeat() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/hooks", method: "POST", status: 201,
                     body: #"{"hookId":"h-1","url":"https://relay.test/ci/github/h-1","secret":"whsec"}"#)
        let (client, _) = makeClient(transport, identity: .fixture)
        let request = PushRelayHookRequest(host: "github", accountId: "acc", repositoryId: "github:octo/hello",
                                           repositoryName: "octo/hello", scope: .mine, actorLogins: ["octocat"])

        let hook = try await client.createHook(request)

        XCTAssertEqual(hook.hookId, "h-1")
        XCTAssertEqual(hook.url, "https://relay.test/ci/github/h-1")
        XCTAssertEqual(hook.secret, "whsec")
        XCTAssertTrue(hook.isNew)
        let body = try json(XCTUnwrap(transport.requests.first))
        XCTAssertEqual(body["host"] as? String, "github")
        XCTAssertEqual(body["accountId"] as? String, "acc")
        XCTAssertEqual(body["repositoryId"] as? String, "github:octo/hello")
        XCTAssertEqual(body["repositoryName"] as? String, "octo/hello")
        XCTAssertEqual(body["scope"] as? String, "mine")
        XCTAssertEqual(body["actorLogins"] as? [String], ["octocat"])
    }

    func testCreateHookRepeatIsNotNew() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/hooks", method: "POST", status: 200,
                     body: #"{"hookId":"h-1","url":"https://relay.test/ci/github/h-1","secret":"whsec"}"#)
        let (client, _) = makeClient(transport, identity: .fixture)

        let hook = try await client.createHook(PushRelayHookRequest(host: "github", accountId: "a", repositoryId: "r",
                                                                    repositoryName: "o/r", scope: .all, actorLogins: []))

        XCTAssertFalse(hook.isNew)
    }

    func testHooksListAndDelete() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/hooks", method: "GET",
                     body: #"[{"hookId":"h-1","host":"github","repositoryId":"github:o/r","repositoryName":"o/r","scope":"all","url":"https://relay.test/ci/github/h-1"}]"#)
        transport.on("/v1/hooks/h-1", method: "DELETE", body: #"{"ok":true}"#)
        let (client, _) = makeClient(transport, identity: .fixture)

        let hooks = try await client.hooks()
        try await client.deleteHook(id: "h-1")

        XCTAssertEqual(hooks, [PushRelayHookSummary(hookId: "h-1", host: "github", repositoryId: "github:o/r",
                                                    repositoryName: "o/r", scope: .all, url: "https://relay.test/ci/github/h-1")])
        XCTAssertEqual(transport.requests(to: "/v1/hooks/h-1").first?.httpMethod, "DELETE")
    }

    // MARK: - Azure DevOps project hooks

    func testCreateAzureProjectHookPostsTheProjectAndTellsNewFromRepeat() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/azure-project-hooks", method: "POST", status: 201,
                     body: #"{"hookId":"ph-1","url":"https://relay.test/ci/azure-project/ph-1","secret":"psec"}"#)
        let (client, _) = makeClient(transport, identity: .fixture)

        let hook = try await client.createAzureProjectHook(externalProjectId: "PROJECT-GUID")

        XCTAssertEqual(hook, PushRelayAzureProjectHook(hookId: "ph-1", url: "https://relay.test/ci/azure-project/ph-1", secret: "psec", isNew: true))
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/v1/azure-project-hooks")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer secret-abc")
        let body = try json(request)
        XCTAssertEqual(body as NSDictionary, ["externalProjectId": "PROJECT-GUID"] as NSDictionary)
    }

    func testCreateAzureProjectHookRepeatIsNotNew() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/azure-project-hooks", method: "POST", status: 200,
                     body: #"{"hookId":"ph-1","url":"https://relay.test/ci/azure-project/ph-1","secret":"psec"}"#)
        let (client, _) = makeClient(transport, identity: .fixture)

        let hook = try await client.createAzureProjectHook(externalProjectId: "PROJECT-GUID")

        XCTAssertFalse(hook.isNew)
        XCTAssertEqual(hook.secret, "psec", "The same secret on a repeat")
    }

    func testAzureProjectHooksListAndDelete() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/v1/azure-project-hooks", method: "GET",
                     body: #"[{"hookId":"ph-1","url":"https://relay.test/ci/azure-project/ph-1","externalProjectId":"PROJECT-GUID"}]"#)
        transport.on("/v1/azure-project-hooks/ph-1", method: "DELETE", body: #"{"ok":true}"#)
        let (client, _) = makeClient(transport, identity: .fixture)

        let hooks = try await client.azureProjectHooks()
        try await client.deleteAzureProjectHook(id: "ph-1")

        XCTAssertEqual(hooks, [PushRelayAzureProjectHookSummary(hookId: "ph-1", url: "https://relay.test/ci/azure-project/ph-1",
                                                                externalProjectId: "PROJECT-GUID")])
        XCTAssertEqual(transport.requests(to: "/v1/azure-project-hooks/ph-1").first?.httpMethod, "DELETE")
    }

    func testAnOlderRelayWithoutProjectHooksAnswersNotFound() async {
        let transport = StubCodeHostTransport()
        transport.on("/v1/azure-project-hooks", status: 404, body: #"{"error":"not_found"}"#)
        let (client, _) = makeClient(transport, identity: .fixture)

        do {
            _ = try await client.createAzureProjectHook(externalProjectId: "PROJECT-GUID")
            XCTFail("Expected notFound")
        } catch {
            XCTAssertEqual(error as? PushRelayError, .notFound)
        }
    }

    func testTheFakeRelayKeepsOneProjectHookPerProject() async throws {
        let fake = FakePushRelayClient()
        _ = try await fake.ensureRegistered(pushToStartToken: nil)

        let first = try await fake.createAzureProjectHook(externalProjectId: "PROJECT-GUID")
        let again = try await fake.createAzureProjectHook(externalProjectId: "project-guid")
        let listed = try await fake.azureProjectHooks()
        try await fake.deleteAzureProjectHook(id: first.hookId)
        let afterDelete = try await fake.azureProjectHooks()

        XCTAssertTrue(first.isNew)
        XCTAssertFalse(again.isNew)
        XCTAssertEqual(again.url, first.url)
        XCTAssertEqual(listed.count, 1)
        XCTAssertTrue(afterDelete.isEmpty)
    }

    // MARK: - Errors

    /// 401 registers the device again first (`PushRelayReRegistrationTests`).
    func testStatusCodesMapToRelayErrors() async {
        let cases: [(Int, PushRelayError)] = [
            (404, .notFound), (429, .rateLimited), (501, .notSupported),
            (400, .rejected(statusCode: 400)), (500, .server(statusCode: 500)), (503, .server(statusCode: 503))
        ]
        for (status, expected) in cases {
            let transport = StubCodeHostTransport()
            transport.on("/v1/hooks", method: "GET", status: status, body: #"{"error":"x"}"#)
            let (client, _) = makeClient(transport, identity: .fixture)
            do {
                _ = try await client.hooks()
                XCTFail("Expected \(expected) for \(status)")
            } catch {
                XCTAssertEqual(error as? PushRelayError, expected, "status \(status)")
            }
        }
    }

    func testOfflineTransportIsOffline() async {
        let offline = PushRelayClient(baseURL: base, transport: FailingRelayTransport(error: URLError(.notConnectedToInternet)),
                                      identityStore: InMemoryPushRelayIdentityStore(identity: .fixture))
        do {
            _ = try await offline.hooks()
            XCTFail("Expected offline")
        } catch {
            XCTAssertEqual(error as? PushRelayError, .offline)
            XCTAssertTrue(PushRelayError.offline.isRetryable)
        }
    }

    // MARK: - Formatting

    func testPushTokenHexIsLowercaseTwoDigitsPerByte() {
        XCTAssertEqual(Data([0x00, 0x0f, 0xab, 0xff]).pushTokenHex, "000fabff")
        XCTAssertEqual(Data().pushTokenHex, "")
    }

    func testLogPrefixNeverShowsTheWholeToken() {
        XCTAssertEqual("0123456789abcdef".logPrefix, "01234567…")
    }

    func testLogPathDropsIdentifiers() {
        XCTAssertEqual(PushRelayClient.logPath("/v1/hooks/123e4567"), "/v1/hooks")
        XCTAssertEqual(PushRelayClient.logPath("/v1/devices/me"), "/v1/devices")
    }

    func testEnvironmentIsSandboxInDebugBuilds() {
        #if DEBUG
        XCTAssertEqual(PushRelayEnvironment.current, .sandbox)
        #else
        XCTAssertEqual(PushRelayEnvironment.current, .production)
        #endif
    }
}

/// A relay transport failing every request with `error`.
struct FailingRelayTransport: PushRelayTransport {
    let error: Error

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        throw error
    }
}
