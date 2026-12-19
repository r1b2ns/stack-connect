import Combine
import XCTest
@testable import StackConnect

/// The root launch prompts moved behind the center keep their rules.
@MainActor
final class LaunchNoticeProvidersTests: XCTestCase {

    private let suiteName = "LaunchNoticeProvidersTests.\(UUID().uuidString)"
    private lazy var defaults: UserDefaults = UserDefaults(suiteName: suiteName) ?? .standard
    private var scene: LaunchNoticeTestScene!

    override func setUp() async throws {
        try await super.setUp()
        scene = LaunchNoticeTestScene()
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        scene = nil
        try await super.tearDown()
    }

    private func activeCenter(_ providers: [any LaunchNoticeProviding]) async -> LaunchNoticeCenter {
        let center = scene.makeCenter()
        providers.forEach(center.register)
        center.sceneDidBecomeActive()
        await center.waitUntilIdle()
        return center
    }

    private var releaseNotes: ReleaseNotes {
        ReleaseNotes(version: "9.9.9", title: nil, highlights: [])
    }

    // MARK: - Onboarding

    private func makeOnboarding(isPending: Bool, isFakeDataMode: Bool = false,
                                resets: PassthroughSubject<Void, Never> = PassthroughSubject(),
                                pushStore: InMemoryPushUpdatePromptStore = InMemoryPushUpdatePromptStore()) -> OnboardingLaunchNotice {
        OnboardingLaunchNotice(
            isPending: isPending,
            defaults: defaults,
            releaseNotesPresenter: ReleaseNotesPresenter(defaults: defaults, currentVersion: "9.9.9"),
            pushUpdatePrompt: pushStore,
            isFakeDataMode: isFakeDataMode,
            resets: resets.eraseToAnyPublisher()
        )
    }

    func testOnboardingShowsFullScreenWhenPending() async {
        let onboarding = makeOnboarding(isPending: true)
        let center = await activeCenter([onboarding])

        XCTAssertEqual(center.current?.providerId, onboarding.id)
        XCTAssertEqual(center.current?.presentation, .fullScreenCover)
        XCTAssertFalse(onboarding.isPending)
    }

    func testOnboardingNotPendingShowsNothing() async {
        let center = await activeCenter([makeOnboarding(isPending: false)])

        XCTAssertNil(center.current)
    }

    func testOnboardingEndMarksWelcomeReleaseNotesAndPushPrompt() {
        let pushStore = InMemoryPushUpdatePromptStore()
        let onboarding = makeOnboarding(isPending: true, pushStore: pushStore)

        onboarding.markCompleted()

        XCTAssertTrue(defaults.bool(forKey: StackConnectApp.hasSeenWelcomeKey))
        XCTAssertFalse(ReleaseNotesPresenter(defaults: defaults, currentVersion: "9.9.9").shouldPresent)
        XCTAssertTrue(pushStore.hasShown)
    }

    func testOnboardingComesBackAfterAResetInTheSameLaunch() async {
        let resets = PassthroughSubject<Void, Never>()
        let notes = ReleaseNotesLaunchNotice(releaseNotes: releaseNotes, isPending: true, defaults: defaults)
        let onboarding = makeOnboarding(isPending: false, resets: resets)
        let center = await activeCenter([onboarding, notes])
        XCTAssertEqual(center.current?.providerId, notes.id)
        center.finish(center.current!, outcome: .finished)
        await center.waitUntilIdle()

        defaults.set(false, forKey: StackConnectApp.hasSeenWelcomeKey)
        resets.send()
        await center.waitUntilIdle()

        XCTAssertEqual(center.current?.providerId, onboarding.id)
    }

    func testNoOnboardingAfterAResetInFakeDataMode() async {
        let resets = PassthroughSubject<Void, Never>()
        let onboarding = makeOnboarding(isPending: false, isFakeDataMode: true, resets: resets)
        let center = await activeCenter([onboarding])

        resets.send()
        await center.waitUntilIdle()

        XCTAssertNil(center.current)
        XCTAssertFalse(onboarding.isPending)
    }

    // MARK: - Release notes

    func testReleaseNotesShowAsASheetWhenPending() async {
        let notes = ReleaseNotesLaunchNotice(releaseNotes: releaseNotes, isPending: true, defaults: defaults)
        let center = await activeCenter([notes])

        XCTAssertEqual(center.current?.providerId, notes.id)
        XCTAssertEqual(center.current?.presentation, .sheet)
    }

    func testReleaseNotesNeedNotes() async {
        let notes = ReleaseNotesLaunchNotice(releaseNotes: nil, isPending: true, defaults: defaults)

        XCTAssertFalse(notes.isPending)
        let center = await activeCenter([notes])
        XCTAssertNil(center.current)
    }

