import Combine
import XCTest
@testable import StackConnect

/// The support sheets as a launch notice, and decisions D3 / D4 in both
/// flag states.
@MainActor
final class SupportSheetLaunchNoticeTests: XCTestCase {

    private let suiteName = "SupportSheetLaunchNoticeTests.\(UUID().uuidString)"
    private lazy var defaults: UserDefaults = UserDefaults(suiteName: suiteName) ?? .standard
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private var scene: LaunchNoticeTestScene!
    private var store: InMemorySupportSheetStore!

    override func setUp() async throws {
        try await super.setUp()
        scene = LaunchNoticeTestScene()
        store = InMemorySupportSheetStore(SupportSheetState(firstSeenAt: start.addingTimeInterval(-4 * 24 * 60 * 60)))
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        scene = nil
        store = nil
        try await super.tearDown()
    }

    private func makeScheduler(flag: Bool) -> SupportSheetScheduler {
        makeScheduler(flags: .testing([.supportSheets: flag]))
    }

    private func makeScheduler(flags: FeatureFlags) -> SupportSheetScheduler {
        SupportSheetScheduler(store: store, launchCounter: StubLaunchCounter(launchCount: 6),
                              featureFlags: flags, isEnabledForProcess: true,
                              eligibility: StubSupportSheetEligibility(), now: { [start] in start })
    }

    /// The first `.active` of the process, no sync.
    private func centerAtColdStart(_ provider: SupportSheetLaunchNotice) async -> LaunchNoticeCenter {
        let center = scene.makeCenter()
        center.register(provider)
        center.sceneDidBecomeActive()
        await center.waitUntilIdle()
        return center
    }

    // MARK: - Provider

    func testInertWhileTheFlagIsOff() async {
        let provider = SupportSheetLaunchNotice(scheduler: makeScheduler(flag: false), viewBuilder: SpySupportSheetViewBuilder())

        let center = await centerAtColdStart(provider)

        XCTAssertNil(center.current)
        XCTAssertNil(provider.chosenKind)
        XCTAssertEqual(store.saves, 0)
    }

    func testWithoutASheetUIOnlyPublishesTheChosenKind() async {
        let provider = SupportSheetLaunchNotice(scheduler: makeScheduler(flag: true))

        let center = await centerAtColdStart(provider)

        XCTAssertNil(center.current, "Nothing to draw yet")
        XCTAssertEqual(provider.chosenKind, .openSource)
        XCTAssertEqual(store.saves, 0, "Nothing recorded")
        XCTAssertTrue(center.shownLevels.isEmpty, "No promo budget used")
    }

    func testAskedAtColdStart() {
        let provider = SupportSheetLaunchNotice(scheduler: makeScheduler(flag: true))

        XCTAssertEqual(provider.trigger, .coldStart)
        XCTAssertEqual(provider.level, .support)
    }

    /// Regression: the sheet used to wait for the first successful foreground
    /// sync of the launch.
    func testShowsAtColdStartWithoutASync() async {
        let provider = SupportSheetLaunchNotice(scheduler: makeScheduler(flag: true), viewBuilder: SpySupportSheetViewBuilder())
        let center = scene.makeCenter()
        center.register(provider)

        center.sceneDidBecomeActive()
        await center.waitUntilIdle()

        XCTAssertEqual(center.current?.providerId, provider.id)
        XCTAssertEqual(provider.chosenKind, .openSource)
    }

    func testNotAskedOnceTheAppWentToTheBackground() async {
        let provider = SupportSheetLaunchNotice(scheduler: makeScheduler(flag: true), viewBuilder: SpySupportSheetViewBuilder())
        let center = scene.makeCenter()
        center.register(provider)
        scene.isLocked = true
        center.sceneDidBecomeActive()
        await center.waitUntilIdle()

        center.sceneDidEnterBackground()
        scene.isLocked = false
        center.sceneDidBecomeActive()
        center.successfulForegroundSyncDidEnd()
        await center.waitUntilIdle()

        XCTAssertNil(center.current, "Dropped for this launch, a sync doesn't bring it back")
        XCTAssertNil(provider.chosenKind)
    }

