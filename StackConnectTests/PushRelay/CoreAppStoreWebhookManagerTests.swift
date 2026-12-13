import XCTest
import StackCoreRust
@testable import StackConnect

/// `CoreAppStoreWebhookManager` and `AppStoreWebhookCoreMapping`: the app's
/// webhook models to and from the core's records, event types both ways,
/// the `createdSince` date, the core's errors as `AppStoreWebhookError`, and
/// the production factory (`CoreAppStoreWebhookManagerFactory`).
@MainActor
final class CoreAppStoreWebhookManagerTests: XCTestCase {

    private var core: MockCoreWebhooks!
    private var sut: CoreAppStoreWebhookManager!

    override func setUp() {
        super.setUp()
        core = MockCoreWebhooks()
        sut = CoreAppStoreWebhookManager(core: core)
    }

    override func tearDown() {
        sut = nil
        core = nil
        super.tearDown()
    }

    // MARK: - Webhooks

    func testWebhooksMapsTheCoreRecords() async throws {
        core.webhooksResult = [
            WebhookInfo(id: "wh-1", appId: "app-1", name: "StackConnect abcd1234", url: "https://hooks.example.com/1",
                        enabled: true, eventTypes: [.appStoreVersionAppVersionStateUpdated, .buildUploadStateUpdated]),
            WebhookInfo(id: "wh-2", appId: "app-1", name: nil, url: nil, enabled: nil,
                        eventTypes: [.unknown(raw: "SOMETHING_NEW")]),
        ]

        let webhooks = try await sut.webhooks(appId: "app-1")

        XCTAssertEqual(core.fetchWebhooksAppIds, ["app-1"])
        XCTAssertEqual(webhooks, [
            AppStoreWebhook(id: "wh-1", name: "StackConnect abcd1234", url: "https://hooks.example.com/1", isEnabled: true,
                            eventTypes: ["APP_STORE_VERSION_APP_VERSION_STATE_UPDATED", "BUILD_UPLOAD_STATE_UPDATED"]),
            AppStoreWebhook(id: "wh-2", name: "", url: "", isEnabled: false, eventTypes: ["SOMETHING_NEW"]),
        ])
    }

    func testCreateSendsTheDraftForTheApp() async throws {
        core.webhookResult = WebhookInfo(id: "wh-9", appId: "app-1", name: "StackConnect abcd1234", url: "https://hooks.example.com/9",
                                         enabled: true, eventTypes: [.buildUploadStateUpdated])
        let draft = AppStoreWebhookDraft(name: "StackConnect abcd1234", url: "https://hooks.example.com/9", secret: "s3cret",
                                         eventTypes: ["BUILD_UPLOAD_STATE_UPDATED"], isEnabled: true)

        let created = try await sut.createWebhook(appId: "app-1", draft: draft)

        XCTAssertEqual(core.created, [
            WebhookCreate(appId: "app-1", name: "StackConnect abcd1234", url: "https://hooks.example.com/9", secret: "s3cret",
                          eventTypes: [.buildUploadStateUpdated], enabled: true),
        ])
        XCTAssertEqual(created.id, "wh-9")
        XCTAssertEqual(created.eventTypes, ["BUILD_UPLOAD_STATE_UPDATED"])
    }

    func testUpdateSendsOnlyTheSetAttributes() async throws {
        core.webhookResult = WebhookInfo(id: "wh-1", appId: nil, name: "n", url: "https://hooks.example.com/1", enabled: false,
                                         eventTypes: [.appStoreVersionAppVersionStateUpdated])

        let updated = try await sut.updateWebhook(id: "wh-1", changes: AppStoreWebhookChanges(eventTypes: ["APP_STORE_VERSION_APP_VERSION_STATE_UPDATED"]))

        XCTAssertEqual(core.updates.count, 1)
        XCTAssertEqual(core.updates.first?.id, "wh-1")
        XCTAssertEqual(core.updates.first?.update,
                       WebhookUpdate(name: nil, url: nil, secret: nil, eventTypes: [.appStoreVersionAppVersionStateUpdated], enabled: nil))
        XCTAssertFalse(updated.isEnabled)
    }

    // MARK: - Server notification URLs