    func testReleaseNotesShowOnce() async {
        let notes = ReleaseNotesLaunchNotice(releaseNotes: releaseNotes, isPending: true, defaults: defaults)
        let center = await activeCenter([notes])
        center.finish(center.current!, outcome: .finished)
        await center.waitUntilIdle()

        center.setNeedsEvaluation()
        await center.waitUntilIdle()

        XCTAssertNil(center.current)
    }

    func testClosingTheReleaseNotesMarksThemAndTheWelcomeSeen() {
        let presenter = ReleaseNotesPresenter(defaults: defaults, currentVersion: "9.9.9")
        let notes = ReleaseNotesLaunchNotice(releaseNotes: releaseNotes, isPending: true, presenter: presenter, defaults: defaults)

        notes.markSeen()

        XCTAssertFalse(presenter.shouldPresent)
        XCTAssertTrue(defaults.bool(forKey: StackConnectApp.hasSeenWelcomeKey))
    }

    func testOnboardingAndReleaseNotesNeverShareALaunch() async {
        // Only reachable through a reset; the onboarding wins and excludes them.
        let onboarding = makeOnboarding(isPending: true)
        let notes = ReleaseNotesLaunchNotice(releaseNotes: releaseNotes, isPending: true, defaults: defaults)
        let center = await activeCenter([notes, onboarding])
        XCTAssertEqual(center.current?.providerId, onboarding.id)

        center.finish(center.current!, outcome: .finished)
        await center.waitUntilIdle()

        XCTAssertNil(center.current)
    }

    // MARK: - Push prompt after an update

    private func makePush(store: InMemoryPushUpdatePromptStore, gate: StubPushFeatureGate,
                          onboarded: Bool = true) -> PushUpdateLaunchNotice {
        PushUpdateLaunchNotice(viewModel: PushUpdatePromptViewModel(
            isEnabled: true, hasCompletedOnboarding: { onboarded }, store: store, gate: gate
        ))
    }

    func testPushPromptShowsFullScreenForANonSubscriber() async {
        let store = InMemoryPushUpdatePromptStore()
        let push = makePush(store: store, gate: StubPushFeatureGate(isSubscribed: false))
        let center = await activeCenter([push])

        XCTAssertEqual(center.current?.providerId, push.id)
        XCTAssertEqual(center.current?.presentation, .fullScreenCover)
        XCTAssertTrue(store.hasShown)
    }

    func testPushPromptRulesStayInTheViewModel() async {
        let subscribed = makePush(store: InMemoryPushUpdatePromptStore(), gate: StubPushFeatureGate(isSubscribed: true))
        let notOnboarded = makePush(store: InMemoryPushUpdatePromptStore(), gate: StubPushFeatureGate(isSubscribed: false),
                                    onboarded: false)
        let oldOS = makePush(store: InMemoryPushUpdatePromptStore(), gate: StubPushFeatureGate(isSubscribed: false, isGated: false))
        let alreadyShown = InMemoryPushUpdatePromptStore(hasShown: true)
        let shown = makePush(store: alreadyShown, gate: StubPushFeatureGate(isSubscribed: false))

        for provider in [subscribed, notOnboarded, oldOS, shown] {
            let center = await activeCenter([provider])
            XCTAssertNil(center.current)
        }
    }

    func testPushPromptNotAfterTheReleaseNotes() async {
        // §4.1: whatsNew excludes the announcement for the launch.
        let store = InMemoryPushUpdatePromptStore()
        let push = makePush(store: store, gate: StubPushFeatureGate(isSubscribed: false))
        let notes = ReleaseNotesLaunchNotice(releaseNotes: releaseNotes, isPending: true, defaults: defaults)
        let center = await activeCenter([push, notes])
        XCTAssertEqual(center.current?.providerId, notes.id)

        center.finish(center.current!, outcome: .finished)
        await center.waitUntilIdle()

        XCTAssertNil(center.current)
        XCTAssertFalse(store.hasShown, "Left for a later launch")
    }

    func testPushPromptHeldBackWhenTheSceneIsTakenWhileReading() async {
        let store = InMemoryPushUpdatePromptStore()
        let gate = BlockingStubGate(scene: scene)
        let push = PushUpdateLaunchNotice(viewModel: PushUpdatePromptViewModel(
            isEnabled: true, hasCompletedOnboarding: { true }, store: store, gate: gate
        ))

        let center = await activeCenter([push])

        XCTAssertNil(center.current)
        XCTAssertFalse(store.hasShown, "isBlocked is the center's readiness")
    }

