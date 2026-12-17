import XCTest
import StackProtocols
@testable import StackConnect

/// The onboarding's step timing, abandon and error events
/// (`docs/plans/onboarding-analytics.md` §7: E1–E8, E12):
/// `onboarding_started`, `onboarding_step_exit`, `onboarding_backgrounded`,
/// `onboarding_resumed`, `onboarding_abandoned`, the inline `error_shown`s,
/// the sync failure's reason, `onboarding_sync_retry` and the connect loop's
/// providers.
@MainActor
final class OnboardingAnalyticsEventsTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var preferences: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var accountSync: StubOnboardingAccountSync!
    private var lockAuthenticator: MockDeviceOwnerAuthenticator!
    private var lockPreferences: AppLockPreferences!
    private var clock: Date!
    private var isAfterReset = false

    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let octo = AccountModel(id: "gh1", name: "Octo", providerType: .github, authMethod: .accessToken)

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        preferences = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        accountSync = StubOnboardingAccountSync()
        lockAuthenticator = MockDeviceOwnerAuthenticator()
        lockAuthenticator.canAuthenticate = false
        lockPreferences = AppLockPreferences(storage: MockKeyStorable())
        clock = start
        isAfterReset = false
    }

    override func tearDown() async throws {
        storage = nil
        preferences = nil
        analytics = nil
        accountSync = nil
        lockAuthenticator = nil
        lockPreferences = nil
        clock = nil
        try await super.tearDown()
    }

    /// Code hosts and Google Play ON; Projects ON unless told otherwise; no
    /// push pages (an older iOS), no app lock unless `offerAppLock()`.
    private func makeSUT(flags: [FeatureFlag: Bool] = [:]) -> OnboardingFlowViewModel {
        var values: [FeatureFlag: Bool] = [.googlePlayAccounts: true, .projects: true]
        values.merge(flags) { _, new in new }
        return OnboardingFlowViewModel(
            storage: storage,
            preferences: preferences,
            homePreset: RecordingHomePreset(),
            featureFlags: .testing(values),
            analytics: analytics,
            userProperties: analytics,
            accountSync: accountSync,
            projectStore: StackProjectStore(storage: storage, notificationCenter: NotificationCenter()),
            inventoryLoader: StubStackProjectInventoryLoader(StackProjectInventory()),
            firebaseProjects: nil,
            firebaseApps: StubFirebaseAppsLoader(),
            appLock: AppLockSwitch(preferences: lockPreferences, lock: MockAppLock(), authenticator: lockAuthenticator),
            isPushOnboardingSupported: false,
            appLockConfirmationDelay: .zero,
            isAfterReset: { [unowned self] in self.isAfterReset },
            now: { [unowned self] in self.clock }
        )
    }

    private func advance(_ seconds: TimeInterval) {
        clock = clock.addingTimeInterval(seconds)
    }

    private func offerAppLock() {
        lockAuthenticator.canAuthenticate = true
        lockAuthenticator.biometry = .faceID
    }

    // MARK: Event helpers

    private func actions(_ action: AnalyticsAction) -> [AnalyticsEvent] {
        analytics.trackedEvents.filter {
            $0.name == AnalyticsEventName.action && $0.parameters[AnalyticsParameterKey.actionName] == .string(action.rawValue)
        }
    }

    private func taps(_ button: AnalyticsButton) -> [AnalyticsEvent] {
        analytics.trackedEvents.filter {
            $0.name == AnalyticsEventName.buttonTap && $0.parameters[AnalyticsParameterKey.buttonName] == .string(button.rawValue)
        }
    }

    private var stepExits: [AnalyticsEvent] { actions(.onboardingStepExit) }

    private var errorsShown: [AnalyticsEvent] {
        analytics.trackedEvents.filter { $0.name == AnalyticsEventName.errorShown }
    }

    private var storedMarker: OnboardingSessionMarker? {
        OnboardingSessionStore(preferences: preferences).load()
    }

    /// Welcome → profile (picked) → first connect loop (Code).
    private func advanceToConnect(_ sut: OnboardingFlowViewModel) async {
        await sut.start()
        await sut.skip()
        sut.selectProfile(.developer)
        await sut.primary()
        XCTAssertEqual(sut.uiState.step, .connect(.code))
    }

    private func connectAccount(_ sut: OnboardingFlowViewModel, _ account: AccountModel) async throws {
        _ = sut.connect(account.providerType)
        try await storage.save(account, id: account.id)
        await sut.wizardDidClose()
        for task in sut.syncTasks { await task.value }
    }

    // MARK: E1 onboarding_started

    func testStartSendsOnboardingStartedOnce() async {
        offerAppLock()
        let sut = makeSUT()

        await sut.start()
        await sut.start()

        XCTAssertEqual(actions(.onboardingStarted).count, 1)
        XCTAssertEqual(actions(.onboardingStarted).first?.parameters, [
            "action_name": .string("onboarding_started"),
            "entry": .string("first_launch"),
            "offers_push": .bool(false),
            "offers_app_lock": .bool(true),
            "projects_enabled": .bool(true),
            "connect_steps": .int(sut.uiState.connectSteps.count)
        ])
        XCTAssertFalse(sut.uiState.connectSteps.isEmpty)
    }

    func testStartedEntryIsResetAfterDeleteAllAccounts() async {
        isAfterReset = true
        let sut = makeSUT(flags: [.projects: false])
        await sut.start()

        XCTAssertEqual(actions(.onboardingStarted).first?.parameters["entry"], .string("reset"))
        XCTAssertEqual(actions(.onboardingStarted).first?.parameters["projects_enabled"], .bool(false))
    }

    func testEntryRule() {
        XCTAssertEqual(OnboardingEntry.resolve(hasStoredMarker: true, isAfterReset: true), .resumed)
        XCTAssertEqual(OnboardingEntry.resolve(hasStoredMarker: false, isAfterReset: true), .reset)
        XCTAssertEqual(OnboardingEntry.resolve(hasStoredMarker: false, isAfterReset: false), .firstLaunch)
    }

    // MARK: E2 onboarding_step_exit

    func testNextBackSwipeAndSkipAreAttributedWithTheirDuration() async {
        let sut = makeSUT()
        await sut.start()

        advance(12)
        await sut.primary() // Next: welcome 1 → 2
        XCTAssertEqual(stepExits.last?.parameters, [
            "action_name": .string("onboarding_step_exit"),
            "screen_name": .string("onboarding_welcome"),
            "step": .string("onboarding_welcome"),
            "page": .int(1),
            "step_index": .int(1),
            "exit": .string("next"),
            "step_duration_s": .int(12),
            "duration_bucket": .string("5_15s")
        ])

        advance(2)
        sut.back() // welcome 2 → 1
        XCTAssertEqual(stepExits.last?.parameters["exit"], .string("back"))
        XCTAssertEqual(stepExits.last?.parameters["page"], .int(2))
        XCTAssertEqual(stepExits.last?.parameters["step_index"], .int(2))
        XCTAssertEqual(stepExits.last?.parameters["step_duration_s"], .int(2))

        advance(1)
        sut.swipeToWelcomePage(2)
        XCTAssertEqual(stepExits.last?.parameters["exit"], .string("swipe"))
        XCTAssertEqual(stepExits.last?.parameters["page"], .int(1))
        XCTAssertEqual(stepExits.last?.parameters["step_index"], .int(3))

        advance(40)
        await sut.skip() // welcome → profile
        XCTAssertEqual(stepExits.last?.parameters["exit"], .string("skip"))
        XCTAssertEqual(stepExits.last?.parameters["step_duration_s"], .int(40))
        XCTAssertEqual(stepExits.last?.parameters["duration_bucket"], .string("30_60s"))
        XCTAssertEqual(stepExits.count, 4, "One exit per step left")
        XCTAssertEqual(sut.uiState.step, .profile)
    }

    func testAConnectLoopExitCarriesItsCategory() async {
        let sut = makeSUT()
        await advanceToConnect(sut)

        advance(3)
        await sut.skip()

        XCTAssertEqual(stepExits.last?.parameters["step"], .string("onboarding_connect"))
        XCTAssertEqual(stepExits.last?.parameters["category"], .string("code"))
        XCTAssertEqual(stepExits.last?.parameters["exit"], .string("skip"))
        XCTAssertEqual(stepExits.last?.parameters["step_duration_s"], .int(3))
    }

    func testTheStepDurationIsCappedAtAnHour() async {
        let sut = makeSUT()
        await sut.start()

        advance(5000)
        await sut.primary()

        XCTAssertEqual(stepExits.last?.parameters["step_duration_s"], .int(AnalyticsStepTiming.maxSeconds))
        XCTAssertEqual(stepExits.last?.parameters["duration_bucket"], .string("over_60s"))
    }

    func testTheWizardLeavesTheStepAndItsReturnEntersItAgain() async throws {
        let sut = makeSUT()
        await advanceToConnect(sut)

        advance(4)
        _ = sut.connect(.github)
        XCTAssertEqual(stepExits.last?.parameters["exit"], .string("wizard"))
        XCTAssertEqual(stepExits.last?.parameters["step_duration_s"], .int(4))
        let wizardIndex = stepExits.last?.parameters["step_index"]

        advance(100) // in the wizard
        try await storage.save(octo, id: octo.id)
        await sut.wizardDidClose()
        for task in sut.syncTasks { await task.value }

        advance(6)
        await sut.primary() // Continue
        XCTAssertEqual(stepExits.last?.parameters["exit"], .string("next"))
        XCTAssertEqual(stepExits.last?.parameters["step_duration_s"], .int(6), "Time in the wizard is not the step's")
        if case .int(let index)? = wizardIndex {
            XCTAssertEqual(stepExits.last?.parameters["step_index"], .int(index + 1), "The return is a new entry")
        } else {
            XCTFail("step_index")
        }
    }

    func testTheLastStepIsLeftCompletedAndTheMarkerCleared() async {
        let sut = makeSUT(flags: [.projects: false])
        await advanceToConnect(sut)
        XCTAssertNotNil(storedMarker)

        await sut.skip(); await sut.skip() // code, stores
        advance(7)
        await sut.skip() // growth: the last step

        XCTAssertEqual(sut.uiState.completion, .noAccounts)
        XCTAssertEqual(stepExits.last?.parameters["exit"], .string("completed"))
        XCTAssertEqual(stepExits.last?.parameters["category"], .string("growth"))
        XCTAssertEqual(stepExits.last?.parameters["step_duration_s"], .int(7))
        XCTAssertNil(storedMarker, "A completed onboarding leaves no trace")
        let exitIndex = analytics.trackedEvents.lastIndex { $0 == stepExits.last }
        let completedIndex = analytics.trackedEvents.lastIndex { $0 == actions(.onboardingCompleted).last }
        XCTAssertLessThan(exitIndex ?? .max, completedIndex ?? .min, "The exit comes before onboarding_completed")
    }

    func testAStepLeftForTheAppLockKeepsItsReasonThenTheAppLockCompletes() async {
        offerAppLock()
        let sut = makeSUT(flags: [.projects: false])
        await advanceToConnect(sut)
        await sut.skip(); await sut.skip(); await sut.skip()
        XCTAssertEqual(sut.uiState.step, .appLock)
        XCTAssertEqual(stepExits.last?.parameters["exit"], .string("skip"), "Skip on the last loop, the app lock next")

        await sut.secondary() // Not now
        XCTAssertEqual(stepExits.last?.parameters["step"], .string("onboarding_app_lock"))
        XCTAssertEqual(stepExits.last?.parameters["exit"], .string("completed"))
    }

    // MARK: E3 / E4 background and return

    func testBackgroundAndReturn() async {
        let sut = makeSUT()
        await sut.start()
        advance(20)
        await sut.primary()
        advance(30)

        sut.appDidEnterBackground()
        sut.appDidEnterBackground() // no second report

        XCTAssertEqual(actions(.onboardingBackgrounded).count, 1)
        XCTAssertEqual(actions(.onboardingBackgrounded).first?.parameters, [
            "action_name": .string("onboarding_backgrounded"),
            "screen_name": .string("onboarding_welcome"),
            "step": .string("onboarding_welcome"),
            "step_duration_s": .int(30),
            "total_duration_s": .int(50),
            "in_wizard": .bool(false)
        ])
        XCTAssertEqual(storedMarker?.wasBackgrounded, true)

        advance(300)
        sut.appDidBecomeActive()
        sut.appDidBecomeActive() // no second report

        XCTAssertEqual(actions(.onboardingResumed).count, 1)
        XCTAssertEqual(actions(.onboardingResumed).first?.parameters["step"], .string("onboarding_welcome"))
        XCTAssertEqual(actions(.onboardingResumed).first?.parameters["away_bucket"], .string("1_10m"))
        XCTAssertEqual(storedMarker?.wasBackgrounded, false)
    }

    func testBackgroundInTheWizardSaysSo() async {
        let sut = makeSUT()
        await advanceToConnect(sut)
        _ = sut.connect(.github)

        sut.appDidEnterBackground()

        XCTAssertEqual(actions(.onboardingBackgrounded).first?.parameters["in_wizard"], .bool(true))
        XCTAssertEqual(actions(.onboardingBackgrounded).first?.parameters["step"], .string("onboarding_connect"))
    }

    func testNothingIsReportedBeforeTheStartNorAfterTheEnd() async {
        let sut = makeSUT(flags: [.projects: false])
        sut.appDidEnterBackground()
        sut.appDidBecomeActive()
        XCTAssertTrue(actions(.onboardingBackgrounded).isEmpty)

        await advanceToConnect(sut)
        await sut.skip(); await sut.skip(); await sut.skip()
        XCTAssertNotNil(sut.uiState.completion)
        sut.appDidEnterBackground()
        XCTAssertTrue(actions(.onboardingBackgrounded).isEmpty)
    }

    func testAwayBuckets() {
        XCTAssertEqual(AnalyticsAwayBucket(seconds: 59), .under1m)
        XCTAssertEqual(AnalyticsAwayBucket(seconds: 60), .from1To10m)
        XCTAssertEqual(AnalyticsAwayBucket(seconds: 599), .from1To10m)
        XCTAssertEqual(AnalyticsAwayBucket(seconds: 600), .from10To60m)
        XCTAssertEqual(AnalyticsAwayBucket(seconds: 3600), .over1h)
    }

    // MARK: E5 onboarding_abandoned

    func testALaunchWithAStoredMarkerReportsTheAbandonOnce() async {
        OnboardingSessionStore(preferences: preferences).save(OnboardingSessionMarker(
            step: "onboarding_connect",
            stepEnteredAt: start.addingTimeInterval(-40),
            startedAt: start.addingTimeInterval(-100),
            lastSeenAt: start.addingTimeInterval(-10),
            wasBackgrounded: true
        ))
        // Relaunched a day later.
        clock = start.addingTimeInterval(86_400)
        let sut = makeSUT()

        await sut.start()
        await sut.start()

        XCTAssertEqual(actions(.onboardingAbandoned).count, 1)
        XCTAssertEqual(actions(.onboardingAbandoned).first?.parameters, [
            "action_name": .string("onboarding_abandoned"),
            "last_step": .string("onboarding_connect"),
            "last_step_duration_bucket": .string("30_60s"),
            "total_duration_bucket": .string("over_60s"),
            "step_duration_s": .int(30),
            "total_duration_s": .int(90),
            "was_backgrounded": .bool(true),
            "since_bucket": .string("over_1h")
        ])
        XCTAssertEqual(actions(.onboardingStarted).first?.parameters["entry"], .string("resumed"))
        XCTAssertEqual(storedMarker?.step, "onboarding_welcome", "Replaced by this onboarding's own")
        XCTAssertEqual(storedMarker?.startedAt, clock)

        // The next launch reports this onboarding's own abandon, not the first one again.
        analytics = MockAnalyticsTracker()
        let relaunch = makeSUT()
        await relaunch.start()
        XCTAssertEqual(actions(.onboardingAbandoned).count, 1)
        XCTAssertEqual(actions(.onboardingAbandoned).first?.parameters["last_step"], .string("onboarding_welcome"))
        XCTAssertEqual(actions(.onboardingAbandoned).first?.parameters["was_backgrounded"], .bool(false))
    }

    func testAKillMidwayIsReportedOnTheNextLaunch() async {
        let first = makeSUT()
        await advanceToConnect(first)
        advance(25)
        first.appDidEnterBackground()
        // Killed in the background; relaunched 5 minutes later.
        analytics = MockAnalyticsTracker()
        advance(300)

        let relaunch = makeSUT()
        await relaunch.start()

        let abandoned = actions(.onboardingAbandoned).first
        XCTAssertEqual(abandoned?.parameters["last_step"], .string("onboarding_connect"))
        XCTAssertEqual(abandoned?.parameters["was_backgrounded"], .bool(true))
        XCTAssertEqual(abandoned?.parameters["step_duration_s"], .int(25))
        XCTAssertEqual(abandoned?.parameters["since_bucket"], .string("1_10m"))
    }

    func testNoAbandonAfterACompletedOnboarding() async {
        let first = makeSUT(flags: [.projects: false])
        await advanceToConnect(first)
        await first.skip(); await first.skip(); await first.skip()
        XCTAssertNotNil(first.uiState.completion)

        analytics = MockAnalyticsTracker()
        let next = makeSUT()
        await next.start()

        XCTAssertTrue(actions(.onboardingAbandoned).isEmpty)
        XCTAssertEqual(actions(.onboardingStarted).first?.parameters["entry"], .string("first_launch"))
    }

    func testAnUnreadableMarkerIsDroppedSilently() async {
        preferences.set(Data("not json".utf8), forKey: OnboardingSessionStore.storageKey)
        let sut = makeSUT()
        await sut.start()

        XCTAssertTrue(actions(.onboardingAbandoned).isEmpty)
        XCTAssertEqual(actions(.onboardingStarted).first?.parameters["entry"], .string("first_launch"))
    }

    // MARK: E6 / E7 / E8 sync failure, retry

    func testASyncFailureCarriesItsReasonAndShowsAnError() async throws {
        accountSync.succeeds = false
        accountSync.failure = AnalyticsFailure(category: .invalidCredentials)
        accountSync.failedCount = 2
        let sut = makeSUT()
        await advanceToConnect(sut)

        try await connectAccount(sut, octo)

        let synced = actions(.onboardingAccountSynced).last
        XCTAssertEqual(synced?.parameters["result"], .string("failure"))
        XCTAssertEqual(synced?.parameters["error_category"], .string("invalid_credentials"))
        XCTAssertEqual(synced?.parameters["failed_count"], .int(2))
        XCTAssertEqual(errorsShown.last?.parameters, [
            "screen_name": .string("onboarding_connect"),
            "presentation": .string("inline"),
            "error_category": .string("invalid_credentials")
        ])
    }

    func testASuccessfulSyncHasNoErrorParameters() async throws {
        let sut = makeSUT()
        await advanceToConnect(sut)
        try await connectAccount(sut, octo)

        let synced = actions(.onboardingAccountSynced).last
        XCTAssertEqual(synced?.parameters["result"], .string("success"))
        XCTAssertNil(synced?.parameters["error_category"])
        XCTAssertNil(synced?.parameters["failed_count"])
        XCTAssertTrue(errorsShown.isEmpty)
    }

    func testRetryIsTrackedWithItsAttempts() async throws {
        accountSync.succeeds = false
        let sut = makeSUT()
        await advanceToConnect(sut)
        try await connectAccount(sut, octo)

        sut.retrySync(accountId: octo.id)
        for task in sut.syncTasks { await task.value }
        sut.retrySync(accountId: octo.id)
        for task in sut.syncTasks { await task.value }

        XCTAssertEqual(taps(.onboardingSyncRetry).map { $0.parameters["attempts"] }, [.string("1"), .string("2")])
        XCTAssertEqual(taps(.onboardingSyncRetry).first?.parameters["kind"], .string("github"))
        XCTAssertEqual(taps(.onboardingSyncRetry).first?.parameters["screen_name"], .string("onboarding_connect"))
        XCTAssertEqual(errorsShown.count, 3, "Each failed sync shows the row's error again")
    }

    func testLiveSyncResultReadsTheRunState() {
        XCTAssertEqual(LiveOnboardingAccountSync.result(of: SyncState()), .success)

        var failed = SyncState()
        failed.lastRunFailedAccountCount = 1
        failed.lastRunErrorCategory = .forbidden
        XCTAssertEqual(LiveOnboardingAccountSync.result(of: failed), .failed(AnalyticsFailure(category: .forbidden), failedCount: 1))

        var runFailed = SyncState()
        runFailed.lastError = "Couldn't load the accounts"
        let result = LiveOnboardingAccountSync.result(of: runFailed)
        XCTAssertFalse(result.succeeded)
        XCTAssertEqual(result.failure?.category, .unknown, "No category recorded: unknown, never the message")
        XCTAssertEqual(result.analyticsParameters, ["error_category": .string("unknown"), "failed_count": .int(0)])
    }

    // MARK: E6 app lock message

    func testTheAppLockMessagesAreReportedAsShown() async {
        offerAppLock()
        lockAuthenticator.succeeds = false
        let sut = makeSUT(flags: [.projects: false])
        await advanceToConnect(sut)
        await sut.skip(); await sut.skip(); await sut.skip()
        XCTAssertEqual(sut.uiState.step, .appLock)

        await sut.primary() // cancelled
        lockAuthenticator.declinedOutcome = .failed
        await sut.primary() // failed

        XCTAssertEqual(errorsShown.map { $0.parameters["reason"] }, [.string("cancelled"), .string("failed")])
        XCTAssertEqual(errorsShown.map { $0.parameters["error_category"] }, [nil, .string("unknown")])
        XCTAssertTrue(errorsShown.allSatisfy { $0.parameters["screen_name"] == .string("onboarding_app_lock") })
        XCTAssertTrue(errorsShown.allSatisfy { $0.parameters["presentation"] == .string("inline") })
    }

    // MARK: E12 connect loop providers

    func testTheConnectLoopScreenSaysWhatItOffersAndHolds() async throws {
        let sut = makeSUT()
        await advanceToConnect(sut)

        let connect = analytics.trackedEvents.last { $0.name == AnalyticsEventName.screenView }
        let offered = sut.uiState.providers(for: .code).map(\.onboardingAnalyticsValue).joined(separator: ",")
        XCTAssertEqual(connect?.parameters["providers"], .string(offered))
        XCTAssertTrue(offered.contains("github"))
        XCTAssertEqual(connect?.parameters["account_count"], .int(0))

        try await connectAccount(sut, octo)
        let returning = analytics.trackedEvents.last { $0.name == AnalyticsEventName.screenView }
        XCTAssertEqual(returning?.parameters["returning"], .bool(true))
        XCTAssertEqual(returning?.parameters["account_count"], .int(1))
    }
}
