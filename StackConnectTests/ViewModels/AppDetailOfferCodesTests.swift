import XCTest
import StackProtocols
import StackCoreRust
@testable import StackConnect

/// App Detail's Offer Codes row: `offerCodes` capability + at least one
/// subscription. Remembered per account and app, shown from that answer at
/// once, refreshed by a check that runs apart from the sync.
@MainActor
final class AppDetailOfferCodesTests: XCTestCase {

    private var connection: MockAppleOfferCodesConnection!
    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private let account = AccountModel(name: "Apple", providerType: .apple)
    private let credentials = AppleCredentials(issuerID: "issuer", privateKeyID: "kid", privateKey: "key")
    private var recordId: String { OfferCodesAvailabilityRecord.storageId(accountId: account.id, appId: "app-1") }

    override func setUp() async throws {
        try await super.setUp()
        connection = MockAppleOfferCodesConnection()
        connection.groups = [OfferCodeSubscriptionGroupModel(id: "g", name: "Premium", subscriptions: [.stub(id: "monthly")])]
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
    }

    override func tearDown() async throws {
        connection = nil
        storage = nil
        keychain = nil
        try await super.tearDown()
    }

    private func makeSUT(versions: GatedAppStoreVersions? = nil) -> AppDetailViewModel {
        let connection = connection!
        let factory = AppDetailTestCoreProviders(versions: versions)
        return AppDetailViewModel(
            app: AppModel(id: "app-1", name: "Trail Notes", bundleId: "com.example.trail", accountId: account.id),
            account: account,
            storage: storage,
            keychain: keychain,
            analytics: MockAnalyticsTracker(),
            offerCodesConnectionFactory: { _ in connection },
            appConnectionFactory: { credentials in
                AppleAccountConnection(
                    credentials: credentials,
                    connectivity: MockConnectivityProviding(online: true),
                    coreProviders: factory
                )
            }
        )
    }

    private func storeCredentials() {
        keychain.setObject(credentials, forKey: "credentials.\(account.id)")
    }

    private func storeAnswer(_ value: Bool) async throws {
        try await storage.save(
            OfferCodesAvailabilityRecord(accountId: account.id, appId: "app-1", hasSubscriptions: value, checkedAt: Date()),
            id: recordId
        )
    }

    private func storedAnswer() async throws -> Bool? {
        try await storage.fetch(OfferCodesAvailabilityRecord.self, id: recordId)?.hasSubscriptions
    }

    // MARK: - The check

    func testShownWithTheCapabilityAndSubscriptions() async {
        let shown = await makeSUT().offerCodesAvailability(credentials: credentials)
        XCTAssertEqual(shown, true)
        XCTAssertEqual(connection.groupRequests, ["app-1"])
    }

    func testHiddenWithoutTheCapability() async {
        connection.supports = false
        let shown = await makeSUT().offerCodesAvailability(credentials: credentials)
        XCTAssertEqual(shown, false)
        XCTAssertTrue(connection.groupRequests.isEmpty)
    }

    func testHiddenWithoutSubscriptions() async {
        connection.groups = [OfferCodeSubscriptionGroupModel(id: "g", name: "Empty", subscriptions: [])]
        let shown = await makeSUT().offerCodesAvailability(credentials: credentials)
        XCTAssertEqual(shown, false)
    }

    func testForbiddenHides() async {
        connection.groupsError = StackError.Http(status: 403, message: "")
        let shown = await makeSUT().offerCodesAvailability(credentials: credentials)
        XCTAssertEqual(shown, false)
    }

    func testOtherFailuresAreUnknown() async {
        connection.groupsError = StackError.Network(message: "offline")
        let shown = await makeSUT().offerCodesAvailability(credentials: credentials)
        XCTAssertNil(shown)
    }

    // MARK: - Regression: independent of the sync

    /// The row appears while the versions request is still pending.
    func testRowAppearsWhileTheOtherRequestsArePending() async throws {
        storeCredentials()
        let versions = GatedAppStoreVersions()
        let sut = makeSUT(versions: versions)

        let refresh = Task { await sut.refresh() }
        await versions.gate.waitForArrivals(1)
        await sut.waitForOfferCodesCheck()

        XCTAssertTrue(sut.uiState.showsOfferCodes, "published before the versions answered")
        let stored = try await storedAnswer()
        XCTAssertEqual(stored, true)

        await versions.gate.open()
        await refresh.value
        XCTAssertTrue(sut.uiState.showsOfferCodes)
    }

    /// The versions request failing does not hide the row.
    func testVersionsFailureDoesNotHideTheRow() async {
        storeCredentials()
        let sut = makeSUT() // no App Store Versions capability: the sync throws

        await sut.refresh()
        await sut.waitForOfferCodesCheck()

        XCTAssertNotNil(sut.uiState.syncError)
        XCTAssertTrue(sut.uiState.showsOfferCodes)
    }

