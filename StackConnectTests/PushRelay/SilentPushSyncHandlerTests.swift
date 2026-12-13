import XCTest
import UIKit
@testable import StackConnect

/// The relay's silent `sync` pushes ("Background checks"):
/// `SilentPushSyncHandler` runs the background refresh's work, bounded.
@MainActor
final class SilentPushSyncHandlerTests: XCTestCase {

    private let syncPush: [AnyHashable: Any] = ["aps": ["content-available": 1], "sc": ["v": 1, "kind": "sync"]]

    private func makeHandler(_ runner: StubBackgroundSyncRunner, flag: Bool = true, isHostEnabled: Bool = true,
                             timeout: Duration = .seconds(5),
                             execution: FakeBackgroundExecution = FakeBackgroundExecution(),
                             safetyMargin: Duration = SilentPushSyncHandler.safetyMargin,
                             minimumBudget: Duration = SilentPushSyncHandler.minimumBudget) -> SilentPushSyncHandler {
        SilentPushSyncHandler(runner: runner, backgroundExecution: execution,
                              featureFlags: .testing([.ciLiveActivity: flag]), isHostEnabled: isHostEnabled,
                              timeout: timeout, safetyMargin: safetyMargin, minimumBudget: minimumBudget)
    }

    func testASyncPushRunsTheSyncAndReportsItsResult() async {
        for result in [BackgroundSyncResult.newData, .noData, .failed] {
            let runner = StubBackgroundSyncRunner(result: result)
            let sut = makeHandler(runner)

            let answer = await sut.handle(userInfo: syncPush)

            XCTAssertEqual(answer, result)
            XCTAssertEqual(runner.runs, 1)
        }
    }

    /// Regression: the Simulator's `simctl push` of a content-available
    /// payload arrives as a payload-less background wake
    /// (`performFetchWithCompletionHandler`), which answered NoData.
    func testABackgroundWakeRunsTheSameSync() async {
        let runner = StubBackgroundSyncRunner(result: .newData)
        let sut = makeHandler(runner)

        let answer = await sut.handleBackgroundWake()

        XCTAssertEqual(answer, .newData)
        XCTAssertEqual(runner.runs, 1)
    }

    func testABackgroundWakeFollowsTheSameGuards() async {
        let runner = StubBackgroundSyncRunner(result: .newData)

        let host = await makeHandler(runner, isHostEnabled: false).handleBackgroundWake()
        let flagOff = await makeHandler(runner, flag: false).handleBackgroundWake()

        XCTAssertEqual(host, .noData)
        XCTAssertEqual(flagOff, .noData)
        XCTAssertEqual(runner.runs, 0)
    }

    func testOtherPushesAreIgnored() async {
        let runner = StubBackgroundSyncRunner(result: .newData)
        let sut = makeHandler(runner)

        let revenue = await sut.handle(userInfo: ["sc": ["v": 1, "kind": "revenue"]])
        let local = await sut.handle(userInfo: ["deeplink": "stackconnect://home"])

        XCTAssertNil(revenue)
        XCTAssertNil(local)
        XCTAssertEqual(runner.runs, 0)
        XCTAssertFalse(SilentPushSyncHandler.isSyncPush(["sc": ["kind": "revenue"]]))
        XCTAssertTrue(SilentPushSyncHandler.isSyncPush(syncPush))
    }

    func testNothingRunsInAUnitTestHostFakeDataModeOrWithTheFlagOff() async {
        let runner = StubBackgroundSyncRunner(result: .newData)

        let host = await makeHandler(runner, isHostEnabled: false).handle(userInfo: syncPush)
        let flagOff = await makeHandler(runner, flag: false).handle(userInfo: syncPush)

        XCTAssertEqual(host, .noData)
        XCTAssertEqual(flagOff, .noData)
        XCTAssertEqual(runner.runs, 0)
    }

