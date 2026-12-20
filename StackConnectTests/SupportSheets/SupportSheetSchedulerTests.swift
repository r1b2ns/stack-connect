import XCTest
@testable import StackConnect

/// The support sheet scheduling rules (plan §3).
@MainActor
final class SupportSheetSchedulerTests: XCTestCase {

    private let day: TimeInterval = 24 * 60 * 60
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private var now: Date!
    private var store: InMemorySupportSheetStore!
    private var counter: StubLaunchCounter!
    private var eligibility: StubSupportSheetEligibility!

    override func setUp() async throws {
        try await super.setUp()
        now = start
        store = InMemorySupportSheetStore()
        counter = StubLaunchCounter(launchCount: 5)
        eligibility = StubSupportSheetEligibility()
    }

    override func tearDown() async throws {
        store = nil
        counter = nil
        eligibility = nil
        try await super.tearDown()
    }

    private func makeSUT(flag: Bool = true, isEnabledForProcess: Bool = true) -> SupportSheetScheduler {
        SupportSheetScheduler(
            store: store,
            launchCounter: counter,
            featureFlags: .testing([.supportSheets: flag]),
            isEnabledForProcess: isEnabledForProcess,
            eligibility: eligibility,
            now: { [unowned self] in self.now }
        )
    }

    /// An install first seen 3 days ago, on launch 5: the first sheet may show.
    private func seedFirstTimeReady() {
        store.state.firstSeenAt = start.addingTimeInterval(-3 * day)
    }

    // MARK: - Gate 1: flag and process

    func testFlagOffShowsNothing() async {
        seedFirstTimeReady()
        let sut = makeSUT(flag: false)

        let kind = await sut.nextKind()
        XCTAssertNil(kind)
        XCTAssertTrue(eligibility.asked.isEmpty)
    }

    func testDisabledProcessShowsAndWritesNothing() async {
        seedFirstTimeReady()
        let sut = makeSUT(isEnabledForProcess: false)

        let kind = await sut.nextKind()
        XCTAssertNil(kind)
        sut.recordFirstSeenIfNeeded()
        sut.didPresent(.openSource)
        XCTAssertEqual(store.saves, 0)
    }

    func testUnregisteredLaunchShowsNothing() async {
        seedFirstTimeReady()
        counter.hasRegisteredLaunch = false

        let kind = await makeSUT().nextKind()
        XCTAssertNil(kind)
    }

    // MARK: - Gate 5: first time

    func testFirstTimeNeedsLaunchFive() async {
        seedFirstTimeReady()
        counter.launchCount = 4
        let early = await makeSUT().nextKind()
        XCTAssertNil(early)

        counter.launchCount = 5
        let onTime = await makeSUT().nextKind()
        XCTAssertEqual(onTime, .openSource)
    }

    func testFirstTimeNeedsThreeDaysOfInstall() async {
        store.state.firstSeenAt = start.addingTimeInterval(-3 * day + 60)
        let early = await makeSUT().nextKind()
        XCTAssertNil(early)

        now = start.addingTimeInterval(60)
        let onTime = await makeSUT().nextKind()
        XCTAssertEqual(onTime, .openSource)
    }

    func testFirstTimeWithoutFirstSeenWaits() async {
        let kind = await makeSUT().nextKind()
        XCTAssertNil(kind)
    }

    func testFirstSeenIsRecordedOnceWhateverTheFlag() {
        let sut = makeSUT(flag: false)

        sut.recordFirstSeenIfNeeded()
        XCTAssertEqual(store.state.firstSeenAt, start)

        now = start.addingTimeInterval(day)
        sut.recordFirstSeenIfNeeded()
        XCTAssertEqual(store.state.firstSeenAt, start, "Kept from the first launch")
    }

    // MARK: - Gate 2: one per run

    func testAtMostOnePerRun() async {
        seedFirstTimeReady()
        let sut = makeSUT()
        let first = await sut.nextKind()
        XCTAssertEqual(first, .openSource)
        sut.didPresent(.openSource)

        // Even with the gate wide open again.
        counter.launchCount = 100
        now = start.addingTimeInterval(365 * day)
        let second = await sut.nextKind()
        XCTAssertNil(second)
        XCTAssertTrue(sut.hasPresentedThisRun)
    }

