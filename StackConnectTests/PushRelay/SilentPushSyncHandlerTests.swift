import XCTest
@testable import StackConnect

/// The relay's silent `sync` pushes ("Background checks"):
/// `SilentPushSyncHandler` runs the background refresh's work, bounded.
@MainActor
final class SilentPushSyncHandlerTests: XCTestCase {

    private let syncPush: [AnyHashable: Any] = ["aps": ["content-available": 1], "sc": ["v": 1, "kind": "sync"]]

    private func makeHandler(_ runner: StubBackgroundSyncRunner, flag: Bool = true, isHostEnabled: Bool = true,
                             timeout: Duration = .seconds(5)) -> SilentPushSyncHandler {
        SilentPushSyncHandler(runner: runner, featureFlags: .testing([.ciLiveActivity: flag]), isHostEnabled: isHostEnabled,
                              timeout: timeout)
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

    func testFetchResults() {
        XCTAssertEqual(BackgroundSyncResult.newData.fetchResult, .newData)
        XCTAssertEqual(BackgroundSyncResult.noData.fetchResult, .noData)
        XCTAssertEqual(BackgroundSyncResult.failed.fetchResult, .failed)
    }
}

@MainActor
private final class StubBackgroundSyncRunner: BackgroundSyncRunning {
    let result: BackgroundSyncResult
    let delay: Duration?
    private(set) var runs = 0
    private(set) var wasCancelled = false

    init(result: BackgroundSyncResult, delay: Duration? = nil) {
        self.result = result
        self.delay = delay
    }

    func runBackgroundSync() async -> BackgroundSyncResult {
        runs += 1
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