    func testARunPastTheTimeoutFailsAndIsCancelled() async {
        let runner = StubBackgroundSyncRunner(result: .newData, delay: .seconds(10))
        let sut = makeHandler(runner, timeout: .milliseconds(100))
        let clock = ContinuousClock()
        let start = clock.now

        let answer = await sut.handle(userInfo: syncPush)

        XCTAssertEqual(answer, .failed)
        XCTAssertLessThan(clock.now - start, .seconds(5), "Answers at the timeout, without waiting for the run")
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(runner.wasCancelled)
    }

    func testAPushDuringARunSharesIt() async {
        let runner = StubBackgroundSyncRunner(result: .newData, delay: .milliseconds(200))
        let sut = makeHandler(runner)

        async let first = sut.handle(userInfo: syncPush)
        async let second = sut.handle(userInfo: syncPush)
        let answers = await [first, second]

        XCTAssertEqual(answers, [.newData, .newData])
        XCTAssertEqual(runner.runs, 1)
    }

    // MARK: - Budget from the time iOS has left (regression: a cold push
    // launch ate ~26 s of the ~30 s, the fixed 25 s timeout never fired and
    // iOS suspended the app before the completion handler was called)

    func testTheBudgetComesFromTheTimeLeft() {
        XCTAssertEqual(SilentPushSyncHandler.budget(remaining: 5, timeout: .seconds(25)), .seconds(2))
        XCTAssertEqual(SilentPushSyncHandler.budget(remaining: 29, timeout: .seconds(25)), .seconds(25))
        XCTAssertEqual(SilentPushSyncHandler.budget(remaining: 3.5, timeout: .seconds(25)), .seconds(1), "Floor")
        XCTAssertEqual(SilentPushSyncHandler.budget(remaining: .greatestFiniteMagnitude, timeout: .seconds(25)),
                       .seconds(25), "Foreground")
        XCTAssertNil(SilentPushSyncHandler.budget(remaining: 0, timeout: .seconds(25)))
        XCTAssertNil(SilentPushSyncHandler.budget(remaining: 0.5, timeout: .seconds(25)))
    }

    func testASlowRunFailsAtTheBudgetTakenFromTheTimeLeft() async {
        // 0.5 s left - 0.3 s margin = 0.2 s budget, far below the 5 s timeout.
        let runner = StubBackgroundSyncRunner(result: .newData, delay: .seconds(10))
        let execution = FakeBackgroundExecution(remaining: 0.5)
        let sut = makeHandler(runner, timeout: .seconds(5), execution: execution,
                              safetyMargin: .milliseconds(300), minimumBudget: .milliseconds(100))
        let clock = ContinuousClock()
        let start = clock.now
        var answers: [BackgroundSyncResult] = []

        let result: BackgroundSyncResult = await withCheckedContinuation { continuation in
            sut.handleBackgroundWake { result in
                answers.append(result)
                continuation.resume(returning: result)
            }
        }

        XCTAssertEqual(result, .failed)
        XCTAssertLessThan(clock.now - start, .seconds(2), "Answers at the budget, not at the 5 s timeout")
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(answers, [.failed], "Completion called exactly once")
        XCTAssertTrue(runner.wasCancelled)
        XCTAssertEqual(execution.began, 1)
        XCTAssertEqual(execution.ended, execution.identifiers)
    }

    func testInTheForegroundTheDefaultTimeoutApplies() async {
        let runner = StubBackgroundSyncRunner(result: .newData, delay: .milliseconds(300))
        let execution = FakeBackgroundExecution(remaining: .greatestFiniteMagnitude)
        // A margin larger than the run: only the default timeout must apply.
        let sut = makeHandler(runner, timeout: .seconds(5), execution: execution, safetyMargin: .seconds(100))

        let answer = await sut.handle(userInfo: syncPush)

        XCTAssertEqual(answer, .newData)
        XCTAssertEqual(execution.ended, execution.identifiers)
    }