    // MARK: - Gates 3 and 4: never consecutive, backoff

    func testBackoffTable() {
        XCTAssertNil(SupportSheetScheduler.backoff(afterShownCount: 0))
        XCTAssertEqual(SupportSheetScheduler.backoff(afterShownCount: 1), .init(minLaunches: 3, minDays: 3))
        XCTAssertEqual(SupportSheetScheduler.backoff(afterShownCount: 2), .init(minLaunches: 4, minDays: 7))
        XCTAssertEqual(SupportSheetScheduler.backoff(afterShownCount: 3), .init(minLaunches: 6, minDays: 14))
        XCTAssertEqual(SupportSheetScheduler.backoff(afterShownCount: 4), .init(minLaunches: 10, minDays: 30))
        XCTAssertEqual(SupportSheetScheduler.backoff(afterShownCount: 5), .init(minLaunches: 16, minDays: 60))
        XCTAssertEqual(SupportSheetScheduler.backoff(afterShownCount: 12), .init(minLaunches: 16, minDays: 60), "Capped")
    }

    func testEveryBackoffStepNeedsBothItsLaunchesAndItsDays() {
        for shownCount in 1...6 {
            guard let backoff = SupportSheetScheduler.backoff(afterShownCount: shownCount) else { return XCTFail() }
            let state = SupportSheetState(shownCount: shownCount, lastShownLaunch: 20, lastShownAt: start, firstSeenAt: start)
            let enoughDays = start.addingTimeInterval(TimeInterval(backoff.minDays) * day)
            let tooFewDays = enoughDays.addingTimeInterval(-60)
            let enoughLaunches = 20 + backoff.minLaunches

            XCTAssertTrue(SupportSheetScheduler.isGateOpen(state: state, launchCount: enoughLaunches, now: enoughDays), "k=\(shownCount)")
            XCTAssertFalse(SupportSheetScheduler.isGateOpen(state: state, launchCount: enoughLaunches - 1, now: enoughDays),
                           "k=\(shownCount) launches")
            XCTAssertFalse(SupportSheetScheduler.isGateOpen(state: state, launchCount: enoughLaunches, now: tooFewDays),
                           "k=\(shownCount) days")
        }
    }

    func testNeverOnConsecutiveLaunches() {
        // Whatever the time gap, the very next launch never shows one.
        let state = SupportSheetState(shownCount: 1, lastShownLaunch: 7, lastShownAt: start, firstSeenAt: start)
        let muchLater = start.addingTimeInterval(1000 * day)

        XCTAssertFalse(SupportSheetScheduler.isGateOpen(state: state, launchCount: 7, now: muchLater))
        XCTAssertFalse(SupportSheetScheduler.isGateOpen(state: state, launchCount: 8, now: muchLater))
        XCTAssertGreaterThanOrEqual(SupportSheetScheduler.minimumLaunchGap, 2)
    }

    func testBackoffGrowsWithEveryPresentationNotEveryKind() async {
        // Two sheets shown, one kind retired: the k=2 row applies.
        store.state = SupportSheetState(queue: [.gitHubStar, .appStoreRating], retired: [.openSource],
                                        shownCount: 2, lastShownLaunch: 10, lastShownAt: start, firstSeenAt: start)
        counter.launchCount = 13
        now = start.addingTimeInterval(7 * day)
        let tooSoon = await makeSUT().nextKind()
        XCTAssertNil(tooSoon, "3 launches only satisfy k=1")

        counter.launchCount = 14
        let onTime = await makeSUT().nextKind()
        XCTAssertEqual(onTime, .gitHubStar)
    }

    // MARK: - Picking and recording

    func testInitialOrder() {
        XCTAssertEqual(SupportSheetKind.catalog, [.openSource, .gitHubStar, .appStoreRating, .pushPlan, .tipJar])
        XCTAssertEqual(SupportSheetKind.allCases, SupportSheetKind.catalog)
    }

