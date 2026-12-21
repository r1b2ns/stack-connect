import Combine
import XCTest
import StackProtocols
@testable import StackConnect

/// The onboarding with a backup restored in it (plan `full-backup.md` §7):
/// the welcome's restore button, the connect loops' "From backup", the
/// projects' "Your projects are back", the profile and the app lock step.
@MainActor
final class OnboardingBackupRestoreTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var preferences: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var accountSync: StubOnboardingAccountSync!
    private var projectStore: StackProjectStore!
    private var lockAuthenticator: MockDeviceOwnerAuthenticator!
    private var backupImport: RecordingBackupImportRequester!
    private var flagSuite: String!
    private var flagDefaults: UserDefaults!

    private let northwind = AccountModel(id: "acc-nw", name: "Northwind", providerType: .apple)
    private let contosoPlay = AccountModel(id: "acc-play", name: "Contoso Play", providerType: .googlePlay)
    private let github = AccountModel(id: "acc-gh", name: "Northwind GH", providerType: .github, authMethod: .accessToken)

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        preferences = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        accountSync = StubOnboardingAccountSync()
        projectStore = StackProjectStore(storage: storage, notificationCenter: NotificationCenter())
        lockAuthenticator = MockDeviceOwnerAuthenticator()
        lockAuthenticator.canAuthenticate = true
        backupImport = RecordingBackupImportRequester()
        flagSuite = "OnboardingBackupRestoreTests.\(UUID().uuidString)"
        flagDefaults = UserDefaults(suiteName: flagSuite)
        flagDefaults.set(true, forKey: FeatureFlag.googlePlayAccounts.rawValue)
    }

    override func tearDown() async throws {
        flagDefaults.removePersistentDomain(forName: flagSuite)
        flagDefaults = nil
        storage = nil
        preferences = nil
        analytics = nil
        accountSync = nil
        projectStore = nil
        lockAuthenticator = nil
        backupImport = nil
        try await super.tearDown()
    }

    private func makeSUT(fullBackup: Bool = true, flagChanges: AnyPublisher<Void, Never>? = nil) -> OnboardingFlowViewModel {
        flagDefaults.set(fullBackup, forKey: FeatureFlag.fullBackup.rawValue)
        return OnboardingFlowViewModel(
            storage: storage,
            preferences: preferences,
            homePreset: RecordingHomePreset(),
            featureFlags: FeatureFlags(defaults: flagDefaults, remoteValues: StubRemoteFeatureValues()),
            analytics: analytics,
            userProperties: analytics,
            accountSync: accountSync,
            projectStore: projectStore,
            inventoryLoader: StubStackProjectInventoryLoader(StackProjectInventory()),
            firebaseProjects: nil,
            firebaseApps: StubFirebaseAppsLoader(),
            appLock: AppLockSwitch(preferences: AppLockPreferences(storage: MockKeyStorable()), lock: MockAppLock(), authenticator: lockAuthenticator),
            isPushOnboardingSupported: false,
            appLockConfirmationDelay: .zero,
            backupImport: backupImport,
            flagChanges: flagChanges
        )
    }

    private func taps(_ button: AnalyticsButton) -> [AnalyticsEvent] {
        analytics.trackedEvents.filter {
            $0.name == AnalyticsEventName.buttonTap && $0.parameters[AnalyticsParameterKey.buttonName] == .string(button.rawValue)
        }
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<500 where !condition() {
            try? await Task.sleep(for: .milliseconds(2))
        }
    }

    /// A restore that wrote `accounts` (and saves them, as the restorer does).
    private func restored(_ accounts: [AccountModel], projectIds: [UUID] = [], profile: String? = nil,
                          appLock: Bool = false) async throws -> BackupImportReport {
        for account in accounts { try await storage.save(account, id: account.id) }
        var report = BackupImportReport()
        report.accounts = accounts.map {
            BackupImportedAccount(fileId: $0.id, name: $0.name, provider: $0.providerType, outcome: .imported,
                                  account: $0, needsSignIn: false, choice: nil)
        }
        report.importedProjectIds = projectIds
        report.restoredProfile = profile
        report.turnedOnAppLock = appLock
        return report
    }

    // MARK: - Restore entry

    func testWelcomeOffersTheRestoreWithTheFlagOn() async {
        let sut = makeSUT()
        await sut.start()

        XCTAssertEqual(sut.uiState.secondaryTitle, OnboardingFlowCopy.restoreFromBackup)
        await sut.secondary()

        XCTAssertEqual(backupImport.sources, [.onboarding])
        XCTAssertEqual(taps(.onboardingRestoreBackup).count, 1)
        XCTAssertEqual(sut.uiState.step, .welcome(1), "the flow opens over the welcome page")

        await sut.primary()
        XCTAssertNil(sut.uiState.secondaryTitle, "only on the first welcome page")
    }

    func testNoRestoreWithTheFlagOff() async {
        let sut = makeSUT(fullBackup: false)
        await sut.start()

        XCTAssertNil(sut.uiState.secondaryTitle)
        await sut.secondary()
        XCTAssertTrue(backupImport.sources.isEmpty)
        XCTAssertTrue(taps(.onboardingRestoreBackup).isEmpty)
    }

    func testTheRestoreFollowsTheFlagLive() async {
        let changes = PassthroughSubject<Void, Never>()
        let sut = makeSUT(fullBackup: false, flagChanges: changes.eraseToAnyPublisher())
        await sut.start()
        XCTAssertFalse(sut.uiState.offersBackupRestore)

        flagDefaults.set(true, forKey: FeatureFlag.fullBackup.rawValue)
        changes.send()

        XCTAssertTrue(sut.uiState.offersBackupRestore)
        XCTAssertEqual(sut.uiState.secondaryTitle, OnboardingFlowCopy.restoreFromBackup)
    }

    // MARK: - After the restore

    func testARestoreGoesOnToTheProfilePickedFromTheBackup() async throws {
        let sut = makeSUT()
        await sut.start()

        await sut.backupImportDidClose(try await restored([northwind], profile: "marketing"))

        XCTAssertEqual(sut.uiState.step, .profile)
        XCTAssertEqual(sut.uiState.profile, .marketing)
        XCTAssertTrue(sut.uiState.isPrimaryEnabled)
    }

    func testEachConnectLoopListsItsRestoredAccounts() async throws {
        accountSync.gate = AsyncGate()
        let sut = makeSUT()
        await sut.start()

        await sut.backupImportDidClose(try await restored([northwind, contosoPlay, github]))

        XCTAssertEqual(sut.uiState.importedAccountRows(for: .stores).map(\.id), ["acc-nw", "acc-play"])
        XCTAssertEqual(sut.uiState.importedAccountRows(for: .code).map(\.id), ["acc-gh"])
        XCTAssertTrue(sut.uiState.importedAccountRows(for: .growth).isEmpty, "a category without restored accounts is unchanged")
        XCTAssertTrue(sut.uiState.connectedAccountRows(for: .stores).isEmpty)
        XCTAssertEqual(sut.uiState.importedAccountRows(for: .stores).map(\.syncStatus), [.syncing, .syncing])
        XCTAssertFalse(sut.uiState.isWaitingForSync, "restored accounts sync without locking Continue")

        // Profile → the Code loop: Continue works while they sync.
        sut.selectProfile(.developer)
        await sut.primary()
        XCTAssertEqual(sut.uiState.step, .connect(.code))
        XCTAssertTrue(sut.uiState.isPrimaryEnabled)
        XCTAssertEqual(sut.uiState.primaryTitle, OnboardingFlowCopy.continueTitle)

        await accountSync.gate?.open()
        await waitUntil { sut.uiState.backgroundSyncingAccountIds.isEmpty }
        XCTAssertEqual(sut.uiState.importedAccountRows(for: .stores).map(\.syncStatus), [.synced, .synced])
    }

    func testAFailedRestoredSyncCanBeRetried() async throws {
        accountSync.succeeds = false
        let sut = makeSUT()
        await sut.start()
        await sut.backupImportDidClose(try await restored([github]))
        await waitUntil { sut.uiState.backgroundSyncingAccountIds.isEmpty }
        XCTAssertEqual(sut.uiState.importedAccountRows(for: .code).first?.syncStatus, .failed)

        accountSync.succeeds = true
        sut.retrySync(accountId: github.id)
        XCTAssertTrue(sut.uiState.syncingAccountIds.isEmpty, "a retry of a restored account doesn't lock the steps")
        await waitUntil { sut.uiState.backgroundSyncingAccountIds.isEmpty }
        XCTAssertEqual(sut.uiState.importedAccountRows(for: .code).first?.syncStatus, .synced)
    }

    func testAnAccountConnectedAfterTheRestoreIsListedApart() async throws {
        let sut = makeSUT()
        await sut.start()
        await sut.backupImportDidClose(try await restored([northwind]))
        try await storage.save(contosoPlay, id: contosoPlay.id)
        _ = sut.connect(.googlePlay)
        await sut.wizardDidClose()

        XCTAssertEqual(sut.uiState.importedAccountRows(for: .stores).map(\.id), ["acc-nw"])
        XCTAssertEqual(sut.uiState.connectedAccountRows(for: .stores).map(\.id), ["acc-play"])
    }

    func testRestoredProjectsAreBack() async throws {
        let project = StackProject(name: "Checkout", items: [.appStoreApp(accountId: northwind.id, appId: "100")],
                                   createdAt: Date(timeIntervalSince1970: 1_797_000_000), color: .orange)
        try await storage.save(project, id: project.storageId)
        let sut = makeSUT()
        await sut.start()

        await sut.backupImportDidClose(try await restored([northwind], projectIds: [project.id]))
        await sut.skip() // profile
        await sut.skip() // code
        await sut.skip() // stores
        await sut.skip() // growth

        XCTAssertEqual(sut.uiState.step, .projectsIntro)
        XCTAssertTrue(sut.uiState.showsImportedProjects)
        XCTAssertEqual(sut.uiState.importedProjects.map(\.name), ["Checkout"])
        XCTAssertEqual(sut.uiState.importedProjects.first?.itemCount, 1)
        XCTAssertEqual(sut.uiState.primaryTitle, OnboardingFlowCopy.continueTitle)
        XCTAssertEqual(sut.uiState.secondaryTitle, OnboardingFlowCopy.createAnotherProject)

        await sut.primary()
        XCTAssertEqual(sut.uiState.step, .appLock, "Continue goes on as today: app lock, then the Home")
        await sut.secondary()
        XCTAssertEqual(sut.uiState.completion, .finished)
    }

    func testWithoutRestoredProjectsTheProjectsIntroIsUnchanged() async throws {
        let sut = makeSUT()
        await sut.start()
        await sut.backupImportDidClose(try await restored([northwind]))

        XCTAssertFalse(sut.uiState.showsImportedProjects)
    }

    func testTheAppLockStepIsLeftOutWhenTheBackupTurnedItOn() async throws {
        let sut = makeSUT()
        await sut.start()
        XCTAssertTrue(sut.uiState.offersAppLock)

        await sut.backupImportDidClose(try await restored([northwind], appLock: true))

        XCTAssertFalse(sut.uiState.offersAppLock)
        XCTAssertFalse(sut.uiState.progressSteps.contains(.appLock))
    }

    func testTheAppLockStepStaysWhenTheBackupDidNotTurnItOn() async throws {
        let sut = makeSUT()
        await sut.start()
        await sut.backupImportDidClose(try await restored([northwind]))
        XCTAssertTrue(sut.uiState.offersAppLock)
    }

    func testNothingImportedChangesNothing() async {
        let sut = makeSUT()
        await sut.start()

        await sut.backupImportDidClose(nil)

        XCTAssertEqual(sut.uiState.step, .welcome(1))
        XCTAssertNil(sut.uiState.importedBackup)
        XCTAssertNil(OnboardingImportedBackupStore(preferences: preferences).load())
    }

    // MARK: - Persistence

    func testTheRestoreSurvivesARelaunchAndEndsWithTheOnboarding() async throws {
        let first = makeSUT()
        await first.start()
        await first.backupImportDidClose(try await restored([northwind], profile: "support"))
        XCTAssertEqual(OnboardingImportedBackupStore(preferences: preferences).load()?.accountIds, ["acc-nw"])

        let relaunched = makeSUT()
        await relaunched.start()
        XCTAssertEqual(relaunched.uiState.importedAccountRows(for: .stores).map(\.id), ["acc-nw"])
        XCTAssertEqual(relaunched.uiState.profile, .support)
        XCTAssertEqual(relaunched.uiState.importedAccountRows(for: .stores).first?.syncStatus, .synced, "no new sync on resume")

        await relaunched.skip() // welcome → profile
        await relaunched.skip() // profile
        await relaunched.skip() // code
        await relaunched.skip() // stores
        await relaunched.skip() // growth
        await relaunched.skip() // projects
        await relaunched.secondary() // app lock: Not now
        XCTAssertNotNil(relaunched.uiState.completion)
        XCTAssertNil(OnboardingImportedBackupStore(preferences: preferences).load())
    }

    func testASecondRestoreAddsToTheFirst() {
        let first = OnboardingImportedBackup(accountIds: ["a"], projectIds: [], profile: "developer", turnedOnAppLock: true)
        let second = OnboardingImportedBackup(accountIds: ["a", "b"], projectIds: [], profile: nil, turnedOnAppLock: false)

        let merged = first.merged(with: second)

        XCTAssertEqual(merged.accountIds, ["a", "b"])
        XCTAssertEqual(merged.profile, "developer")
        XCTAssertTrue(merged.turnedOnAppLock)
    }
}

@MainActor
final class RecordingBackupImportRequester: BackupImportRequesting {
    private(set) var sources: [BackupImportSource] = []
    func present(source: BackupImportSource) { sources.append(source) }
}
