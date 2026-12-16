import XCTest
import StackProtocols
@testable import StackConnect

/// Where the StackConnect Push pages sit in the onboarding (flag
/// `pushOnboarding`): after Projects, before the app lock, once.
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

    private func makeSUT(pushFlag: Bool = true, supportedOS: Bool = true) -> OnboardingFlowViewModel {
        OnboardingFlowViewModel(
            storage: storage,
            preferences: MockKeyStorable(),
            homePreset: RecordingHomePreset(),
            featureFlags: .testing([.googlePlayAccounts: true, .projects: true, .pushOnboarding: pushFlag]),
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

    // MARK: Flag

    func testTheFlagIsRemoteAndOffByDefault() {
        XCTAssertEqual(FeatureFlag.pushOnboarding.rawValue, "featureFlag.pushOnboarding")
        XCTAssertEqual(FeatureFlag.pushOnboarding.remoteConfigKey, "push_onboarding_enabled")
        XCTAssertFalse(FeatureFlag.pushOnboarding.defaultValue)
        XCTAssertFalse(FeatureFlags.testing([:]).isEnabled(.pushOnboarding))
    }

    func testTheRemoteValueRevealsTheFlagAndNoParameterKeepsItOff() {
        let suite = "OnboardingPushStepTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let revealed = FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues(values: ["push_onboarding_enabled": true]))
        XCTAssertTrue(revealed.isEnabled(.pushOnboarding))

        let noParameter = FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues())
        XCTAssertFalse(noParameter.isEnabled(.pushOnboarding))
    }

    func testAStoredValueWinsOverTheRemoteOne() {
        let suite = "OnboardingPushStepTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: FeatureFlag.pushOnboarding.rawValue)

        let flags = FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues(values: ["push_onboarding_enabled": true]))

        XCTAssertFalse(flags.isEnabled(.pushOnboarding))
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

    func testThePushPagesAreLeftOutWithoutTheFlagTheOSOrAnAccount() async throws {
        // Flag OFF.
        try await saveAccounts([.apple])
        var sut = makeSUT(pushFlag: false)
        await advanceToProjects(sut)
        XCTAssertFalse(sut.uiState.progressSteps.contains(.push))
        await sut.secondary()
        XCTAssertEqual(sut.uiState.completion, .finished)
        XCTAssertEqual(completedEvent?.parameters["push"], .string("skipped"))

        // iOS before 17.2.
        sut = makeSUT(supportedOS: false)
        await advanceToProjects(sut)
        XCTAssertFalse(sut.uiState.offersPush)
        await sut.secondary()
        XCTAssertEqual(sut.uiState.completion, .finished)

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
