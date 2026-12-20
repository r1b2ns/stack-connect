import XCTest
@testable import StackConnect

/// The launch notice center (plan §4): order, one at a time, no preemption,
/// budgets, readiness and the promo drop on background.
@MainActor
final class LaunchNoticeCenterTests: XCTestCase {

    private var scene: LaunchNoticeTestScene!

    override func setUp() async throws {
        try await super.setUp()
        scene = LaunchNoticeTestScene()
    }

    override func tearDown() async throws {
        scene = nil
        try await super.tearDown()
    }

    private func makeCenter(_ providers: [FakeLaunchNoticeProvider], settleDelay: Duration = .zero) -> LaunchNoticeCenter {
        let center = scene.makeCenter(settleDelay: settleDelay)
        providers.forEach(center.register)
        return center
    }

    private func activate(_ center: LaunchNoticeCenter) async {
        center.sceneDidBecomeActive()
        await center.waitUntilIdle()
    }

    private func finishCurrent(_ center: LaunchNoticeCenter, outcome: LaunchNoticeOutcome = .finished) async {
        guard let current = center.current else { return XCTFail("Nothing on screen") }
        center.finish(current, outcome: outcome)
        await center.waitUntilIdle()
    }

    // MARK: - Order

    func testLowestLevelWins() async {
        let notes = FakeLaunchNoticeProvider("notes", level: .whatsNew)
        let session = FakeLaunchNoticeProvider("session", level: .required)
        let center = makeCenter([notes, session])

        await activate(center)

        XCTAssertEqual(center.current?.providerId, "session")
    }

    func testTiesKeepTheRegistrationOrder() async {
        let first = FakeLaunchNoticeProvider("first", level: .required)
        let second = FakeLaunchNoticeProvider("second", level: .required)
        let center = makeCenter([first, second])

        await activate(center)
        XCTAssertEqual(center.current?.providerId, "first")

        await finishCurrent(center)
        XCTAssertEqual(center.current?.providerId, "second", "Required notices follow each other")
    }

    func testNothingBeforeTheSceneIsActive() async {
        let notes = FakeLaunchNoticeProvider("notes", level: .whatsNew)
        let center = makeCenter([notes])

        center.setNeedsEvaluation()
        await center.waitUntilIdle()

        XCTAssertNil(center.current)
        XCTAssertEqual(notes.candidateCalls, 0)
    }

    // MARK: - One at a time, no preemption

    func testOneAtATime() async {
        let notes = FakeLaunchNoticeProvider("notes", level: .whatsNew)
        let center = makeCenter([notes])
        await activate(center)
        let other = FakeLaunchNoticeProvider("other", level: .required)
        center.register(other)

        center.setNeedsEvaluation()
        await center.waitUntilIdle()

        XCTAssertEqual(center.current?.providerId, "notes")
        XCTAssertEqual(other.candidateCalls, 0, "Not asked while a notice shows")
    }

    func testNoPreemptionThenTheWaitingOneFollows() async {
        let notes = FakeLaunchNoticeProvider("notes", level: .whatsNew)
        let session = FakeLaunchNoticeProvider("session", level: .required, isPending: false)
        let center = makeCenter([notes, session])
        await activate(center)
        XCTAssertEqual(center.current?.providerId, "notes")

        // The Apple ID session expires while the release notes show.
        session.isPending = true
        center.setNeedsEvaluation()
        await center.waitUntilIdle()
        XCTAssertEqual(center.current?.providerId, "notes", "No preemption")

        await finishCurrent(center)
        XCTAssertEqual(center.current?.providerId, "session")
        XCTAssertEqual(notes.finished.map(\.1), [.finished])
    }

    func testFinishIgnoresANoticeThatIsNotCurrent() async {
        let notes = FakeLaunchNoticeProvider("notes", level: .whatsNew)
        let center = makeCenter([notes])
        await activate(center)

        center.finish(LaunchNotice(providerId: "notes", level: .whatsNew, presentation: .sheet), outcome: .finished)

        XCTAssertNotNil(center.current)
        XCTAssertTrue(notes.finished.isEmpty)
    }