    /// The flag turned ON by a Remote Config fetch that ended after the first
    /// evaluation: the sheet still shows inside the cold start window.
    func testAFlagTurnedOnLaterInTheColdStartWindowShowsTheSheet() async {
        let flags = FeatureFlags.testing([.supportSheets: false])
        let flagChanges = PassthroughSubject<Void, Never>()
        let provider = SupportSheetLaunchNotice(scheduler: makeScheduler(flags: flags), viewBuilder: SpySupportSheetViewBuilder(),
                                                flagChanges: flagChanges.eraseToAnyPublisher())
        let center = await centerAtColdStart(provider)
        XCTAssertNil(center.current)

        flags.setEnabled(true, for: .supportSheets)
        flagChanges.send()
        await center.waitUntilIdle()

        XCTAssertEqual(center.current?.providerId, provider.id)
    }

    func testAFlagTurnedOnAfterTheBackgroundShowsNothing() async {
        let flags = FeatureFlags.testing([.supportSheets: false])
        let flagChanges = PassthroughSubject<Void, Never>()
        let provider = SupportSheetLaunchNotice(scheduler: makeScheduler(flags: flags), viewBuilder: SpySupportSheetViewBuilder(),
                                                flagChanges: flagChanges.eraseToAnyPublisher())
        let center = await centerAtColdStart(provider)
        center.sceneDidEnterBackground()
        center.sceneDidBecomeActive()
        await center.waitUntilIdle()

        flags.setEnabled(true, for: .supportSheets)
        flagChanges.send()
        await center.waitUntilIdle()

        XCTAssertNil(center.current)
        XCTAssertNil(provider.chosenKind)
    }

    func testTheAnnouncementAtColdStartExcludesTheSheet() async {
        let provider = SupportSheetLaunchNotice(scheduler: makeScheduler(flag: true), viewBuilder: SpySupportSheetViewBuilder())
        let push = FakeLaunchNoticeProvider("push", level: .announcement, trigger: .coldStart, presentation: .fullScreenCover)
        let center = scene.makeCenter()
        center.register(provider)
        center.register(push)

        center.sceneDidBecomeActive()
        await center.waitUntilIdle()
        XCTAssertEqual(center.current?.providerId, "push", "The higher priority wins")
        guard let notice = center.current else { return XCTFail("No push prompt") }
        center.finish(notice, outcome: .finished)
        await center.waitUntilIdle()

        XCTAssertNil(center.current)
        XCTAssertNil(provider.chosenKind, "Not even asked")
    }

    func testPresentsAndRecordsWithASheetUI() async {
        let views = SpySupportSheetViewBuilder()
        let provider = SupportSheetLaunchNotice(scheduler: makeScheduler(flag: true), viewBuilder: views)

        let center = await centerAtColdStart(provider)

        XCTAssertEqual(center.current?.providerId, provider.id)
        XCTAssertEqual(center.current?.level, .support)
        XCTAssertEqual(store.state.shownCount, 1)
        XCTAssertEqual(store.state.queue.last, .openSource)
    }

    func testPrimaryRetiresAndKeepsTheSheetUntilItsRouteEnds() async {
        let views = SpySupportSheetViewBuilder()
        let provider = SupportSheetLaunchNotice(scheduler: makeScheduler(flag: true), viewBuilder: views)
        let center = await centerAtColdStart(provider)
        guard let notice = center.current else { return XCTFail("No sheet") }
        _ = center.view(for: notice)

        views.primary?()
        await center.waitUntilIdle()

        XCTAssertEqual(views.kinds, [.openSource])
        XCTAssertEqual(store.state.retired, [.openSource], "Retired on the tap")
        XCTAssertEqual(center.current?.id, notice.id, "A flow may open over the sheet")

        views.close?()
        await center.waitUntilIdle()

        XCTAssertNil(center.current)
        XCTAssertEqual(store.state.retired, [.openSource])
    }

