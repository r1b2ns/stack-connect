import XCTest
import StackProtocols
@testable import StackConnect

/// Regression: Settings › "Delete All Accounts" only deleted the account
/// rows and what their cascade knew about. Projects (and their favorites),
/// Today's snapshots, orphan caches, the Home widgets layout, the app lock,
/// the Authenticator, the widget snapshots and the relay device survived,
/// and an account whose cascade failed stayed with its keys. The reset now
/// leaves every store as a fresh install has it.
@MainActor
final class AppDataResetterTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var authenticator: InMemoryAuthenticatorStore!
    private var center: NotificationCenter!
    private var system: MockAppResetSystemEffects!
    private var relay: MockPushRelayClient!
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var directory: URL!

    private let recordType = "growth.flag"

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        center = NotificationCenter()
        authenticator = InMemoryAuthenticatorStore(accounts: [AuthenticatorFixtures.account("GitHub", order: 0)],
                                                   notificationCenter: center)
        system = MockAppResetSystemEffects()
        relay = MockPushRelayClient(identity: .fixture)
        suiteName = "AppDataResetterTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("AppDataResetterTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: directory)
        try await super.tearDown()
    }

    private func makeSUT(
        cascade: AppDataResetter.AccountCascade? = nil,
        files: [URL]? = nil
    ) -> AppDataResetter {
        let files = files ?? [
            directory.appendingPathComponent("WidgetDashboard.json"),
            directory.appendingPathComponent("WidgetIcons", isDirectory: true)
        ]
        return AppDataResetter(
            storage: storage,
            keychain: keychain,
            authenticator: authenticator,
            preferences: [AppPreferencesDomain(defaults: defaults, name: suiteName)],
            files: { files },
            relay: relay,
            system: system,
            cascade: cascade,
            notificationCenter: center,
            remoteTimeout: .seconds(5)
        )
    }

    // MARK: - Seed

    private let apple = AccountModel(id: "apple-1", name: "Team", providerType: .apple)
    private let firebase = AccountModel(id: "firebase-1", name: "Growth", providerType: .firebase)

    /// Every kind of structure the app keeps, account-scoped or not.
    private func seedEverything() async throws {
        for account in [apple, firebase] {
            try await storage.save(account, id: account.id)
            keychain.set("secret", forKey: "credentials.\(account.id)")
        }
        let app = AppModel(id: "app-1", name: "App", bundleId: "com.test.app", accountId: apple.id)
        try await storage.save(app, id: "\(apple.id).\(app.id)")
        let template = ReplyTemplateModel(id: "template-1", accountId: apple.id, title: "T", body: "B")
        try await storage.save(template, id: template.id)

        // A project, with an item marked as favorite, and an empty one: no
        // account cascade removes projects.
        let projects = StackProjectStore(storage: storage, notificationCenter: center)
        let item = StackProjectItem.appStoreApp(accountId: apple.id, appId: app.id)
        let project = try await projects.create(name: "Trailhead", items: [item])
        _ = try await projects.setFavorite(item, isFavorite: true, inProject: project.id)
        _ = try await projects.create(name: "Empty", items: [])

        // Orphans: a Today snapshot and a normalized record of an account
        // that is not stored any more.
        let snapshot = ServiceSnapshotEntry(accountId: "gone", key: "testflight.gone", payload: Data(), fetchedAt: Date())
        try await storage.save(snapshot, id: ServiceSnapshotEntry.storageId(key: snapshot.key))
        try await storage.saveRecords([PersistedRecord(identifier: "r1", payload: Data(), accountId: "gone", schemaVersion: 1)],
                                      typeName: recordType)

        // Keys outside the accounts: an Apple ID session, the relay identity.
        keychain.set("session", forKey: "appleSession.dana@example.com")
        keychain.setObject(PushRelayIdentity.fixture, forKey: PushRelayIdentityStore.identityKey)

        // Preferences: user data, and what the reset keeps.
        defaults.set(Data("[1]".utf8), forKey: HomeViewModel.widgetsStorageKey)
        defaults.set(true, forKey: "appLock.enabled")
        defaults.set(true, forKey: "hasSeenWelcome")
        defaults.set(["dana@example.com"], forKey: AppleSessionStatusStore.defaultsKey)
        defaults.set(true, forKey: "connectionGuide.hasShownAutomatically")
        defaults.set(true, forKey: "featureFlag.codeFeed")
        defaults.set(false, forKey: AppSetting.analyticsEnabled.rawValue)
        defaults.set("2.6.1", forKey: "lastSeenReleaseNotesVersion")
        defaults.set(true, forKey: "/google/measurement/measurement_enabled_state")

        // Files: a widget snapshot and the icon cache folder.
        try Data("{}".utf8).write(to: directory.appendingPathComponent("WidgetDashboard.json"))
        let icons = directory.appendingPathComponent("WidgetIcons", isDirectory: true)
        try FileManager.default.createDirectory(at: icons, withIntermediateDirectories: true)
        try Data([1]).write(to: icons.appendingPathComponent("icon.png"))
    }

    // MARK: - Everything goes

    func testResetLeavesEveryStoreEmpty() async throws {
        try await seedEverything()
        let sut = makeSUT()

        let result = try await sut.resetAll()

        XCTAssertEqual(result, AppDataReset(accountCount: 2, failedAccountCount: 0))
        let rowCount = await storage.totalRowCount(recordTypes: [recordType])
        XCTAssertEqual(rowCount, 0, "Accounts, apps, templates, projects, snapshots and records: every row goes")
        let projects = try await StackProjectStore(storage: storage, notificationCenter: center).projects()
        XCTAssertTrue(projects.isEmpty, "Projects (and their favorites) go too")
        XCTAssertEqual(keychain.storedKeys, [PushRelayIdentityStore.identityKey],
                       "Every Keychain item goes, not only the accounts' credentials; the relay device identity stays")
        XCTAssertTrue(try authenticator.loadAll().isEmpty, "The Authenticator's codes")
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("WidgetDashboard.json").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("WidgetIcons").path))
        XCTAssertEqual(relay.deleteAllHooksCalls, 1, "Every hook on the relay goes")
        XCTAssertTrue(relay.isRegistered, "The device stays registered: push access survives")
    }

    func testResetClearsUserPreferencesAndKeepsTheNonUserOnes() async throws {
        try await seedEverything()

        _ = try await makeSUT().resetAll()

        XCTAssertNil(defaults.object(forKey: HomeViewModel.widgetsStorageKey), "The Home widgets layout")
        XCTAssertNil(defaults.object(forKey: "appLock.enabled"), "A fresh install has no app lock")
        XCTAssertNil(defaults.object(forKey: "hasSeenWelcome"), "The welcome screen shows again")
        XCTAssertNil(defaults.object(forKey: AppleSessionStatusStore.defaultsKey))
        XCTAssertNil(defaults.object(forKey: "connectionGuide.hasShownAutomatically"))
        XCTAssertEqual(defaults.object(forKey: "featureFlag.codeFeed") as? Bool, true, "Flags are not user data")
        XCTAssertEqual(defaults.object(forKey: AppSetting.analyticsEnabled.rawValue) as? Bool, false,
                       "The analytics opt-out is never turned back on")
        XCTAssertEqual(defaults.string(forKey: "lastSeenReleaseNotesVersion"), "2.6.1")
        XCTAssertNotNil(defaults.object(forKey: "/google/measurement/measurement_enabled_state"), "SDK keys stay")
    }

    func testResetRunsTheDeviceEffectsAndTellsEveryScreen() async throws {
        try await seedEverything()
        let names: [Notification.Name] = [.accountsDidChange, .stackProjectsDidChange,
                                          .authenticatorAccountsDidChange, .authenticatorPreferencesDidChange]
        let expectations = names.map { expectation(forNotification: $0, object: nil, notificationCenter: center) }

        _ = try await makeSUT().resetAll()

        await fulfillment(of: expectations, timeout: 1)
        XCTAssertEqual(Set(system.calls), [
            "endLiveActivities", "clearNotifications", "clearSpotlight", "clearNetworkAudit", "clearURLCache",
            "reloadWidgets", "appLockSettingDidChange", "refreshPushObservers", "markFakeDataReset"
        ])
    }

    /// Regression: "Delete All Accounts" only showed with accounts, so
    /// someone with only Authenticator codes or other app data could not
    /// reset the app. With no account, the reset still wipes everything.
    func testResetWithNoAccountStillWipesEveryOtherAppData() async throws {
        let projects = StackProjectStore(storage: storage, notificationCenter: center)
        _ = try await projects.create(name: "Empty", items: [])
        keychain.set("session", forKey: "appleSession.dana@example.com")
        keychain.setObject(PushRelayIdentity.fixture, forKey: PushRelayIdentityStore.identityKey)
        defaults.set(true, forKey: "appLock.enabled")
        let cascaded = CallRecorder()

        let result = try await makeSUT(cascade: { cascaded.record($0.id) }).resetAll()

        XCTAssertEqual(result, AppDataReset(accountCount: 0, failedAccountCount: 0))
        XCTAssertTrue(cascaded.calls.isEmpty, "No account: no cascade")
        XCTAssertTrue(try authenticator.loadAll().isEmpty, "The Authenticator's codes go")
        let remainingProjects = try await projects.projects()
        XCTAssertTrue(remainingProjects.isEmpty, "Projects go")
        XCTAssertEqual(keychain.storedKeys, [PushRelayIdentityStore.identityKey])
        XCTAssertNil(defaults.object(forKey: "appLock.enabled"))
        XCTAssertEqual(system.calls.filter { $0 == "reloadWidgets" }.count, 1)
    }

    // MARK: - Failures never leave data behind

    /// Regression: an account whose cascade failed used to stay, with its keys.
    func testAnAccountWhoseCascadeFailsIsWipedAnyway() async throws {
        try await seedEverything()
        struct CascadeFailure: Error {}
        let sut = makeSUT(cascade: { account in
            if account.id == self.apple.id { throw CascadeFailure() }
        })

        let result = try await sut.resetAll()

        XCTAssertEqual(result, AppDataReset(accountCount: 2, failedAccountCount: 1))
        let accounts = try await storage.fetchAll(AccountModel.self)
        XCTAssertTrue(accounts.isEmpty)
        XCTAssertNil(keychain.string(forKey: "credentials.\(apple.id)"))
    }

    func testUnreadableAccountsStillGetWiped() async throws {
        try await seedEverything()
        await storage.failFetchAll(AccountModel.self)
        let cascaded = CallRecorder()

        let result = try await makeSUT(cascade: { cascaded.record($0.id) }).resetAll()

        XCTAssertEqual(result.accountCount, 0)
        XCTAssertTrue(cascaded.calls.isEmpty)
        let rowCount = await storage.totalRowCount(recordTypes: [recordType])
        XCTAssertEqual(rowCount, 0)
        XCTAssertEqual(keychain.storedKeys, [PushRelayIdentityStore.identityKey])
    }

    func testAStoreThatCannotBeEmptiedThrowsAfterWipingEverythingElse() async throws {
        try await seedEverything()
        await storage.failDeleteEverything()

        do {
            _ = try await makeSUT(cascade: { _ in }).resetAll()
            XCTFail("The store failure is reported")
        } catch {
            XCTAssertTrue(error is MockPersistentStorable.InjectedFailure)
        }
        XCTAssertNil(keychain.string(forKey: "credentials.\(apple.id)"), "The rest still ran")
        XCTAssertNil(defaults.object(forKey: "appLock.enabled"))
        XCTAssertTrue(system.calls.contains("reloadWidgets"))
    }

    // MARK: - Relay

    /// The relay call needs the device secret: it runs before the Keychain wipe.
    func testRelayHooksAreDeletedOnceBeforeTheKeychainIsCleared() async throws {
        try await seedEverything()
        let keychain = self.keychain!
        let seen = CallRecorder()
        relay.onDeleteAllHooks = {
            MainActor.assumeIsolated {
                seen.record(keychain.string(forKey: "credentials.apple-1") == nil ? "wiped" : "credentials present")
            }
        }

        _ = try await makeSUT(cascade: { _ in }).resetAll()

        XCTAssertEqual(relay.deleteAllHooksCalls, 1)
        XCTAssertEqual(seen.calls, ["credentials present"], "Called before the Keychain is cleared")
    }

    func testARelayFailureStillCompletesTheReset() async throws {
        try await seedEverything()
        relay.deleteAllHooksError = .notConfigured

        let result = try await makeSUT(cascade: { _ in }).resetAll()

        XCTAssertEqual(result.accountCount, 2)
        XCTAssertEqual(relay.deleteAllHooksCalls, 1)
        let rowCount = await storage.totalRowCount(recordTypes: [recordType])
        XCTAssertEqual(rowCount, 0, "Offline or an older relay (404): the local reset still runs")
        XCTAssertNil(keychain.string(forKey: "credentials.\(apple.id)"))
    }

    /// Regression (a deleted account's relay hooks outlived "Delete All
    /// Accounts"): over the real client, a device registered in the
    /// Keychain (`PushRelayIdentityStore.identityKey`) sends
    /// `DELETE /v1/hooks` with its secret, before the Keychain wipe.
    func testARegisteredRealDeviceSendsDeleteAllHooksWithItsKeychainIdentity() async throws {
        try await seedEverything()
        PushRelayIdentityStore(keychain: keychain).save(.fixture)
        let transport = StubCodeHostTransport()
        transport.on("/v1/hooks", method: "DELETE", body: #"{"ok":true,"deleted":{"hooks":9,"ascHooks":0,"revenueHooks":0}}"#)
        let client = PushRelayClient(baseURL: URL(string: "https://relay.test")!, transport: transport,
                                     identityStore: PushRelayIdentityStore(keychain: keychain), environment: .production)
        let sut = AppDataResetter(storage: storage, keychain: keychain, authenticator: authenticator,
                                  preferences: [AppPreferencesDomain(defaults: defaults, name: suiteName)], files: { [] },
                                  relay: client, system: system, cascade: { _ in }, notificationCenter: center,
                                  remoteTimeout: .seconds(5))

        _ = try await sut.resetAll()

        let delete = try XCTUnwrap(transport.requests(to: "/v1/hooks").first)
        XCTAssertEqual(delete.httpMethod, "DELETE")
        XCTAssertEqual(delete.value(forHTTPHeaderField: "Authorization"), "Bearer \(PushRelayIdentity.fixture.deviceSecret)")
        XCTAssertNotNil(PushRelayIdentityStore(keychain: keychain).identity, "The device registration survives the reset")
    }

    func testAnUnregisteredRealDeviceSendsNothing() async throws {
        let transport = StubCodeHostTransport()
        let client = PushRelayClient(baseURL: URL(string: "https://relay.test")!, transport: transport,
                                     identityStore: PushRelayIdentityStore(keychain: keychain), environment: .production)
        let sut = AppDataResetter(storage: storage, keychain: keychain, authenticator: authenticator,
                                  preferences: [AppPreferencesDomain(defaults: defaults, name: suiteName)], files: { [] },
                                  relay: client, system: system, cascade: { _ in }, notificationCenter: center,
                                  remoteTimeout: .seconds(5))

        _ = try await sut.resetAll()

        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testAnUnregisteredRelayIsLeftAlone() async throws {
        relay = MockPushRelayClient(identity: nil)

        _ = try await makeSUT(cascade: { _ in }).resetAll()

        XCTAssertEqual(relay.deleteAllHooksCalls, 0)
    }

    /// The network never holds the reset for long.
    func testBestEffortGivesUpAtItsTimeout() async {
        let start = ContinuousClock.now
        let finished = CallRecorder()

        await AppDataResetter.bestEffort(timeout: .milliseconds(100)) {
            try? await Task.sleep(for: .seconds(30))
            finished.record("finished")
        }

        XCTAssertLessThan(ContinuousClock.now - start, .seconds(5))
        XCTAssertEqual(finished.calls, ["finished"], "The operation was cancelled, not awaited for 30 s")
    }

    // MARK: - Policy

    func testWipePolicy() {
        XCTAssertTrue(AppPreferencesWipePolicy.keeps("featureFlag.codeFeed"))
        XCTAssertTrue(AppPreferencesWipePolicy.keeps("sharedFeatureFlag.googlePlayAccounts"))
        XCTAssertTrue(AppPreferencesWipePolicy.keeps(TipRevenueReporter.reportedTransactionIDsKey))
        XCTAssertTrue(AppPreferencesWipePolicy.keeps("AppleLanguages"))
        XCTAssertFalse(AppPreferencesWipePolicy.keeps(HomeViewModel.widgetsStorageKey))
        XCTAssertFalse(AppPreferencesWipePolicy.keeps("appLock.enabled"))
        XCTAssertFalse(AppPreferencesWipePolicy.keeps("appLock.interval"))
        XCTAssertFalse(AppPreferencesWipePolicy.keeps("hasSeenWelcome"))
        XCTAssertFalse(AppPreferencesWipePolicy.keeps(GoogleLoginStatusStore.defaultsKey))
    }
}

@MainActor
private final class CallRecorder {
    private(set) var calls: [String] = []

    func record(_ call: String) {
        calls.append(call)
    }
}

/// The UI side of the reset.
@MainActor
final class AppResetSessionTests: XCTestCase {

    func testEveryResetStartsANewSession() {
        let session = AppResetSession()
        XCTAssertEqual(session.generation, 0)

        session.didResetAppData()
        session.didResetAppData()

        XCTAssertEqual(session.generation, 2, "The root is rebuilt for each reset")
    }

    func testTheOnboardingShowsAgainAfterAResetExceptOnFakeData() {
        XCTAssertTrue(StackConnectApp.showsOnboardingAfterReset(hasSeenWelcome: false, isFakeDataMode: false))
        XCTAssertFalse(StackConnectApp.showsOnboardingAfterReset(hasSeenWelcome: false, isFakeDataMode: true))
        XCTAssertFalse(StackConnectApp.showsOnboardingAfterReset(hasSeenWelcome: true, isFakeDataMode: false))
    }
}

/// Fake data mode: a reset survives relaunches until `-StackFakeDataReset YES`.
final class FakeDataFactoryResetMarkerTests: XCTestCase {

    func testTheMarkerStopsSeedingUntilTheFakeStoreIsReset() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("FakeDataMarker-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertFalse(FakeDataBootstrap.hasFactoryResetMarker(in: directory))

        FakeDataBootstrap.markFactoryReset(in: directory)
        XCTAssertTrue(FakeDataBootstrap.hasFactoryResetMarker(in: directory), "Relaunches keep the store empty")

        FakeDataBootstrap.reset(directory: directory)
        XCTAssertFalse(FakeDataBootstrap.hasFactoryResetMarker(in: directory), "-StackFakeDataReset YES seeds again")
    }
}