    func testServerNotificationURLsMapTheCoreRecordBlankAsNil() async throws {
        core.serverNotificationResult = AppServerNotificationUrls(productionUrl: "https://own.example.com/asn", productionVersion: "V2",
                                                                  sandboxUrl: "  ", sandboxVersion: nil)

        let urls = try await sut.serverNotificationURLs(appId: "app-1")

        XCTAssertEqual(core.fetchServerNotificationAppIds, ["app-1"])
        XCTAssertEqual(urls, AppStoreServerNotificationURLs(productionUrl: "https://own.example.com/asn", productionVersion: "V2"))
        XCTAssertFalse(urls.areBothURLsEmpty)
        XCTAssertTrue(AppStoreServerNotificationURLs(productionUrl: " ", sandboxUrl: nil).areBothURLsEmpty)
    }

    func testUpdateServerNotificationURLsSendsKeepSetAndClear() async throws {
        core.serverNotificationResult = AppServerNotificationUrls(productionUrl: nil, productionVersion: nil,
                                                                  sandboxUrl: "https://hooks.example.com/r", sandboxVersion: "V2")
        var changes = AppStoreServerNotificationURLChanges()
        changes.productionUrl = .clear
        changes.productionVersion = .clear
        changes.sandboxUrl = .set("https://hooks.example.com/r")

        let urls = try await sut.updateServerNotificationURLs(appId: "app-1", changes: changes)

        XCTAssertEqual(core.serverNotificationUpdates.count, 1)
        XCTAssertEqual(core.serverNotificationUpdates.first?.appId, "app-1")
        XCTAssertEqual(core.serverNotificationUpdates.first?.update,
                       AppServerNotificationUrlsUpdate(productionUrl: .clear, productionVersion: .clear,
                                                       sandboxUrl: .set(value: "https://hooks.example.com/r"), sandboxVersion: .keep))
        XCTAssertEqual(urls.sandboxUrl, "https://hooks.example.com/r")
        XCTAssertNil(urls.productionUrl)
    }

    func testServerNotificationErrorsMapLikeTheWebhooks() async {
        core.error = .Webhook(reason: .forbidden, status: 403, message: "forbidden")

        do {
            _ = try await sut.serverNotificationURLs(appId: "app-1")
            XCTFail("Expected forbidden")
        } catch {
            XCTAssertEqual(error as? AppStoreWebhookError, .forbidden)
            XCTAssertEqual(AppStorePushError.from(error), .missingRole)
        }
    }

    func testAnEmptyChangeListIsEmpty() {
        XCTAssertTrue(AppStoreServerNotificationURLChanges().isEmpty)
        XCTAssertFalse(AppStoreServerNotificationURLChanges(sandboxVersion: .clear).isEmpty)
    }

    func testUpdateMapsEveryAttribute() {
        let update = AppStoreWebhookCoreMapping.update(
            AppStoreWebhookChanges(name: "n", url: "https://u.example.com", secret: "k", eventTypes: [], isEnabled: true)
        )

        XCTAssertEqual(update, WebhookUpdate(name: "n", url: "https://u.example.com", secret: "k", eventTypes: [], enabled: true))
    }

    func testDeletePingAndResendForwardTheIds() async throws {
        try await sut.deleteWebhook(id: "wh-1")
        try await sut.ping(webhookId: "wh-2")
        try await sut.resendDelivery(id: "del-3")

        XCTAssertEqual(core.deletedIds, ["wh-1"])
        XCTAssertEqual(core.pingedIds, ["wh-2"])
        XCTAssertEqual(core.redeliveredIds, ["del-3"])
    }

    // MARK: - Deliveries

    func testDeliveriesSendTheISODateAndTheLimit() async throws {
        core.deliveriesResult = [
            WebhookDeliveryInfo(id: "del-1", createdDate: "2026-12-10T08:00:00.123-08:00", sentDate: "2026-12-10T08:00:01-08:00",
                                deliveryState: .failed, errorMessage: "Timed out", redelivery: false, requestUrl: "https://hooks.example.com/1",
                                responseStatusCode: 504, responseBody: "gateway"),
        ]

        let deliveries = try await sut.deliveries(webhookId: "wh-1", since: Date(timeIntervalSince1970: 1_800_000_000))

        XCTAssertEqual(core.deliveryQueries.count, 1)
        XCTAssertEqual(core.deliveryQueries.first?.webhookId, "wh-1")
        XCTAssertEqual(core.deliveryQueries.first?.createdSince, "2027-01-15T08:00:00+00:00")
        XCTAssertEqual(core.deliveryQueries.first?.limit, CoreAppStoreWebhookManager.deliveriesLimit)
        let delivery = try XCTUnwrap(deliveries.first)
        XCTAssertEqual(deliveries.count, 1)
        XCTAssertEqual(delivery.id, "del-1")
        XCTAssertEqual(delivery.state, .failed)
        XCTAssertEqual(try XCTUnwrap(delivery.createdDate).timeIntervalSince1970, 1_796_918_400.123, accuracy: 0.0005)
        XCTAssertEqual(delivery.sentDate, Date(timeIntervalSince1970: 1_796_918_401))
        XCTAssertEqual(delivery.errorMessage, "Timed out")
        XCTAssertFalse(delivery.isRedelivery)
        XCTAssertEqual(delivery.httpStatusCode, 504)
    }