    func testPushPromptFinishingFreesTheCenter() async {
        let push = makePush(store: InMemoryPushUpdatePromptStore(), gate: StubPushFeatureGate(isSubscribed: false))
        let center = await activeCenter([push])

        center.finish(center.current!, outcome: .finished)
        await center.waitUntilIdle()

        XCTAssertNil(center.current)
        XCTAssertFalse(center.isPresenting)
    }

    // MARK: - Apple ID sign in again

    func testAppleSessionPromptAsksForASlotAndShowsAsASheet() async {
        let viewModel = AppleSessionPromptViewModel(analytics: MockAnalyticsTracker(), center: nil)
        let provider = AppleSessionLaunchNotice(viewModel: viewModel)
        let center = await activeCenter([provider])
        XCTAssertNil(center.current)

        viewModel.sessionDidExpire(appleId: "dev@example.com", isNew: true)
        await center.waitUntilIdle()

        XCTAssertEqual(center.current?.providerId, provider.id)
        XCTAssertEqual(center.current?.presentation, .sheet)
    }

    func testAppleSessionPromptWaitsForTheReleaseNotes() async {
        let viewModel = AppleSessionPromptViewModel(analytics: MockAnalyticsTracker(), center: nil)
        let provider = AppleSessionLaunchNotice(viewModel: viewModel)
        let notes = ReleaseNotesLaunchNotice(releaseNotes: releaseNotes, isPending: true, defaults: defaults)
        let center = await activeCenter([notes, provider])

        viewModel.sessionDidExpire(appleId: "dev@example.com", isNew: true)
        await center.waitUntilIdle()
        XCTAssertEqual(center.current?.providerId, notes.id, "No more two root sheets at once")

        center.finish(center.current!, outcome: .finished)
        await center.waitUntilIdle()
        XCTAssertEqual(center.current?.providerId, provider.id)
    }

    func testAppleSessionPromptClosedByTheViewModelEndsTheNotice() async {
        let viewModel = AppleSessionPromptViewModel(analytics: MockAnalyticsTracker(), center: nil)
        let provider = AppleSessionLaunchNotice(viewModel: viewModel)
        let center = await activeCenter([provider])
        viewModel.sessionDidExpire(appleId: "dev@example.com", isNew: true)
        await center.waitUntilIdle()

        viewModel.signInFinished()
        await center.waitUntilIdle()

        XCTAssertNil(center.current)
    }

    func testSwipingTheAppleSessionPromptAwayIsNotNow() async {
        let viewModel = AppleSessionPromptViewModel(analytics: MockAnalyticsTracker(), center: nil)
        let provider = AppleSessionLaunchNotice(viewModel: viewModel)
        let center = await activeCenter([provider])
        viewModel.sessionDidExpire(appleId: "dev@example.com", isNew: true)
        await center.waitUntilIdle()

        center.finish(center.current!, outcome: .dismissed)
        await center.waitUntilIdle()
        XCTAssertNil(viewModel.uiState.prompt)

        // Snoozed for the launch, like "Not Now".
        viewModel.sessionDidExpire(appleId: "dev@example.com", isNew: false)
        await center.waitUntilIdle()
        XCTAssertNil(center.current)
    }

    func testNotNowEndsTheNotice() async {
        let viewModel = AppleSessionPromptViewModel(analytics: MockAnalyticsTracker(), center: nil)
        let provider = AppleSessionLaunchNotice(viewModel: viewModel)
        let center = await activeCenter([provider])
        viewModel.sessionDidExpire(appleId: "dev@example.com", isNew: true)
        await center.waitUntilIdle()

        viewModel.notNow()
        await center.waitUntilIdle()

        XCTAssertNil(center.current)
    }

    // MARK: - Review request

    func testReviewRequestWithoutArbiterIsAlwaysGranted() {
        XCTAssertTrue(ReviewRequestLaunchNotice(arbiter: nil).claimSlot())
    }

    func testReviewRequestClaimsTheReviewLevel() {
        let arbiter = SpyLaunchNoticeArbiter()
        arbiter.grants = false

        XCTAssertFalse(ReviewRequestLaunchNotice(arbiter: arbiter).claimSlot())
        XCTAssertEqual(arbiter.claims, [.reviewRequest])
    }
}

/// A gate whose subscription read locks the app meanwhile.
@MainActor
private final class BlockingStubGate: PushFeatureGating {
    let isGated = true
    private unowned let scene: LaunchNoticeTestScene

    init(scene: LaunchNoticeTestScene) {
        self.scene = scene
    }

    func hasSubscription() async -> Bool {
        scene.isLocked = true
        return false
    }

    func hasUnansweredLapse() async -> Bool { false }

    func flowContext(origin: PushOnboardingOrigin) async -> PushOnboardingContext {
        PushOnboardingContext(profile: nil, connected: .stores, origin: origin)
    }
}