    func testNotNowKeepsTheKindAtTheEndAndEndsTheNotice() async {
        let views = SpySupportSheetViewBuilder()
        let provider = SupportSheetLaunchNotice(scheduler: makeScheduler(flag: true), viewBuilder: views)
        let center = await centerAtColdStart(provider)
        guard let notice = center.current else { return XCTFail("No sheet") }
        _ = center.view(for: notice)

        views.notNow?()
        await center.waitUntilIdle()

        XCTAssertTrue(store.state.retired.isEmpty)
        XCTAssertEqual(store.state.queue.last, .openSource)
        XCTAssertNil(center.current)
    }

    // MARK: - Analytics

    func testTheSheetGetsThePresentationCounters() async {
        store.state.shownCount = 2
        store.state.lastShownLaunch = 1
        store.state.lastShownAt = start.addingTimeInterval(-30 * 24 * 60 * 60)
        store.state.shownByKind = [.openSource: 1]
        let views = SpySupportSheetViewBuilder()
        let provider = SupportSheetLaunchNotice(scheduler: makeScheduler(flag: true), viewBuilder: views)
        let center = await centerAtColdStart(provider)
        guard let notice = center.current else { return XCTFail("No sheet") }

        _ = center.view(for: notice)

        XCTAssertEqual(views.contexts, [SupportSheetPresentationContext(kindShownCount: 2, shownCount: 3, launchCount: 6)],
                       "Counted with this presentation, read before it was recorded")
        XCTAssertEqual(store.state.shownByKind, [.openSource: 2])
        XCTAssertEqual(store.state.shownCount, 3)
    }

    func testAPresentedSheetWaitsForAnAnswer() async {
        let views = SpySupportSheetViewBuilder()
        let provider = SupportSheetLaunchNotice(scheduler: makeScheduler(flag: true), viewBuilder: views)
        let center = await centerAtColdStart(provider)
        guard let notice = center.current else { return XCTFail("No sheet") }
        _ = center.view(for: notice)
        XCTAssertEqual(store.state.unansweredKind, .openSource)

        views.notNow?()
        await center.waitUntilIdle()

        XCTAssertNil(store.state.unansweredKind, "Not Now answers it")
    }

    func testThePrimaryAnswersTheSheet() async {
        let views = SpySupportSheetViewBuilder()
        let provider = SupportSheetLaunchNotice(scheduler: makeScheduler(flag: true), viewBuilder: views)
        let center = await centerAtColdStart(provider)
        guard let notice = center.current else { return XCTFail("No sheet") }
        _ = center.view(for: notice)

        views.primary?()

        XCTAssertNil(store.state.unansweredKind)
    }

    func testASheetLeftUnansweredIsReportedOnceAtTheNextLaunch() {
        store.state.unansweredKind = .gitHubStar
        let analytics = MockAnalyticsTracker()
        let provider = SupportSheetLaunchNotice(scheduler: makeScheduler(flag: true), analytics: analytics)

        provider.reportUnansweredSheetIfNeeded()
        provider.reportUnansweredSheetIfNeeded()

        XCTAssertEqual(analytics.trackedEvents, [.supportSheetAbandoned(kind: .gitHubStar)])
        XCTAssertNil(store.state.unansweredKind)
        let event = analytics.trackedEvents.first
        XCTAssertEqual(event?.name, "action")
        XCTAssertEqual(event?.parameters, [
            "action_name": .string("support_sheet_abandoned"),
            "kind": .string("gitHubStar")
        ])
    }

    func testNothingToReportWithoutAnUnansweredSheet() {
        let analytics = MockAnalyticsTracker()
        let provider = SupportSheetLaunchNotice(scheduler: makeScheduler(flag: true), analytics: analytics)

        provider.reportUnansweredSheetIfNeeded()

        XCTAssertTrue(analytics.trackedEvents.isEmpty)
        XCTAssertEqual(store.saves, 0)
    }