    func testWithNoTimeLeftItFailsAtOnceWithoutRunning() async {
        let runner = StubBackgroundSyncRunner(result: .newData)
        let execution = FakeBackgroundExecution(remaining: 0)
        let sut = makeHandler(runner, execution: execution)
        var answers: [BackgroundSyncResult] = []

        let handled = sut.handle(userInfo: syncPush) { answers.append($0) }

        XCTAssertTrue(handled)
        XCTAssertEqual(answers, [.failed], "Called synchronously")
        XCTAssertEqual(runner.runs, 0)
        XCTAssertEqual(execution.began, 0)
    }

    func testOnExpirationTheCompletionIsCalledOnceAndTheTaskEnded() async {
        let runner = StubBackgroundSyncRunner(result: .newData, delay: .seconds(10))
        let execution = FakeBackgroundExecution(remaining: 25)
        let sut = makeHandler(runner, timeout: .seconds(5), execution: execution)
        var answers: [BackgroundSyncResult] = []

        sut.handle(userInfo: syncPush) { answers.append($0) }
        await Task.yield()
        execution.expire()

        XCTAssertEqual(answers, [.failed], "Called synchronously in the expiration handler")
        XCTAssertEqual(execution.ended, execution.identifiers)
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(answers, [.failed], "Never called again")
        XCTAssertTrue(runner.wasCancelled)
        XCTAssertEqual(execution.ended.count, 1)

        // A new push after the expiration starts a new run.
        runner.delay = nil
        let next = await sut.handle(userInfo: syncPush)
        XCTAssertEqual(next, .newData)
        XCTAssertEqual(runner.runs, 2)
    }

    func testAFinishedRunCallsTheCompletionOnceAndEndsTheTask() async {
        let runner = StubBackgroundSyncRunner(result: .newData)
        let execution = FakeBackgroundExecution(remaining: 25)
        let sut = makeHandler(runner, timeout: .milliseconds(200), execution: execution)
        var answers: [BackgroundSyncResult] = []

        let result: BackgroundSyncResult = await withCheckedContinuation { continuation in
            sut.handle(userInfo: syncPush) { result in
                answers.append(result)
                continuation.resume(returning: result)
            }
        }
        // Past the deadline and an (illegal) late expiration: nothing more.
        try? await Task.sleep(for: .milliseconds(300))
        execution.expire()

        XCTAssertEqual(result, .newData)
        XCTAssertEqual(answers, [.newData])
        XCTAssertEqual(execution.ended, execution.identifiers)
        XCTAssertEqual(execution.ended.count, 1)
    }

    /// Regression: the sync got no deadline of its own, so one slow leg made
    /// the handler cancel the whole run (and lose every notification).
    func testTheRunnerGetsADeadlineBeforeTheHandlersOwn() async {
        let runner = StubBackgroundSyncRunner(result: .newData)
        let execution = FakeBackgroundExecution(remaining: 20)
        let sut = makeHandler(runner, timeout: .seconds(25), execution: execution)
        let before = ContinuousClock.now

        _ = await sut.handle(userInfo: syncPush)

        // Budget: 20 s - 3 s (safety margin) = 17 s; the sync's: 17 - 3 = 14 s.
        guard let deadline = runner.deadlines.first ?? nil else {
            return XCTFail("The runner got no deadline")
        }
        let offset = before.duration(to: deadline)
        XCTAssertGreaterThanOrEqual(offset, .seconds(14))
        XCTAssertLessThan(offset, .seconds(15))
    }

    /// Regression (device log): a cold push launch left ~24.7 s from the
    /// callback while `backgroundTimeRemaining` still read "foreground", so
    /// the 25 s default applied; the 22 s sync deadline plus an unbounded
    /// widget snapshot ran past iOS's limit and the completion came too late.
    func testTheDefaultsLeaveTheRunWellInsideACutShortWake() {
        XCTAssertEqual(SilentPushSyncHandler.defaultTimeout, .seconds(20))
        XCTAssertEqual(SilentPushSyncHandler.budget(remaining: .greatestFiniteMagnitude,
                                                    timeout: SilentPushSyncHandler.defaultTimeout),
                       .seconds(20), "Foreground: the default applies")
        XCTAssertEqual(SilentPushSyncHandler.syncBudget(within: SilentPushSyncHandler.defaultTimeout), .seconds(17))
        XCTAssertLessThan(SilentPushSyncHandler.defaultTimeout, .milliseconds(24_700))
    }