    func testDeliveryWithoutOptionalFields() {
        let delivery = AppStoreWebhookCoreMapping.delivery(
            WebhookDeliveryInfo(id: "del-2", createdDate: nil, sentDate: "", deliveryState: nil, errorMessage: nil,
                                redelivery: nil, requestUrl: nil, responseStatusCode: nil, responseBody: nil)
        )

        XCTAssertEqual(delivery, AppStoreWebhookDelivery(id: "del-2", state: .pending))
    }

    func testDeliveryStates() {
        XCTAssertEqual(AppStoreWebhookCoreMapping.deliveryState(.succeeded), .succeeded)
        XCTAssertEqual(AppStoreWebhookCoreMapping.deliveryState(.failed), .failed)
        XCTAssertEqual(AppStoreWebhookCoreMapping.deliveryState(.pending), .pending)
        // Unknown or missing: never resent as a failure.
        XCTAssertEqual(AppStoreWebhookCoreMapping.deliveryState(.unknown(raw: "RETRYING")), .pending)
        XCTAssertEqual(AppStoreWebhookCoreMapping.deliveryState(nil), .pending)
    }

    func testRedeliveryFlag() {
        let delivery = AppStoreWebhookCoreMapping.delivery(
            WebhookDeliveryInfo(id: "d", createdDate: nil, sentDate: nil, deliveryState: .succeeded, errorMessage: nil,
                                redelivery: true, requestUrl: nil, responseStatusCode: 200, responseBody: nil)
        )

        XCTAssertTrue(delivery.isRedelivery)
        XCTAssertEqual(delivery.httpStatusCode, 200)
    }

    // MARK: - Dates

    func testCreatedSinceIsUTCWithANumericOffset() {
        XCTAssertEqual(AppStoreWebhookCoreMapping.createdSince(Date(timeIntervalSince1970: 0)), "1970-01-01T00:00:00+00:00")
        // Sub-second precision is dropped (the filter is inclusive).
        XCTAssertEqual(AppStoreWebhookCoreMapping.createdSince(Date(timeIntervalSince1970: 1_800_000_000.9)), "2027-01-15T08:00:00+00:00")
    }

    func testAppStoreConnectDatesParseWithAndWithoutFractions() throws {
        XCTAssertEqual(AppStoreWebhookCoreMapping.date("2026-12-10T08:00:00-08:00"), Date(timeIntervalSince1970: 1_796_918_400))
        XCTAssertEqual(AppStoreWebhookCoreMapping.date("2026-12-10T16:00:00Z"), Date(timeIntervalSince1970: 1_796_918_400))
        XCTAssertEqual(try XCTUnwrap(AppStoreWebhookCoreMapping.date("2026-12-10T08:00:00.500-08:00")).timeIntervalSince1970,
                       1_796_918_400.5, accuracy: 0.0005)
        XCTAssertNil(AppStoreWebhookCoreMapping.date("yesterday"))
        XCTAssertNil(AppStoreWebhookCoreMapping.date(nil))
    }

    // MARK: - Event types

    func testEveryAppEventTypeIsKnownToTheCoreBothWays() {
        let expected: [AppStoreWebhookEventType: WebhookEventType] = [
            .appVersionStateUpdated: .appStoreVersionAppVersionStateUpdated,
            .buildUploadStateUpdated: .buildUploadStateUpdated,
            .externalBuildStateUpdated: .buildBetaDetailExternalBuildStateUpdated,
            .feedbackScreenshotCreated: .betaFeedbackScreenshotSubmissionCreated,
            .feedbackCrashCreated: .betaFeedbackCrashSubmissionCreated,
        ]
        XCTAssertEqual(Set(expected.keys), Set(AppStoreWebhookEventType.allCases))
        for (appType, coreType) in expected {
            XCTAssertEqual(AppStoreWebhookCoreMapping.eventType(raw: appType.rawValue), coreType, appType.rawValue)
            XCTAssertEqual(AppStoreWebhookCoreMapping.rawEventType(coreType), appType.rawValue)
        }
    }