    func testDismissedOutcomeReachesTheProvider() async {
        let session = FakeLaunchNoticeProvider("session", level: .required)
        let center = makeCenter([session])
        await activate(center)

        await finishCurrent(center, outcome: .dismissed)

        XCTAssertNil(center.current)
        XCTAssertEqual(session.finished.map(\.1), [.dismissed])
    }

    // MARK: - Budgets

    func testOnboardingExcludesWhatsNewAnnouncementAndPromo() async {
        let onboarding = FakeLaunchNoticeProvider("onboarding", level: .onboarding)
        let notes = FakeLaunchNoticeProvider("notes", level: .whatsNew)
        let push = FakeLaunchNoticeProvider("push", level: .announcement, trigger: .coldStart)
        let support = FakeLaunchNoticeProvider("support", level: .support, trigger: .successfulSync)
        let center = makeCenter([onboarding, notes, push, support])
        await activate(center)
        XCTAssertEqual(center.current?.providerId, "onboarding")

        await finishCurrent(center)
        center.successfulForegroundSyncDidEnd()
        await center.waitUntilIdle()

        XCTAssertNil(center.current)
        XCTAssertEqual(notes.candidateCalls + push.candidateCalls + support.candidateCalls, 0)
        XCTAssertFalse(center.claimInstantSlot(level: .reviewRequest, providerId: "review"))
    }

    func testWhatsNewExcludesAnnouncementAndPromo() async {
        let notes = FakeLaunchNoticeProvider("notes", level: .whatsNew)
        let push = FakeLaunchNoticeProvider("push", level: .announcement, trigger: .coldStart)
        let support = FakeLaunchNoticeProvider("support", level: .support, trigger: .successfulSync)
        let center = makeCenter([notes, push, support])
        await activate(center)

        await finishCurrent(center)
        center.successfulForegroundSyncDidEnd()
        await center.waitUntilIdle()

        XCTAssertNil(center.current)
        XCTAssertEqual(push.candidateCalls + support.candidateCalls, 0)
        XCTAssertFalse(center.claimInstantSlot(level: .reviewRequest, providerId: "review"))
    }

    func testAnnouncementExcludesPromo() async {
        let push = FakeLaunchNoticeProvider("push", level: .announcement, trigger: .coldStart)
        let support = FakeLaunchNoticeProvider("support", level: .support, trigger: .successfulSync)
        let center = makeCenter([push, support])
        await activate(center)
        XCTAssertEqual(center.current?.providerId, "push")

        await finishCurrent(center)
        center.successfulForegroundSyncDidEnd()
        await center.waitUntilIdle()

        XCTAssertNil(center.current)
        XCTAssertEqual(support.candidateCalls, 0)
        XCTAssertFalse(center.claimInstantSlot(level: .reviewRequest, providerId: "review"))
    }

    func testOnePromoPerLaunch() async {
        let support = FakeLaunchNoticeProvider("support", level: .support, trigger: .successfulSync)
        let center = makeCenter([support])
        await activate(center)

        XCTAssertTrue(center.claimInstantSlot(level: .reviewRequest, providerId: "review"))
        center.successfulForegroundSyncDidEnd()
        await center.waitUntilIdle()

        XCTAssertNil(center.current)
        XCTAssertEqual(support.candidateCalls, 0, "The review used the promo budget")
        XCTAssertEqual(center.shownLevels, [.reviewRequest])
    }

    func testRequiredStillShowsAfterAPromo() async {
        let support = FakeLaunchNoticeProvider("support", level: .support, trigger: .successfulSync)
        let session = FakeLaunchNoticeProvider("session", level: .required, isPending: false)
        let center = makeCenter([support, session])
        await activate(center)
        center.successfulForegroundSyncDidEnd()
        await center.waitUntilIdle()
        XCTAssertEqual(center.current?.providerId, "support")
        await finishCurrent(center)

        session.isPending = true
        center.setNeedsEvaluation()
        await center.waitUntilIdle()

        XCTAssertEqual(center.current?.providerId, "session")
    }

    // MARK: - Triggers

