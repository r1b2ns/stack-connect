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
        SupportSheetScheduler(store: store, launchCounter: StubLaunchCounter(launchCount: 6),
                              featureFlags: .testing([.supportSheets: flag]), isEnabledForProcess: true,
                              eligibility: StubSupportSheetEligibility(), now: { [start] in start })
    }

    private func centerAfterSync(_ provider: SupportSheetLaunchNotice) async -> LaunchNoticeCenter {
        let center = scene.makeCenter()
        center.register(provider)
        center.sceneDidBecomeActive()
        center.successfulForegroundSyncDidEnd()
        await center.waitUntilIdle()
        return center
    }

    // MARK: - Provider

    func testInertWhileTheFlagIsOff() async {
        let provider = SupportSheetLaunchNotice(scheduler: makeScheduler(flag: false), viewBuilder: SpySupportSheetViewBuilder())

        let center = await centerAfterSync(provider)

        XCTAssertNil(center.current)
        XCTAssertNil(provider.chosenKind)
        XCTAssertEqual(store.saves, 0)
    }

    func testWithoutASheetUIOnlyPublishesTheChosenKind() async {
        let provider = SupportSheetLaunchNotice(scheduler: makeScheduler(flag: true))

        let center = await centerAfterSync(provider)

        XCTAssertNil(center.current, "Nothing to draw yet")
        XCTAssertEqual(provider.chosenKind, .openSource)
        XCTAssertEqual(store.saves, 0, "Nothing recorded")
        XCTAssertTrue(center.shownLevels.isEmpty, "No promo budget used")
    }

    func testOnlyAfterASuccessfulSync() async {
        let provider = SupportSheetLaunchNotice(scheduler: makeScheduler(flag: true), viewBuilder: SpySupportSheetViewBuilder())
        let center = scene.makeCenter()
        center.register(provider)

        center.sceneDidBecomeActive()
        await center.waitUntilIdle()

        XCTAssertNil(center.current)
        XCTAssertNil(provider.chosenKind)
    }

    func testPresentsAndRecordsWithASheetUI() async {
        let views = SpySupportSheetViewBuilder()
        let provider = SupportSheetLaunchNotice(scheduler: makeScheduler(flag: true), viewBuilder: views)

        let center = await centerAfterSync(provider)

        XCTAssertEqual(center.current?.providerId, provider.id)
        XCTAssertEqual(center.current?.level, .support)
        XCTAssertEqual(store.state.shownCount, 1)
        XCTAssertEqual(store.state.queue.last, .openSource)
    }

    func testPrimaryRetiresAndKeepsTheSheetUntilItsRouteEnds() async {
        let views = SpySupportSheetViewBuilder()
        let provider = SupportSheetLaunchNotice(scheduler: makeScheduler(flag: true), viewBuilder: views)
        let center = await centerAfterSync(provider)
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
        let center = await centerAfterSync(provider)
        guard let notice = center.current else { return XCTFail("No sheet") }
        _ = center.view(for: notice)

        views.notNow?()
        await center.waitUntilIdle()

        XCTAssertTrue(store.state.retired.isEmpty)
        XCTAssertEqual(store.state.queue.last, .openSource)
        XCTAssertNil(center.current)
    }

    func testNotAfterTheReviewRequestInTheSameLaunch() async {
        let provider = SupportSheetLaunchNotice(scheduler: makeScheduler(flag: true), viewBuilder: SpySupportSheetViewBuilder())
        let center = scene.makeCenter()
        center.register(provider)
        center.sceneDidBecomeActive()
        await center.waitUntilIdle()
        XCTAssertTrue(center.claimInstantSlot(level: .reviewRequest, providerId: ReviewRequestLaunchNotice.providerId))

        center.successfulForegroundSyncDidEnd()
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