    func testPresentingMovesTheKindToTheEndAndRecordsTheShow() {
        seedFirstTimeReady()
        let sut = makeSUT()

        sut.didPresent(.openSource)

        XCTAssertEqual(store.state.queue, [.gitHubStar, .appStoreRating, .pushPlan, .tipJar, .openSource])
        XCTAssertEqual(store.state.shownCount, 1)
        XCTAssertEqual(store.state.lastShownLaunch, 5)
        XCTAssertEqual(store.state.lastShownAt, start)
        XCTAssertEqual(store.state.shownByKind, [.openSource: 1])
        XCTAssertEqual(store.state.unansweredKind, .openSource, "Waiting for an answer")
    }

    // MARK: - Analytics counters

    func testThePresentationContextCountsThePresentationAboutToHappen() {
        seedFirstTimeReady()
        store.state.shownCount = 4
        store.state.shownByKind = [.gitHubStar: 1, .openSource: 3]
        let sut = makeSUT()

        XCTAssertEqual(sut.presentationContext(for: .gitHubStar),
                       SupportSheetPresentationContext(kindShownCount: 2, shownCount: 5, launchCount: 5))
        XCTAssertEqual(sut.presentationContext(for: .tipJar).kindShownCount, 1)
    }

    func testEachKindCountsItsOwnPresentations() {
        seedFirstTimeReady()
        let sut = makeSUT()

        sut.didPresent(.openSource)
        sut.notNow(.openSource)
        sut.didPresent(.gitHubStar)
        sut.notNow(.gitHubStar)
        sut.didPresent(.openSource)

        XCTAssertEqual(store.state.shownByKind, [.openSource: 2, .gitHubStar: 1])
        XCTAssertEqual(store.state.shownCount, 3)
    }

    func testTheUnansweredKindIsTakenOnce() {
        seedFirstTimeReady()
        makeSUT().didPresent(.appStoreRating)
        // The app dies with the sheet up; the next launch:
        let sut = makeSUT()

        XCTAssertEqual(sut.takeUnansweredKind(), .appStoreRating)
        XCTAssertNil(sut.takeUnansweredKind())
        XCTAssertNil(store.state.unansweredKind)
    }

    func testTheUnansweredKindIsNotTakenWhileNothingMayBeRecorded() {
        store.state.unansweredKind = .tipJar
        let sut = makeSUT(isEnabledForProcess: false)

        XCTAssertNil(sut.takeUnansweredKind())
        XCTAssertEqual(store.state.unansweredKind, .tipJar)
        XCTAssertEqual(store.saves, 0)
    }

    func testAForcedKindIsTaggedAndReadsTheRealCounters() {
        store.state.shownCount = 2
        store.state.shownByKind = [.pushPlan: 1]
        store.state.unansweredKind = .openSource
        let sut = SupportSheetScheduler(store: store, launchCounter: counter, featureFlags: .testing([:]),
                                        isEnabledForProcess: true, eligibility: eligibility,
                                        now: { [unowned self] in self.now }, forcedKind: .pushPlan)

        XCTAssertEqual(sut.presentationContext(for: .pushPlan),
                       SupportSheetPresentationContext(kindShownCount: 2, shownCount: 3, launchCount: 5, isForced: true))
        XCTAssertNil(sut.takeUnansweredKind(), "Forced runs record nothing")
        XCTAssertEqual(store.saves, 0)
    }

    func testKillAfterPresentCountsAsNotNow() async {
        seedFirstTimeReady()
        makeSUT().didPresent(.openSource)
        // The app dies with the sheet up: no "Not Now" recorded. Later, a
        // new process with the gate open again.
        counter.launchCount = 8
        now = start.addingTimeInterval(3 * day)

        let next = await makeSUT().nextKind()

        XCTAssertEqual(next, .gitHubStar, "openSource is already at the end")
    }

    func testNotNowMovesTheKindToTheEnd() {
        let state = SupportSheetScheduler.notNow(.gitHubStar, in: SupportSheetState())

        XCTAssertEqual(state.queue, [.openSource, .appStoreRating, .pushPlan, .tipJar, .gitHubStar])
    }