    /// The remembered answer shows the row before any request returns.
    func testStoredAnswerShowsTheRowBeforeAnyRequest() async throws {
        try await storeAnswer(true)
        let sut = makeSUT() // no credentials: nothing is requested

        await sut.refresh()

        XCTAssertTrue(sut.uiState.showsOfferCodes)
        XCTAssertTrue(connection.groupRequests.isEmpty)
    }

    func testFailedCheckKeepsTheStoredAnswer() async throws {
        try await storeAnswer(true)
        storeCredentials()
        connection.groupsError = StackError.Network(message: "offline")
        let sut = makeSUT()

        await sut.refresh()
        await sut.waitForOfferCodesCheck()

        XCTAssertTrue(sut.uiState.showsOfferCodes)
        let stored = try await storedAnswer()
        XCTAssertEqual(stored, true)
    }

    func testEmptyAnswerHidesAndIsRemembered() async throws {
        try await storeAnswer(true)
        storeCredentials()
        connection.groups = []
        let sut = makeSUT()

        await sut.refresh()
        await sut.waitForOfferCodesCheck()

        XCTAssertFalse(sut.uiState.showsOfferCodes)
        let stored = try await storedAnswer()
        XCTAssertEqual(stored, false)
    }

    func testForbiddenAnswerHidesAndIsRemembered() async throws {
        try await storeAnswer(true)
        storeCredentials()
        connection.groupsError = StackError.Http(status: 403, message: "")
        let sut = makeSUT()

        await sut.refresh()
        await sut.waitForOfferCodesCheck()

        XCTAssertFalse(sut.uiState.showsOfferCodes)
        let stored = try await storedAnswer()
        XCTAssertEqual(stored, false)
    }

    // MARK: - Account deletion

    func testTheStoredAnswerGoesWithItsAccount() async throws {
        try await storeAnswer(true)
        let other = AccountModel(name: "Other", providerType: .apple)
        let otherId = OfferCodesAvailabilityRecord.storageId(accountId: other.id, appId: "app-1")
        try await storage.save(
            OfferCodesAvailabilityRecord(accountId: other.id, appId: "app-1", hasSubscriptions: true, checkedAt: Date()),
            id: otherId
        )
        try await storage.save(account, id: account.id)

        try await AccountCascadeDeleter.delete(
            account, storage: storage, keychain: keychain,
            ciPushSubscriptions: nil, appStorePush: nil, googlePlayRevenue: nil
        )

        let gone = try await storage.fetch(OfferCodesAvailabilityRecord.self, id: recordId)
        let kept = try await storage.fetch(OfferCodesAvailabilityRecord.self, id: otherId)
        XCTAssertNil(gone)
        XCTAssertNotNil(kept)
    }
}

// MARK: - Doubles

/// App Store Versions whose `fetchVersions` waits on `gate`.
final class GatedAppStoreVersions: AppStoreVersions, @unchecked Sendable {
    let gate = AsyncGate()

    init() {
        super.init(noHandle: .init())
    }

    required init(unsafeFromHandle handle: UInt64) {
        fatalError("never lifted from the FFI")
    }

    override func fetchVersions(appId: String, limit: UInt32) async throws -> [AppStoreVersionInfo] {
        await gate.wait()
        return []
    }
}

/// An App Store Connect fake with only App Store Versions (or nothing, so
/// the sync's versions request fails).
private final class AppDetailTestProvider: FakeCoreProvider, @unchecked Sendable {
    private let versions: GatedAppStoreVersions?

    init(versions: GatedAppStoreVersions?) {
        self.versions = versions
        super.init(kind: .appStoreConnect)
    }

    required init(unsafeFromHandle handle: UInt64) {
        fatalError("never lifted from the FFI")
    }

    override func appStoreVersions() -> AppStoreVersions? { versions }
}

private final class AppDetailTestCoreProviders: CoreProviderMaking, @unchecked Sendable {
    private let versions: GatedAppStoreVersions?

    init(versions: GatedAppStoreVersions?) {
        self.versions = versions
    }

    func connect(kind: ServiceKind, accountId: String, store: CredentialStore, debugLogger: DebugLogger?) throws -> StackCoreRust.Provider {
        AppDetailTestProvider(versions: versions)
    }

    func connectWithAccessToken(kind: ServiceKind, accountId: String, tokenProvider: AccessTokenProvider, debugLogger: DebugLogger?) throws -> StackCoreRust.Provider {
        throw StackError.Unsupported(message: "not used")
    }

    func connectWithAppleSession(accountId: String, teamId: UInt64, sessionStore: SessionStore, debugLogger: DebugLogger?) throws -> StackCoreRust.Provider {
        throw StackError.Unsupported(message: "not used")
    }

    func makeSyncService(provider: StackCoreRust.Provider, store: BlobStore, accountId: String) -> StackCoreRust.SyncService {
        fatalError("not used")
    }
}
