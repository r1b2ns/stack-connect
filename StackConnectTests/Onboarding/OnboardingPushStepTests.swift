import XCTest
import StackProtocols
@testable import StackConnect

/// Where the StackConnect Push pages sit in the onboarding (no feature flag:
/// iOS 17.2+ and an account connected): after Projects, before the app lock,
/// once.
@MainActor
final class OnboardingPushStepTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var analytics: MockAnalyticsTracker!
    private var lockAuthenticator: MockDeviceOwnerAuthenticator!
    private var lockPreferences: AppLockPreferences!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        analytics = MockAnalyticsTracker()
        lockAuthenticator = MockDeviceOwnerAuthenticator()
        lockAuthenticator.canAuthenticate = false
        lockPreferences = AppLockPreferences(storage: MockKeyStorable())
    }

    override func tearDown() async throws {
        storage = nil
        analytics = nil
        lockAuthenticator = nil
        lockPreferences = nil
        try await super.tearDown()
    }

    private func makeSUT(
        flags: FeatureFlags = .testing([.googlePlayAccounts: true, .projects: true]),
        supportedOS: Bool = true
    ) -> OnboardingFlowViewModel {
        OnboardingFlowViewModel(
            storage: storage,
            preferences: MockKeyStorable(),
            homePreset: RecordingHomePreset(),
            featureFlags: flags,
            analytics: analytics,
            userProperties: analytics,
            accountSync: StubOnboardingAccountSync(),
            projectStore: StackProjectStore(storage: storage, notificationCenter: NotificationCenter()),
            inventoryLoader: StubStackProjectInventoryLoader(StackProjectInventory()),
            firebaseProjects: nil,
            firebaseApps: StubFirebaseAppsLoader(),
            appLock: AppLockSwitch(preferences: lockPreferences, lock: MockAppLock(), authenticator: lockAuthenticator),
            isPushOnboardingSupported: supportedOS,
            appLockConfirmationDelay: .zero
        )
    }

    private func saveAccounts(_ providers: [ProviderType]) async throws {
        for (index, provider) in providers.enumerated() {
            let account = AccountModel(id: "acc\(index)", name: "Account \(index)", providerType: provider)
            try await storage.save(account, id: account.id)
        }
    }

    /// Welcome skipped, `profile` picked, every connect loop skipped: Projects.
    private func advanceToProjects(_ sut: OnboardingFlowViewModel, profile: OnboardingProfile = .developer) async {
        await sut.start()
        await sut.skip()
        sut.selectProfile(profile)
        await sut.primary()
        await sut.skip(); await sut.skip(); await sut.skip()
        XCTAssertEqual(sut.uiState.step, .projectsIntro)
    }

    private var completedEvent: AnalyticsEvent? {
        analytics.trackedEvents.last {
            $0.name == AnalyticsEventName.action && $0.parameters[AnalyticsParameterKey.actionName] == .string("onboarding_completed")
        }
    }

    // MARK: No flag

    /// Regression: the push pages are no longer behind a feature flag. With
    /// no flag set at all, a supported OS and an account, they are offered.
    func testThePushPagesAreOfferedWithNoFlagSet() async throws {
        try await saveAccounts([.apple])
        let sut = makeSUT(flags: .testing([:]))
        await sut.start()
        await sut.skip()
        sut.selectProfile(.developer)
        await sut.primary()
        while case .connect = sut.uiState.step { await sut.skip() }

        XCTAssertTrue(sut.uiState.offersPush)
        XCTAssertTrue(sut.uiState.showsPush)
        XCTAssertEqual(sut.uiState.progressSteps.last, .push)
        XCTAssertEqual(sut.uiState.step, .push)
    }

    /// Regression: with Projects on and no push flag, the push step comes
    /// right after Projects.
    func testThePushStepFollowsProjectsWithoutAPushFlag() async throws {
        try await saveAccounts([.github])
        let sut = makeSUT()
        await advanceToProjects(sut)

        let steps = sut.uiState.progressSteps
        let projects = try XCTUnwrap(steps.firstIndex(of: .projectsIntro))
        XCTAssertEqual(steps[projects + 1], .push)
    }

    func testAnUnsupportedOSLeavesThePushStepOut() async throws {
        try await saveAccounts([.apple])
        let sut = makeSUT(flags: .testing([:]), supportedOS: false)
        await sut.start()

        XCTAssertFalse(sut.uiState.offersPush)
        XCTAssertFalse(sut.uiState.progressSteps.contains(.push))
    }

    // MARK: Placement

    func testThePushPagesFollowProjectsWhenOffered() async throws {
        try await saveAccounts([.apple])
        let sut = makeSUT()
        await advanceToProjects(sut)
        XCTAssertTrue(sut.uiState.showsPush)
        XCTAssertEqual(sut.uiState.progressSteps.last, .push, "Last without the app lock")

        await sut.secondary() // Maybe later

        XCTAssertEqual(sut.uiState.step, .push)
        XCTAssertNil(sut.uiState.completion)
        XCTAssertEqual(sut.uiState.pendingCompletion, .finished)
        XCTAssertFalse(sut.uiState.canSkip, "The push pages have no Skip")
        XCTAssertFalse(sut.uiState.canGoBack)
        XCTAssertFalse(analytics.trackedEvents.contains { $0.parameters["screen_name"] == .string("onboarding_push") },
                       "The push pages report their own screens")
    }

    func testThePushPagesComeBeforeTheAppLock() async throws {
        lockAuthenticator.canAuthenticate = true
        try await saveAccounts([.github])
        let sut = makeSUT()
        await advanceToProjects(sut)
        XCTAssertEqual(Array(sut.uiState.progressSteps.suffix(2)), [.push, .appLock])

        await sut.secondary()
        XCTAssertEqual(sut.uiState.step, .push)

        sut.pushDidFinish(.declined)

        XCTAssertEqual(sut.uiState.step, .appLock)
        XCTAssertEqual(sut.uiState.pushResult, .declined)
        XCTAssertEqual(sut.uiState.pendingCompletion, .finished)

        await sut.secondary() // Not now
        XCTAssertEqual(sut.uiState.completion, .finished)
        XCTAssertEqual(completedEvent?.parameters["push"], .string("declined"))
    }

    func testEndingThePushPagesWithoutTheAppLockEndsTheOnboarding() async throws {
        try await saveAccounts([.apple, .github])
        let sut = makeSUT()
        await advanceToProjects(sut)
        await sut.secondary()

        sut.pushDidFinish(.subscribed)
        sut.pushDidFinish(.declined) // a second call is ignored

        XCTAssertEqual(sut.uiState.completion, .finished)
        XCTAssertEqual(sut.uiState.pushResult, .subscribed)
        XCTAssertEqual(completedEvent?.parameters["push"], .string("subscribed"))
    }

    func testThePushPagesAreLeftOutWithoutTheOSOrAnAccount() async throws {
        // iOS before 17.2.
        try await saveAccounts([.apple])
        var sut = makeSUT(supportedOS: false)
        await advanceToProjects(sut)
        XCTAssertFalse(sut.uiState.offersPush)
        XCTAssertFalse(sut.uiState.progressSteps.contains(.push))
        await sut.secondary()
        XCTAssertEqual(sut.uiState.completion, .finished)
        XCTAssertEqual(completedEvent?.parameters["push"], .string("skipped"))

        // No account: nothing to alert about.
        storage = MockPersistentStorable()
        sut = makeSUT()
        await advanceToProjects(sut)
        XCTAssertTrue(sut.uiState.offersPush)
        XCTAssertFalse(sut.uiState.showsPush)
        await sut.primary() // Go to Home
        XCTAssertEqual(sut.uiState.completion, .noAccounts)
    }

    func testPushDidFinishIsIgnoredOutsideThePushStep() async throws {
        try await saveAccounts([.apple])
        let sut = makeSUT()
        await advanceToProjects(sut)

        sut.pushDidFinish(.subscribed)

        XCTAssertEqual(sut.uiState.step, .projectsIntro)
        XCTAssertNil(sut.uiState.pushResult)
    }

    // MARK: Context

    func testThePushContextCarriesTheProfileTheAccountsAndTheLastProject() async throws {
        try await saveAccounts([.apple, .firebase])
        let sut = makeSUT()
        await advanceToProjects(sut, profile: .marketing)
        let items: [StackProjectItem] = [.appStoreApp(accountId: "acc0", appId: "1")]
        sut.uiState.createdProjects = [
            OnboardingCreatedProject(id: UUID(), name: "Old", color: .blue, itemCount: 0),
            OnboardingCreatedProject(id: UUID(), name: "Checkout", color: .green, itemCount: 1, items: items)
        ]

        let context = sut.uiState.pushContext

        XCTAssertEqual(context.profile, .marketing)
        XCTAssertEqual(context.connected, .stores)
        XCTAssertEqual(context.project, PushOnboardingProject(name: "Checkout", items: items))
    }

    func testASkippedProfileIsOther() {
        XCTAssertEqual(PushOnboardingContext(profile: nil, connected: .code).profile, .other)
    }

    func testConnectedAccountsFollowTheProviders() {
        XCTAssertEqual(PushConnectedAccounts.from([]), .stores)
        XCTAssertEqual(PushConnectedAccounts.from([.firebase]), .stores)
        XCTAssertEqual(PushConnectedAccounts.from([.apple, .googlePlay]), .stores)
        XCTAssertEqual(PushConnectedAccounts.from([.github, .firebase]), .code)
        XCTAssertEqual(PushConnectedAccounts.from([.gitlab, .apple]), .both)
        XCTAssertEqual(PushConnectedAccounts.from([.azureDevOps, .googlePlay, .github]), .both)
    }
}