    func testNotNowAfterPresentIsIdempotent() {
        seedFirstTimeReady()
        let sut = makeSUT()
        sut.didPresent(.openSource)
        var afterPresent = store.state
        XCTAssertEqual(afterPresent.unansweredKind, .openSource)

        sut.notNow(.openSource)

        afterPresent.unansweredKind = nil
        XCTAssertEqual(store.state, afterPresent, "Only answered")
    }

    func testPrimaryRetiresAndRemovesTheKind() {
        seedFirstTimeReady()
        let sut = makeSUT()
        sut.didPresent(.openSource)

        sut.primaryTapped(.openSource)

        XCTAssertEqual(store.state.retired, [.openSource])
        XCTAssertFalse(store.state.queue.contains(.openSource))
        XCTAssertEqual(store.state.shownCount, 1, "The primary is no new presentation")
        XCTAssertNil(store.state.unansweredKind, "Answered")
    }

    func testNotNowOnARetiredKindChangesNothing() {
        let state = SupportSheetState(queue: [.gitHubStar], retired: [.openSource])

        XCTAssertEqual(SupportSheetScheduler.notNow(.openSource, in: state), state)
    }

    func testIneligibleHeadKeepsItsPlace() async {
        seedFirstTimeReady()
        store.state.queue = [.pushPlan, .tipJar, .openSource, .gitHubStar, .appStoreRating]
        eligibility.ineligible = [.pushPlan]

        let kind = await makeSUT().nextKind()

        XCTAssertEqual(kind, .tipJar)
        XCTAssertEqual(store.state.queue.first, .pushPlan, "Picking changes nothing")
        XCTAssertEqual(eligibility.asked, [.pushPlan, .tipJar], "Asked in order, up to the first eligible")
    }

    func testPickSkipsRetiredAndIneligible() {
        let kind = SupportSheetScheduler.pick(
            queue: [.openSource, .pushPlan, .tipJar, .gitHubStar],
            retired: [.openSource]
        ) { $0 != .pushPlan }

        XCTAssertEqual(kind, .tipJar)
    }

    func testNothingEligibleShowsNothingAndChangesNothing() async {
        seedFirstTimeReady()
        eligibility.ineligible = Set(SupportSheetKind.allCases)
        let before = store.state

        let kind = await makeSUT().nextKind()

        XCTAssertNil(kind)
        XCTAssertEqual(store.state, before)
    }

    func testAllRetiredIsDone() async {
        seedFirstTimeReady()
        store.state.retired = SupportSheetKind.catalog

        let kind = await makeSUT().nextKind()

        XCTAssertNil(kind)
        XCTAssertTrue(SupportSheetScheduler.normalizedQueue(stored: [], retired: SupportSheetKind.catalog).isEmpty)
        XCTAssertTrue(eligibility.asked.isEmpty)
    }

    // MARK: - Catalog migration

    func testAFreshQueueIsTheCatalog() {
        XCTAssertEqual(SupportSheetScheduler.normalizedQueue(stored: [], retired: []), SupportSheetKind.catalog)
    }

    func testNewKindsAreAppendedToAnExistingQueue() {
        // A queue stored by a version that knew only three kinds.
        let stored: [SupportSheetKind] = [.appStoreRating, .openSource]
        let queue = SupportSheetScheduler.normalizedQueue(stored: stored, retired: [.gitHubStar])

        XCTAssertEqual(queue, [.appStoreRating, .openSource, .pushPlan, .tipJar])
    }

    func testDuplicatesAreDropped() {
        XCTAssertEqual(
            SupportSheetScheduler.normalizedQueue(stored: [.tipJar, .tipJar, .openSource], retired: []),
            [.tipJar, .openSource, .gitHubStar, .appStoreRating, .pushPlan]
        )
    }

    // MARK: - Eligibility inputs