    func testPostSyncCandidatesWaitForASuccessfulSync() async {
        let support = FakeLaunchNoticeProvider("support", level: .support, trigger: .successfulSync)
        let center = makeCenter([support])
        await activate(center)
        XCTAssertEqual(support.candidateCalls, 0)

        center.successfulForegroundSyncDidEnd()
        await center.waitUntilIdle()

        XCTAssertEqual(center.current?.providerId, "support")
    }

    func testASyncEndingInTheBackgroundArmsNothing() async {
        let support = FakeLaunchNoticeProvider("support", level: .support, trigger: .successfulSync)
        let center = makeCenter([support])

        center.successfulForegroundSyncDidEnd()
        await activate(center)

        XCTAssertNil(center.current)
        XCTAssertEqual(support.candidateCalls, 0)
    }

    func testPromoCandidatesAreDroppedOnBackground() async {
        let push = FakeLaunchNoticeProvider("push", level: .announcement, trigger: .coldStart)
        let support = FakeLaunchNoticeProvider("support", level: .support, trigger: .successfulSync)
        let center = makeCenter([push, support])
        scene.isLocked = true
        await activate(center)
        center.successfulForegroundSyncDidEnd()
        await center.waitUntilIdle()
        XCTAssertNil(center.current, "Locked")

        center.sceneDidEnterBackground()
        scene.isLocked = false
        await activate(center)

        XCTAssertNil(center.current)
        XCTAssertEqual(push.candidateCalls + support.candidateCalls, 0, "Dropped for this launch")
    }

    func testANewSyncAfterTheBackgroundArmsThePromoAgain() async {
        let support = FakeLaunchNoticeProvider("support", level: .support, trigger: .successfulSync)
        let center = makeCenter([support])
        await activate(center)
        center.sceneDidEnterBackground()
        await activate(center)

        center.successfulForegroundSyncDidEnd()
        await center.waitUntilIdle()

        XCTAssertEqual(center.current?.providerId, "support")
    }

    /// The support sheets are a cold start candidate: asked without a sync.
    func testAColdStartPromoShowsWithoutASync() async {
        let support = FakeLaunchNoticeProvider("support", level: .support, trigger: .coldStart)
        let center = makeCenter([support])

        await activate(center)

        XCTAssertEqual(center.current?.providerId, "support")
        XCTAssertEqual(center.shownLevels, [.support])
        XCTAssertFalse(center.claimInstantSlot(level: .reviewRequest, providerId: "review"), "One promo per launch")
    }

    /// A cold start candidate that had nothing at the first evaluation (a
    /// remote flag not fetched yet) is asked again when it says so.
    func testAColdStartCandidateIsAskedAgainInsideTheWindow() async {
        let support = FakeLaunchNoticeProvider("support", level: .support, trigger: .coldStart, isPending: false)
        let center = makeCenter([support])
        await activate(center)
        XCTAssertNil(center.current)

        support.isPending = true
        center.setNeedsEvaluation()
        await center.waitUntilIdle()

        XCTAssertEqual(center.current?.providerId, "support")
        XCTAssertEqual(support.candidateCalls, 2)
    }

    func testAColdStartCandidateIsNotAskedAfterTheBackground() async {
        let support = FakeLaunchNoticeProvider("support", level: .support, trigger: .coldStart, isPending: false)
        let center = makeCenter([support])
        await activate(center)
        center.sceneDidEnterBackground()
        await activate(center)

        support.isPending = true
        center.setNeedsEvaluation()
        center.successfulForegroundSyncDidEnd()
        await center.waitUntilIdle()

        XCTAssertNil(center.current)
        XCTAssertEqual(support.candidateCalls, 1, "Only at the first activation")
    }

    func testNonPromoCandidatesSurviveTheBackground() async {
        let notes = FakeLaunchNoticeProvider("notes", level: .whatsNew)
        let center = makeCenter([notes])
        scene.isLocked = true
        await activate(center)
        center.sceneDidEnterBackground()
        scene.isLocked = false

        await activate(center)

        XCTAssertEqual(center.current?.providerId, "notes")
    }

    // MARK: - Readiness