    func testNotAfterTheReviewRequestInTheSameLaunch() async {
        let flags = FeatureFlags.testing([.supportSheets: false])
        let flagChanges = PassthroughSubject<Void, Never>()
        let provider = SupportSheetLaunchNotice(scheduler: makeScheduler(flags: flags), viewBuilder: SpySupportSheetViewBuilder(),
                                                flagChanges: flagChanges.eraseToAnyPublisher())
        let center = await centerAtColdStart(provider)
        XCTAssertTrue(center.claimInstantSlot(level: .reviewRequest, providerId: ReviewRequestLaunchNotice.providerId))

        flags.setEnabled(true, for: .supportSheets)
        flagChanges.send()
        await center.waitUntilIdle()

        XCTAssertNil(center.current)
        XCTAssertNil(provider.chosenKind, "Not even asked")
    }

    // MARK: - D3: the automatic review request

    private func completeSync(_ prompts: PostSyncPrompts) -> Bool {
        var old = SyncState()
        old.isSyncing = true
        old.lastRunMode = .full
        old.lastRunAccountCount = 1
        var new = old
        new.isSyncing = false
        new.lastSyncedAt = .now
        return prompts.handleSyncStateChange(from: old, to: new, isSceneActive: true)
    }

    private func makePrompts(flag: Bool, onLaunch launch: Int) -> (PostSyncPrompts, TipJarPromptService) {
        defaults.set(launch - 1, forKey: ReviewPromptService.launchCountKey)
        let review = ReviewPromptService(defaults: defaults)
        review.registerLaunch()
        let supporter = StubSupporterStatus(.notSupporter)
        let flags = FeatureFlags.testing([.supportSheets: flag])
        let tipJar = TipJarPromptService(defaults: defaults, supporterStatus: supporter, featureFlags: flags)
        let prompts = PostSyncPrompts(reviewPrompt: review, tipJarPrompt: tipJar, analytics: MockAnalyticsTracker(),
                                      supporterStatus: supporter, featureFlags: flags)
        return (prompts, tipJar)
    }

    func testFlagOffKeepsTheReviewOnLaunchesThreeSixNine() {
        for launch in [3, 6, 9] {
            let (prompts, _) = makePrompts(flag: false, onLaunch: launch)
            XCTAssertTrue(completeSync(prompts), "launch \(launch)")
            defaults.removePersistentDomain(forName: suiteName)
        }
    }

    func testFlagOnMakesNoAutomaticReview() {
        for launch in [3, 6, 9] {
            let (prompts, _) = makePrompts(flag: true, onLaunch: launch)
            XCTAssertFalse(completeSync(prompts), "launch \(launch)")
            defaults.removePersistentDomain(forName: suiteName)
        }
    }

    // MARK: - D4: the Home tip card

    func testFlagOffKeepsTheTipCard() {
        let (prompts, tipJar) = makePrompts(flag: false, onLaunch: 10)

        _ = completeSync(prompts)

        XCTAssertTrue(tipJar.isCardVisible)
    }

    func testFlagOnHidesTheTipCard() {
        let (prompts, tipJar) = makePrompts(flag: true, onLaunch: 10)

        _ = completeSync(prompts)

        XCTAssertFalse(tipJar.isCardVisible)
    }

    func testFlagOnOnAReviewLaunchShowsNeitherReviewNorCard() {
        let (prompts, tipJar) = makePrompts(flag: true, onLaunch: 12)

        XCTAssertFalse(completeSync(prompts))
        XCTAssertFalse(tipJar.isCardVisible)
    }

    func testTheForcedCardStillShowsWithTheFlagOn() {
        let tipJar = TipJarPromptService(defaults: defaults, isForced: true, supporterStatus: StubSupporterStatus(.notSupporter),
                                         featureFlags: .testing([.supportSheets: true]))

        tipJar.evaluateAfterSync(syncSucceeded: true, launchCount: 10, reviewRequestedThisLaunch: false)

        XCTAssertTrue(tipJar.isCardVisible)
    }
}