    func testSyncBudgetKeepsAMarginOrHalfOfAShortBudget() {
        XCTAssertEqual(SilentPushSyncHandler.syncBudget(within: .seconds(25), margin: .seconds(3)), .seconds(22))
        XCTAssertEqual(SilentPushSyncHandler.syncBudget(within: .seconds(4), margin: .seconds(3)), .seconds(2))
        XCTAssertEqual(SilentPushSyncHandler.syncBudget(within: .seconds(1), margin: .seconds(3)), .milliseconds(500))
    }

    // MARK: - SyncServiceBackgroundRunner's result

    func testRunnerResultOfAFinishedRun() {
        var state = SyncState()
        XCTAssertEqual(SyncServiceBackgroundRunner.result(of: state), .noData, "No store accounts")
        state.lastRunAccountCount = 2
        XCTAssertEqual(SyncServiceBackgroundRunner.result(of: state), .newData)
        state.lastRunFailedAccountCount = 1
        XCTAssertEqual(SyncServiceBackgroundRunner.result(of: state), .failed)
    }

    /// A run that stopped at its deadline with finished legs scheduled their
    /// notifications: new data, not a failure.
    func testRunnerResultOfAPartialRun() {
        var state = SyncState()
        state.lastRunAccountCount = 3
        state.lastRunTimedOut = true
        state.lastRunUnfinishedAccountCount = 1
        XCTAssertEqual(SyncServiceBackgroundRunner.result(of: state), .newData)

        state.lastRunFailedAccountCount = 2
        XCTAssertEqual(SyncServiceBackgroundRunner.result(of: state), .failed, "Nothing finished cleanly")
    }

    func testFetchResults() {
        XCTAssertEqual(BackgroundSyncResult.newData.fetchResult, .newData)
        XCTAssertEqual(BackgroundSyncResult.noData.fetchResult, .noData)
        XCTAssertEqual(BackgroundSyncResult.failed.fetchResult, .failed)
    }
}

@MainActor
private final class StubBackgroundSyncRunner: BackgroundSyncRunning {
    let result: BackgroundSyncResult
    var delay: Duration?
    private(set) var runs = 0
    private(set) var wasCancelled = false
    private(set) var deadlines: [ContinuousClock.Instant?] = []

    init(result: BackgroundSyncResult, delay: Duration? = nil) {
        self.result = result
        self.delay = delay
    }

    func runBackgroundSync(deadline: ContinuousClock.Instant?) async -> BackgroundSyncResult {
        runs += 1
        deadlines.append(deadline)
        if let delay {
            do {
                try await Task.sleep(for: delay)
            } catch {
                wasCancelled = true
                return .failed
            }
        }
        return result
    }
}

/// The time left and background tasks, without `UIApplication`.
@MainActor
private final class FakeBackgroundExecution: BackgroundExecutionProviding {
    var backgroundTimeRemaining: TimeInterval
    private(set) var identifiers: [UIBackgroundTaskIdentifier] = []
    private(set) var ended: [UIBackgroundTaskIdentifier] = []
    private var expirationHandlers: [@MainActor () -> Void] = []
    var began: Int { identifiers.count }

    init(remaining: TimeInterval = .greatestFiniteMagnitude) {
        backgroundTimeRemaining = remaining
    }

    func beginBackgroundTask(withName name: String,
                             expirationHandler: @escaping @MainActor () -> Void) -> UIBackgroundTaskIdentifier {
        let identifier = UIBackgroundTaskIdentifier(rawValue: identifiers.count + 1)
        identifiers.append(identifier)
        expirationHandlers.append(expirationHandler)
        return identifier
    }

    func endBackgroundTask(_ identifier: UIBackgroundTaskIdentifier) {
        ended.append(identifier)
    }

    /// What iOS does when the time runs out.
    func expire() {
        expirationHandlers.forEach { $0() }
    }
}
