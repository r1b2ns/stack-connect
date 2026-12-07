import XCTest
import StackProtocols
import StackCoreRust
@testable import StackConnect

/// The Stores leg of the app sync: only while `accountCategories` is ON, apps
/// only, and never a Google Play per-app read (each opens a Play edit).
@MainActor
final class StoresSyncGatingTests: XCTestCase {

    private typealias F = StoresFixtures

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var playConnection: MockGooglePlayAccountConnection!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        playConnection = MockGooglePlayAccountConnection()
    }

    override func tearDown() async throws {
        storage = nil
        keychain = nil
        playConnection = nil
        try await super.tearDown()
    }

    private func makeSut(
        flag: Bool,
        apple: MockAppleAccountSyncing = MockAppleAccountSyncing(),
        growth: StackConnect.SyncService.GrowthAdapterFactory? = nil,
        factory: @escaping StackConnect.SyncService.StoresSyncFactory
    ) -> StackConnect.SyncService {
        StackConnect.SyncService(
            storage: storage,
            keychain: keychain,
            appleConnectionFactory: { _ in apple },
            googlePlayConnectionFactory: playConnection.syncFactory,
            growthAdapterFactory: growth,
            storesSyncFactory: factory,
            widgetSnapshotWriter: { _ in },
            analytics: MockAnalyticsTracker(),
            featureFlags: .testing(accountCategories: flag)
        )
    }

    private func seedAccounts() async throws -> (apple: AccountModel, play: AccountModel) {
        let apple = F.account(id: "apple-1", provider: .apple)
        let play = F.account(id: "play-1", provider: .googlePlay, developerId: "123")
        try await storage.save(apple, id: apple.id)
        try await storage.save(play, id: play.id)
        keychain.setObject(AppleCredentials(issuerID: "ISS", privateKeyID: "KEY", privateKey: "P8"), forKey: "credentials.\(apple.id)")
        keychain.setObject(GooglePlayCredentials(serviceAccountJSON: GooglePlayTestFixtures.serviceAccountJSON()), forKey: "credentials.\(play.id)")
        return (apple, play)
    }

    func testFlagOffMakesNoStoresCall() async throws {
        _ = try await seedAccounts()
        var asked: [String] = []
        let sut = makeSut(flag: false) { account in
            asked.append(account.id)
            return MockStoresSync()
        }

        await sut.syncAll().value

        XCTAssertTrue(asked.isEmpty, "No stores.* sync while the flag is OFF")
    }

    func testFlagOnSyncsTheAppsOfEveryStoreAccountAndNothingPerApp() async throws {
        let accounts = try await seedAccounts()
        var syncs: [String: MockStoresSync] = [:]
        let sut = makeSut(flag: true) { account in
            let sync = MockStoresSync()
            syncs[account.id] = sync
            return sync
        }

        await sut.syncAll().value
        await sut.syncAll(mode: .lightweight).value

        XCTAssertEqual(Set(syncs.keys), [accounts.apple.id, accounts.play.id])
        for (accountId, sync) in syncs {
            XCTAssertFalse(sync.calls.isEmpty, accountId)
            XCTAssertTrue(sync.calls.allSatisfy { $0 == "apps" }, "Only apps in the app sync: \(sync.calls)")
        }
    }

    func testAStoresFailureNeverFailsTheAccountLeg() async throws {
        _ = try await seedAccounts()
        let failing = MockStoresSync()
        failing.error = URLError(.timedOut)
        let sut = makeSut(flag: true) { _ in failing }

        await sut.syncAll().value

        XCTAssertEqual(sut.state.lastRunFailedAccountCount, 0)
        XCTAssertFalse(failing.calls.isEmpty)
    }

    func testNoStoresSyncAfterALegThatFailedOnCredentials() async throws {
        let accounts = try await seedAccounts()
        let apple = MockAppleAccountSyncing()
        apple.validateCredentialsError = StackError.InvalidCredentials(message: "revoked")
        var syncs: [String: MockStoresSync] = [:]
        let sut = makeSut(flag: true, apple: apple) { account in
            let sync = MockStoresSync()
            syncs[account.id] = sync
            return sync
        }

        await sut.syncAll().value

        XCTAssertEqual(syncs[accounts.apple.id]?.calls, [], "The refused credentials aren't used again")
        XCTAssertEqual(syncs[accounts.play.id]?.calls, ["apps"])
    }

    /// The review prompt reacts to a clean store run: a Growth account
    /// failing (synced only with the flag ON) never changes that.
    func testGrowthFailuresDontFeedTheReviewPromptTransition() async throws {
        _ = try await seedAccounts()
        let firebase = AccountModel(name: "FB", providerType: .firebase)
        try await storage.save(firebase, id: firebase.id)
        let sut = makeSut(flag: true, growth: { _ in (nil, GrowthSyncOptions()) }) { _ in MockStoresSync() }

        await sut.syncAll().value

        XCTAssertEqual(sut.state.lastRunAccountCount, 2, "Store accounts only, as before")
        XCTAssertEqual(sut.state.lastRunFailedAccountCount, 0, "The Growth leg failed (no credentials) but isn't counted")
        XCTAssertTrue(sut.state.lastRunSucceeded)
    }

    func testFirebaseAccountsGetNoStoresSync() async throws {
        let firebase = AccountModel(name: "FB", providerType: .firebase)
        try await storage.save(firebase, id: firebase.id)
        var asked: [String] = []
        let sut = makeSut(flag: true) { account in
            asked.append(account.id)
            return nil
        }

        await sut.syncAll().value

        XCTAssertFalse(asked.contains(firebase.id), "Only store accounts get a Stores sync")
        let factory = LiveStoresSyncFactory(keychain: keychain, storage: storage)
        XCTAssertNil(factory.makeSync(for: firebase), "Not a store")
        XCTAssertNil(factory.makeSync(for: F.account(id: "no-creds")), "No credentials")
    }

    // MARK: - Core stores sync

    /// The core seam receives the app's account id (stamped into every
    /// record) and an app sync prunes per-app records of apps that left.
    func testCoreStoresSyncConnectsWithTheAppAccountId() async throws {
        let connection = RecordingStoresConnection()
        let account = F.account()
        try await storage.save(account, id: account.id)
        let store = NormalizedStore(storage: storage)
        try await store.replace([F.app("1")], for: account.id)
        try await store.replace([F.release("v1", app: "1"), F.release("v9", app: "gone")], for: account.id)
        let sync = CoreStoresSync(account: account, connection: connection, storage: storage)

        try await sync.syncApps()

        XCTAssertEqual(connection.accountIds, [account.id])
        let releases = try await store.fetchAll(StoreRelease.self, accountId: account.id)
        XCTAssertEqual(releases.map(\.appExternalId), ["1"])
    }
}

/// `StoresCoreConnecting` that records the account ids it is asked for and
/// never calls the core.
private final class RecordingStoresConnection: StoresCoreConnecting, @unchecked Sendable {
    private let lock = NSLock()
    private var _accountIds: [String] = []
    var accountIds: [String] { lock.withLock { _accountIds } }

    func runStoresSync(
        accountId: String,
        store: BlobStore,
        _ body: @Sendable (StackCoreRust.SyncService) async throws -> Void
    ) async throws {
        lock.withLock { _accountIds.append(accountId) }
    }
}