    func testBlockedWhileLockedThenShownOnUnlock() async {
        let notes = FakeLaunchNoticeProvider("notes", level: .whatsNew)
        let center = makeCenter([notes])
        scene.isLocked = true
        await activate(center)
        XCTAssertNil(center.current)
        XCTAssertEqual(notes.candidateCalls, 0)

        scene.isLocked = false
        center.inputsDidChange()
        await center.waitUntilIdle()

        XCTAssertEqual(center.current?.providerId, "notes")
    }

    func testBlockedWhileSuppressed() async {
        let notes = FakeLaunchNoticeProvider("notes", level: .whatsNew)
        let center = makeCenter([notes])
        center.setSuppressed(true)
        await activate(center)
        XCTAssertNil(center.current)

        center.setSuppressed(false)
        await center.waitUntilIdle()

        XCTAssertEqual(center.current?.providerId, "notes")
    }

    func testWaitsWhileSomethingElseIsPresentedInTheScene() async {
        let notes = FakeLaunchNoticeProvider("notes", level: .whatsNew)
        let center = makeCenter([notes])
        scene.isPresenting = true
        var retries = 0
        scene.onSleep = { [unowned self] _ in
            retries += 1
            if retries == 3 { self.scene.isPresenting = false }
        }

        await activate(center)

        XCTAssertEqual(retries, 3, "Looked again until the other sheet closed")
        XCTAssertEqual(center.current?.providerId, "notes")
        XCTAssertEqual(notes.candidateCalls, 1)
    }

    func testStopsLookingWhenTheSceneGoesInactive() async {
        let notes = FakeLaunchNoticeProvider("notes", level: .whatsNew)
        let center = makeCenter([notes])
        scene.isPresenting = true
        scene.onSleep = { _ in center.sceneDidBecomeInactive() }

        await activate(center)

        XCTAssertNil(center.current)
        XCTAssertEqual(notes.candidateCalls, 0)
    }

    func testAProviderThatLosesTheSceneWhileReadingIsNotPresented() async {
        let push = FakeLaunchNoticeProvider("push", level: .announcement, trigger: .coldStart)
        let center = makeCenter([push])
        push.onCandidate = { [unowned self] in
            self.scene.isLocked = true
        }

        await activate(center)

        XCTAssertNil(center.current)
        XCTAssertTrue(push.presented.isEmpty)
        XCTAssertEqual(push.finished.map(\.1), [.dismissed], "Told it ended unseen")
        XCTAssertTrue(center.shownLevels.isEmpty, "No budget used")
    }

    func testSettleDelayAfterADismissal() async {
        let first = FakeLaunchNoticeProvider("first", level: .required)
        let second = FakeLaunchNoticeProvider("second", level: .required)
        let center = makeCenter([first, second], settleDelay: .milliseconds(800))
        await activate(center)
        XCTAssertTrue(scene.sleeps.isEmpty, "No delay before the first notice")

        XCTAssertFalse(center.claimInstantSlot(level: .reviewRequest, providerId: "review"), "Not while showing")
        await finishCurrent(center)

        XCTAssertEqual(scene.sleeps, [.milliseconds(800)])
        XCTAssertEqual(center.current?.providerId, "second")
    }

    func testInstantSlotNeedsAnActiveScene() async {
        let center = makeCenter([])
        XCTAssertFalse(center.claimInstantSlot(level: .reviewRequest, providerId: "review"))

        await activate(center)
        scene.isPresenting = true
        XCTAssertFalse(center.claimInstantSlot(level: .reviewRequest, providerId: "review"), "Not over another sheet")

        scene.isPresenting = false
        XCTAssertTrue(center.claimInstantSlot(level: .reviewRequest, providerId: "review"))
        XCTAssertFalse(center.claimInstantSlot(level: .reviewRequest, providerId: "review"), "Once per launch")
    }

    func testRegisteringTwiceKeepsOneProvider() async {
        let notes = FakeLaunchNoticeProvider("notes", level: .whatsNew)
        let center = makeCenter([notes])
        center.register(notes)

        await activate(center)

        XCTAssertEqual(notes.candidateCalls, 1)
        XCTAssertTrue(notes.center === center)
    }
}