    func testAnUnknownEventTypeRoundTripsVerbatim() {
        let core = AppStoreWebhookCoreMapping.eventType(raw: "SOMETHING_NEW")

        XCTAssertEqual(core, .unknown(raw: "SOMETHING_NEW"))
        XCTAssertEqual(AppStoreWebhookCoreMapping.rawEventType(core), "SOMETHING_NEW")
    }

    // MARK: - Errors

    func testWebhookReasonsMapToTheAppsErrors() {
        let cases: [(WebhookErrorReason, UInt16, AppStoreWebhookError)] = [
            (.tooManyWebhooks, 409, .tooManyWebhooks),
            (.invalidAttribute, 409, .invalidAttribute(nil)),
            (.forbidden, 403, .forbidden),
            (.unauthorized, 401, .unauthorized),
            (.notFound, 404, .notFound),
            (.rateLimited, 429, .rateLimited),
            (.serverError, 503, .server(statusCode: 503)),
        ]
        for (reason, status, expected) in cases {
            XCTAssertEqual(AppStoreWebhookCoreMapping.error(.Webhook(reason: reason, status: status, message: "detail")), expected, "\(reason)")
        }
    }

    func testAnInvalidAttributeKeepsApplesPointerFromARawBody() {
        let body = #"{"errors":[{"status":"409","code":"ENTITY_ERROR.ATTRIBUTE.INVALID","source":{"pointer":"/data/attributes/url"}}]}"#

        XCTAssertEqual(AppStoreWebhookCoreMapping.error(.Webhook(reason: .invalidAttribute, status: 409, message: body)),
                       .invalidAttribute("/data/attributes/url"))
    }

    func testOtherCoreErrors() {
        let cases: [(StackError, AppStoreWebhookError)] = [
            (.Http(status: 400, message: "bad filter"), .invalidAttribute(nil)),
            (.Http(status: 401, message: "m"), .unauthorized),
            (.Http(status: 403, message: "m"), .forbidden),
            (.Http(status: 404, message: "m"), .notFound),
            (.Http(status: 409, message: "m"), .invalidAttribute(nil)),
            (.Http(status: 429, message: "m"), .rateLimited),
            (.Http(status: 502, message: "m"), .server(statusCode: 502)),
            (.Network(message: "m"), .network),
            (.InvalidCredentials(message: "m"), .unauthorized),
            (.Auth(message: "m"), .unauthorized),
            (.SessionExpired(message: "m"), .unauthorized),
            (.PendingAgreements(message: "m"), .forbidden),
            (.Decode(message: "m"), .server(statusCode: 0)),
            (.Unsupported(message: "m"), .invalidAttribute(nil)),
        ]
        for (error, expected) in cases {
            XCTAssertEqual(AppStoreWebhookCoreMapping.error(error), expected, "\(error)")
        }
    }

    func testACoreFailureSurfacesAsAnAppStoreWebhookError() async {
        core.error = .Webhook(reason: .tooManyWebhooks, status: 409, message: "STATE_ERROR.TOO_MANY_WEBHOOKS")
        let draft = AppStoreWebhookDraft(name: "n", url: "https://hooks.example.com", secret: "s", eventTypes: [], isEnabled: true)

        do {
            _ = try await sut.createWebhook(appId: "app-1", draft: draft)
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(error as? AppStoreWebhookError, .tooManyWebhooks)
            XCTAssertEqual(AppStorePushError.from(error), .tooManyWebhooks)
        }
    }

    func testAServerErrorIsReadBackByTheRegistrar() async {
        core.error = .Webhook(reason: .serverError, status: 500, message: "")

        do {
            try await sut.deleteWebhook(id: "wh-1")
            XCTFail("Expected an error")
        } catch {
            let mapped = error as? AppStoreWebhookError
            XCTAssertEqual(mapped, .server(statusCode: 500))
            XCTAssertEqual(mapped?.isServerError, true)
        }
    }