    func testPushPlanEligibility() async {
        let shown = InMemoryPushUpdatePromptStore(hasShown: true)
        let notShown = InMemoryPushUpdatePromptStore()

        let eligible = await LivePushPlanEligibility(isSupportedOS: true, gate: StubPushFeatureGate(isSubscribed: false),
                                                     promptStore: shown).isPushPlanEligible()
        let oldOS = await LivePushPlanEligibility(isSupportedOS: false, gate: StubPushFeatureGate(isSubscribed: false),
                                                  promptStore: shown).isPushPlanEligible()
        let subscribed = await LivePushPlanEligibility(isSupportedOS: true, gate: StubPushFeatureGate(isSubscribed: true),
                                                       promptStore: shown).isPushPlanEligible()
        let promptPending = await LivePushPlanEligibility(isSupportedOS: true, gate: StubPushFeatureGate(isSubscribed: false),
                                                          promptStore: notShown).isPushPlanEligible()

        XCTAssertTrue(eligible)
        XCTAssertFalse(oldOS)
        XCTAssertFalse(subscribed)
        XCTAssertFalse(promptPending)
    }

    func testTipJarEligibility() async {
        let suite = "SupportSheetSchedulerTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defer { defaults.removePersistentDomain(forName: suite) }
        let supporter = StubSupporterStatus(.notSupporter)
        let tipJar = TipJarPromptService(defaults: defaults, supporterStatus: supporter)
        let sut = LiveTipJarEligibility(tipJar: tipJar, supporterStatus: supporter)

        var eligible = await sut.isTipJarEligible()
        XCTAssertTrue(eligible)
        supporter.state = .supporter
        eligible = await sut.isTipJarEligible()
        XCTAssertFalse(eligible, "Subscriber")
        supporter.state = .unknown
        eligible = await sut.isTipJarEligible()
        XCTAssertFalse(eligible, "Not read yet, nothing to read it with")
        supporter.state = .notSupporter
        tipJar.recordCompletedTip()
        eligible = await sut.isTipJarEligible()
        XCTAssertFalse(eligible, "Already tipped")
        XCTAssertEqual(supporter.refreshCount, 0)
    }

    /// Asked at cold start, the launch's first read of the subscriptions may
    /// not have ended: an unknown state is read before deciding.
    func testTipJarEligibilityReadsAnUnknownStateFirst() async {
        let suite = "SupportSheetSchedulerTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defer { defaults.removePersistentDomain(forName: suite) }
        let supporter = StubSupporterStatus(.unknown)
        let refresher = ResolvingSupporterRefresher(supporter: supporter, resolvesTo: .notSupporter)
        let tipJar = TipJarPromptService(defaults: defaults, supporterStatus: supporter)
        let sut = LiveTipJarEligibility(tipJar: tipJar, supporterStatus: supporter, refresher: refresher)

        let eligible = await sut.isTipJarEligible()

        XCTAssertTrue(eligible)
        XCTAssertEqual(refresher.refreshCount, 1)

        _ = await sut.isTipJarEligible()
        XCTAssertEqual(refresher.refreshCount, 1, "A known state is not read again")
    }

    func testComposedEligibility() async {
        final class Push: PushPlanEligibilityProviding {
            func isPushPlanEligible() async -> Bool { false }
        }
        final class Tip: TipJarEligibilityProviding {
            func isTipJarEligible() async -> Bool { true }
        }
        let sut = SupportSheetEligibility(pushPlan: Push(), tipJar: Tip())

        for kind: SupportSheetKind in [.openSource, .gitHubStar, .appStoreRating] {
            let eligible = await sut.isEligible(kind)
            XCTAssertTrue(eligible, kind.rawValue)
            XCTAssertTrue(kind.isAlwaysEligible)
        }
        let push = await sut.isEligible(.pushPlan)
        let tip = await sut.isEligible(.tipJar)
        XCTAssertFalse(push)
        XCTAssertTrue(tip)
    }
}

/// Reads the subscriptions by setting the stub's state.
@MainActor
private final class ResolvingSupporterRefresher: SupporterStatusRefreshing {
    private let supporter: StubSupporterStatus
    private let state: SupporterState
    private(set) var refreshCount = 0

    init(supporter: StubSupporterStatus, resolvesTo state: SupporterState) {
        self.supporter = supporter
        self.state = state
    }

    func refreshSupporterState() async {
        refreshCount += 1
        supporter.state = state
    }
}