    func testANonCoreErrorPassesThrough() async {
        core.otherError = CancellationError()

        do {
            _ = try await sut.webhooks(appId: "app-1")
            XCTFail("Expected an error")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    // MARK: - Factory

    func testFactoryIgnoresOtherProviders() {
        let keychain = MockKeyStorable()
        keychain.setObject(Self.credentials, forKey: "credentials.acc-1")
        let factory = CoreAppStoreWebhookManagerFactory(coreProviders: StubCoreProviders(provider: WebhooksProvider()))

        XCTAssertNil(factory.makeManager(for: AccountModel(id: "acc-1", name: "Play", providerType: .googlePlay), keychain: keychain))
    }

    func testFactoryNeedsTheStoredKey() {
        let factory = CoreAppStoreWebhookManagerFactory(coreProviders: StubCoreProviders(provider: WebhooksProvider()))

        XCTAssertNil(factory.makeManager(for: Self.account, keychain: MockKeyStorable()))
    }

    func testFactoryIsNilWithoutTheCapability() {
        let keychain = MockKeyStorable()
        keychain.setObject(Self.credentials, forKey: "credentials.acc-1")
        let factory = CoreAppStoreWebhookManagerFactory(coreProviders: StubCoreProviders(provider: FakeCoreProvider(kind: .appStoreConnect)))

        XCTAssertNil(factory.makeManager(for: Self.account, keychain: keychain))
    }

    func testFactoryIsNilWhenTheCoreCantConnect() {
        let keychain = MockKeyStorable()
        keychain.setObject(Self.credentials, forKey: "credentials.acc-1")
        let factory = CoreAppStoreWebhookManagerFactory(coreProviders: StubCoreProviders(error: .InvalidCredentials(message: "bad key")))

        XCTAssertNil(factory.makeManager(for: Self.account, keychain: keychain))
    }

    func testFactoryBuildsAManagerOverTheCapability() async throws {
        let keychain = MockKeyStorable()
        keychain.setObject(Self.credentials, forKey: "credentials.acc-1")
        let factory = CoreAppStoreWebhookManagerFactory(coreProviders: StubCoreProviders(provider: WebhooksProvider()))

        let manager = try XCTUnwrap(factory.makeManager(for: Self.account, keychain: keychain))
        let webhooks = try await manager.webhooks(appId: "app-1")

        XCTAssertEqual(webhooks.map(\.id), ["wh-stub"])
    }

    // MARK: - Fixtures

    private static let account = AccountModel(id: "acc-1", name: "Team", providerType: .apple)
    private static let credentials = AppleCredentials(issuerID: "issuer", privateKeyID: "KEYID12345", privateKey: "-----BEGIN PRIVATE KEY-----\nfake\n-----END PRIVATE KEY-----")
}

// MARK: - Doubles

/// The core's `Webhooks` capability, recording every call.
private final class MockCoreWebhooks: WebhooksProtocol, @unchecked Sendable {

    var webhooksResult: [WebhookInfo] = []
    var webhookResult = WebhookInfo(id: "wh", appId: nil, name: nil, url: nil, enabled: nil, eventTypes: [])
    var deliveriesResult: [WebhookDeliveryInfo] = []
    /// Thrown by every call when set.
    var error: StackError?
    var otherError: Error?

    private(set) var fetchWebhooksAppIds: [String] = []
    private(set) var created: [WebhookCreate] = []
    private(set) var updates: [(id: String, update: WebhookUpdate)] = []
    private(set) var deletedIds: [String] = []
    private(set) var pingedIds: [String] = []
    private(set) var redeliveredIds: [String] = []
    private(set) var deliveryQueries: [(webhookId: String, createdSince: String, limit: UInt32)] = []

    private func failIfNeeded() throws {
        if let error { throw error }
        if let otherError { throw otherError }
    }

    func createWebhook(create: WebhookCreate) async throws -> WebhookInfo {
        try failIfNeeded()
        created.append(create)
        return webhookResult
    }

    func deleteWebhook(webhookId: String) async throws {
        try failIfNeeded()
        deletedIds.append(webhookId)
    }

    func fetchBuildUpload(buildUploadId: String) async throws -> BuildUploadInfo {
        try failIfNeeded()
        return BuildUploadInfo(id: buildUploadId, versionString: nil, buildNumber: nil, state: nil, platform: nil, createdDate: nil, uploadedDate: nil)
    }

    func fetchWebhook(webhookId: String) async throws -> WebhookInfo {
        try failIfNeeded()
        return webhookResult
    }

    func fetchWebhookDeliveries(webhookId: String, createdSince: String, limit: UInt32) async throws -> [WebhookDeliveryInfo] {
        try failIfNeeded()
        deliveryQueries.append((webhookId, createdSince, limit))
        return deliveriesResult
    }

    func fetchWebhooks(appId: String) async throws -> [WebhookInfo] {
        try failIfNeeded()
        fetchWebhooksAppIds.append(appId)
        return webhooksResult
    }

    func pingWebhook(webhookId: String) async throws -> String {
        try failIfNeeded()
        pingedIds.append(webhookId)
        return "ping-1"
    }

    func redeliverWebhookDelivery(deliveryId: String) async throws -> WebhookDeliveryInfo {
        try failIfNeeded()
        redeliveredIds.append(deliveryId)
        return WebhookDeliveryInfo(id: "del-new", createdDate: nil, sentDate: nil, deliveryState: .pending, errorMessage: nil,
                                   redelivery: true, requestUrl: nil, responseStatusCode: nil, responseBody: nil)
    }

    func updateWebhook(webhookId: String, update: WebhookUpdate) async throws -> WebhookInfo {
        try failIfNeeded()
        updates.append((webhookId, update))
        return webhookResult
    }

    var serverNotificationResult = AppServerNotificationUrls(productionUrl: nil, productionVersion: nil, sandboxUrl: nil, sandboxVersion: nil)
    private(set) var fetchServerNotificationAppIds: [String] = []
    private(set) var serverNotificationUpdates: [(appId: String, update: AppServerNotificationUrlsUpdate)] = []

    func fetchServerNotificationUrls(appId: String) async throws -> AppServerNotificationUrls {
        try failIfNeeded()
        fetchServerNotificationAppIds.append(appId)
        return serverNotificationResult
    }

    func updateServerNotificationUrls(appId: String, update: AppServerNotificationUrlsUpdate) async throws -> AppServerNotificationUrls {
        try failIfNeeded()
        serverNotificationUpdates.append((appId, update))
        return serverNotificationResult
    }
}

/// The core's `Webhooks` handle, in memory (only the listing is used).
private final class StubWebhooksHandle: Webhooks, @unchecked Sendable {

    init() {
        super.init(noHandle: .init())
    }

    required init(unsafeFromHandle handle: UInt64) {
        fatalError("Never lifted from the FFI")
    }

    override func fetchWebhooks(appId: String) async throws -> [WebhookInfo] {
        [WebhookInfo(id: "wh-stub", appId: appId, name: "n", url: "https://hooks.example.com", enabled: true, eventTypes: [])]
    }
}

/// An App Store Connect provider offering the webhooks capability.
private final class WebhooksProvider: FakeCoreProvider, @unchecked Sendable {

    init() {
        super.init(kind: .appStoreConnect)
    }

    required init(unsafeFromHandle handle: UInt64) {
        fatalError("Never lifted from the FFI")
    }

    override func webhooks() -> Webhooks? { StubWebhooksHandle() }
}

/// Hands out `provider` for every connection, or fails with `error`.
private struct StubCoreProviders: CoreProviderMaking, @unchecked Sendable {

    var provider: StackCoreRust.Provider?
    var error: StackError?

    init(provider: StackCoreRust.Provider) {
        self.provider = provider
    }

    init(error: StackError) {
        self.error = error
    }

    private func connected() throws -> StackCoreRust.Provider {
        if let error { throw error }
        guard let provider else { throw StackError.Unsupported(message: "no provider") }
        return provider
    }

    func connect(kind: ServiceKind, accountId: String, store: CredentialStore, debugLogger: DebugLogger?) throws -> StackCoreRust.Provider {
        try connected()
    }

    func connectWithAccessToken(kind: ServiceKind, accountId: String, tokenProvider: AccessTokenProvider, debugLogger: DebugLogger?) throws -> StackCoreRust.Provider {
        try connected()
    }

    func connectWithAppleSession(accountId: String, teamId: UInt64, sessionStore: SessionStore, debugLogger: DebugLogger?) throws -> StackCoreRust.Provider {
        try connected()
    }

    func makeSyncService(provider: StackCoreRust.Provider, store: BlobStore, accountId: String) -> StackCoreRust.SyncService {
        FakeCoreSyncService(provider: provider, store: store, accountId: accountId)
    }
}
