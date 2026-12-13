import UIKit

// The relay's silent pushes ("Background checks" in Settings › Push,
// category `background_sync`): about every 30 minutes per device (iOS
// throttles further) the relay sends `{aps: {content-available: 1}, sc: {v:
// 1, kind: "sync"}}` to the alert token. Each one runs the background
// refresh's work (`SyncService` lightweight run, which also posts the local
// status and review notifications), bounded so iOS keeps waking the app.

/// What one background run brought.
enum BackgroundSyncResult: Equatable, Sendable {
    case newData
    case noData
    case failed

    var fetchResult: UIBackgroundFetchResult {
        switch self {
        case .newData: return .newData
        case .noData:  return .noData
        case .failed:  return .failed
        }
    }
}

/// Runs the background refresh's work once.
@MainActor
protocol BackgroundSyncRunning: AnyObject {
    /// Cancellation stops the run. By `deadline` the run stops waiting for
    /// what is still running and reports what finished (`nil`: no limit).
    func runBackgroundSync(deadline: ContinuousClock.Instant?) async -> BackgroundSyncResult
}

/// `SyncService`'s lightweight run, as the `BGAppRefreshTask` does it.
@MainActor
final class SyncServiceBackgroundRunner: BackgroundSyncRunning {

    private let service: SyncService

    init(service: SyncService? = nil) {
        self.service = service ?? .shared
    }

    func runBackgroundSync(deadline: ContinuousClock.Instant?) async -> BackgroundSyncResult {
        let task = service.syncAll(mode: .lightweight, trigger: .silentPush, screen: nil, deadline: deadline)
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        if Task.isCancelled { return .failed }
        return Self.result(of: service.state)
    }

    /// A run still going (the push joined a foreground sync without a
    /// deadline and stopped waiting at its own) brought nothing yet and
    /// failed nothing; a run without store accounts brought nothing; one
    /// that stopped at its deadline brought new data when at least one store
    /// leg finished (its notifications were scheduled); otherwise any
    /// failure fails it.
    static func result(of state: SyncState) -> BackgroundSyncResult {
        if state.isSyncing {
            Log.print.notice("[SilentPush] The joined sync is still running at the deadline: no data yet")
            return .noData
        }
        guard state.lastRunAccountCount > 0 else { return .noData }
        if state.lastRunTimedOut {
            return state.lastRunSyncedAccountCount > 0 ? .newData : .failed
        }
        return state.lastRunSucceeded ? .newData : .failed
    }
}

/// The background time iOS gives the app, and background tasks to hold it:
/// `UIApplication` in the app, a fake in tests.
@MainActor
protocol BackgroundExecutionProviding: AnyObject {
    /// `.greatestFiniteMagnitude` in the foreground.
    var backgroundTimeRemaining: TimeInterval { get }
    func beginBackgroundTask(withName name: String,
                             expirationHandler: @escaping @MainActor () -> Void) -> UIBackgroundTaskIdentifier
    func endBackgroundTask(_ identifier: UIBackgroundTaskIdentifier)
}

/// `UIApplication.shared`'s background time and tasks.
@MainActor
final class UIApplicationBackgroundExecution: BackgroundExecutionProviding {

    var backgroundTimeRemaining: TimeInterval { UIApplication.shared.backgroundTimeRemaining }

    func beginBackgroundTask(withName name: String,
                             expirationHandler: @escaping @MainActor () -> Void) -> UIBackgroundTaskIdentifier {
        UIApplication.shared.beginBackgroundTask(withName: name) {
            // UIKit calls it on the main thread.
            MainActor.assumeIsolated { expirationHandler() }
        }
    }

    func endBackgroundTask(_ identifier: UIBackgroundTaskIdentifier) {
        UIApplication.shared.endBackgroundTask(identifier)
    }
}

/// `application(_:didReceiveRemoteNotification:fetchCompletionHandler:)`
/// for the relay's `sync` pushes. Never runs in the DEBUG fake data mode nor
/// in a unit-test host (`isHostEnabled`), nor while `ciLiveActivity` is OFF.
///
/// A run is bounded by the time iOS actually has left (a cold push launch can
/// eat most of the ~30 s), held by a background task whose expiration ends
/// it: the completion is called exactly once, whichever comes first of the
/// run, the deadline and the expiration.
@MainActor
final class SilentPushSyncHandler {

    static let kind = "sync"
    /// iOS gives a background push about 30 seconds, but a cold push launch
    /// can leave less than 25 s from this callback (seen on device: ~24.7 s),
    /// and `backgroundTimeRemaining` doesn't tell while the app still counts
    /// as foreground. 20 s (a 17 s sync deadline) keeps the run, its
    /// post-steps and the completion inside that.
    nonisolated static let defaultTimeout: Duration = .seconds(20)
    /// Kept back from `backgroundTimeRemaining` to call the completion in time.
    nonisolated static let safetyMargin: Duration = .seconds(3)
    /// The shortest run worth starting.
    nonisolated static let minimumBudget: Duration = .seconds(1)
    /// Kept back from the budget for the sync's own deadline, so it stops
    /// waiting, schedules its notifications and returns before the run's
    /// deadline cancels it.
    nonisolated static let syncDeadlineMargin: Duration = .seconds(3)

    static let shared: SilentPushSyncHandler = {
        let isUnitTestHost = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        #if DEBUG
        let isFakeDataMode = FakeDataMode.current.isEnabled
        #else
        let isFakeDataMode = false
        #endif
        return SilentPushSyncHandler(isHostEnabled: !isUnitTestHost && !isFakeDataMode)
    }()

    private let injectedRunner: BackgroundSyncRunning?
    private let injectedBackgroundExecution: BackgroundExecutionProviding?
    private let featureFlags: FeatureFlags
    private let isHostEnabled: Bool
    private let timeout: Duration
    private let safetyMargin: Duration
    private let minimumBudget: Duration
    private let syncDeadlineMargin: Duration
    /// One run at a time: a push arriving during a run shares it.
    private var inFlight: Run?

    init(runner: BackgroundSyncRunning? = nil, backgroundExecution: BackgroundExecutionProviding? = nil,
         featureFlags: FeatureFlags = .shared, isHostEnabled: Bool = true,
         timeout: Duration = SilentPushSyncHandler.defaultTimeout,
         safetyMargin: Duration = SilentPushSyncHandler.safetyMargin,
         minimumBudget: Duration = SilentPushSyncHandler.minimumBudget,
         syncDeadlineMargin: Duration = SilentPushSyncHandler.syncDeadlineMargin) {
        self.syncDeadlineMargin = syncDeadlineMargin
        self.injectedRunner = runner
        self.injectedBackgroundExecution = backgroundExecution
        self.featureFlags = featureFlags
        self.isHostEnabled = isHostEnabled
        self.timeout = timeout
        self.safetyMargin = safetyMargin
        self.minimumBudget = minimumBudget
    }

    private lazy var runner: BackgroundSyncRunning = injectedRunner ?? SyncServiceBackgroundRunner()
    private lazy var backgroundExecution: BackgroundExecutionProviding =
        injectedBackgroundExecution ?? UIApplicationBackgroundExecution()

    /// Whether `userInfo` is a relay `sync` push.
    nonisolated static func isSyncPush(_ userInfo: [AnyHashable: Any]) -> Bool {
        (userInfo["sc"] as? [String: Any])?["kind"] as? String == kind
    }

    /// The run's time: `timeout`, or less when iOS has less left
    /// (`remaining` minus `safetyMargin`, at least `minimumBudget`). `nil`
    /// when nothing worth a run is left. `remaining` is
    /// `.greatestFiniteMagnitude` in the foreground: `timeout`.
    nonisolated static func budget(remaining: TimeInterval, timeout: Duration,
                                   safetyMargin: Duration = SilentPushSyncHandler.safetyMargin,
                                   minimumBudget: Duration = SilentPushSyncHandler.minimumBudget) -> Duration? {
        guard remaining.isFinite, remaining < TimeInterval.greatestFiniteMagnitude / 2 else { return timeout }
        guard remaining > minimumBudget.timeInterval else { return nil }
        let available = Duration.seconds(remaining) - safetyMargin
        return min(timeout, max(minimumBudget, available))
    }

    /// The sync's own time within `budget`: `budget` minus `margin`, or half
    /// of `budget` when that leaves less than half.
    nonisolated static func syncBudget(within budget: Duration,
                                       margin: Duration = SilentPushSyncHandler.syncDeadlineMargin) -> Duration {
        max(budget - margin, budget / 2)
    }

    /// `nil` when the push isn't a `sync` one (the caller answers `.noData`);
    /// else the run's result, `.failed` past the deadline or the expiration.
    func handle(userInfo: [AnyHashable: Any]) async -> BackgroundSyncResult? {
        guard Self.isSyncPush(userInfo) else { return nil }
        return await run(source: "push")
    }

    /// As `handle(userInfo:)`, calling `completion` exactly once and
    /// synchronously on expiration (iOS suspends the app right after). `false`
    /// (and no call) when the push isn't a `sync` one.
    @discardableResult
    func handle(userInfo: [AnyHashable: Any], completion: @escaping @MainActor (BackgroundSyncResult) -> Void) -> Bool {
        guard Self.isSyncPush(userInfo) else { return false }
        run(source: "push", completion: completion)
        return true
    }

    /// A background wake without a payload
    /// (`application(_:performFetchWithCompletionHandler:)`): what the
    /// Simulator's `simctl push` of a content-available payload delivers
    /// (SpringBoard's background fetch task, no notification payload). The
    /// app never asks for legacy background fetches, so on a device only a
    /// wake like this one reaches it: the same bounded sync.
    func handleBackgroundWake() async -> BackgroundSyncResult {
        await run(source: "background wake")
    }

    /// As `handleBackgroundWake()`, calling `completion` exactly once.
    func handleBackgroundWake(completion: @escaping @MainActor (BackgroundSyncResult) -> Void) {
        run(source: "background wake", completion: completion)
    }

    private func run(source: String) async -> BackgroundSyncResult {
        await withCheckedContinuation { continuation in
            run(source: source) { continuation.resume(returning: $0) }
        }
    }

    private func run(source: String, completion: @escaping @MainActor (BackgroundSyncResult) -> Void) {
        guard isHostEnabled else {
            Log.print.debug("[SilentPush] Sync push ignored: unit-test host or fake data mode")
            completion(.noData)
            return
        }
        guard featureFlags.isEnabled(.ciLiveActivity) else {
            Log.print.debug("[SilentPush] Sync push ignored: ciLiveActivity is off")
            completion(.noData)
            return
        }
        if let inFlight {
            inFlight.waiters.append(completion)
            return
        }
        Log.print.notice("[SilentPush] Sync push received (\(source, privacy: .public))")

        let execution = backgroundExecution
        // Read before the background task, which may change it.
        let remaining = execution.backgroundTimeRemaining
        guard let budget = Self.budget(remaining: remaining, timeout: timeout, safetyMargin: safetyMargin,
                                       minimumBudget: minimumBudget) else {
            Log.print.warning("[SilentPush] No background time left (\(remaining, privacy: .public) s)")
            Log.print.notice("[SilentPush] Sync finished: failed")
            completion(.failed)
            return
        }
        Log.print.notice("[SilentPush] Sync budget: \(budget.timeInterval, format: .fixed(precision: 1), privacy: .public) s")

        let run = Run(completion: completion)
        inFlight = run
        let identifier = execution.beginBackgroundTask(withName: "SilentPushSync") { [weak self, weak run] in
            guard let self, let run else { return }
            Log.print.warning("[SilentPush] Background time expired")
            self.finish(run, with: .failed)
        }
        if run.isFinished {
            // Expired while beginning: end it now.
            if identifier != .invalid { execution.endBackgroundTask(identifier) }
            return
        }
        run.backgroundTask = identifier

        let runner = runner
        let syncDeadline = ContinuousClock.now.advanced(by: Self.syncBudget(within: budget, margin: syncDeadlineMargin))
        run.work = Task { [weak self] in
            let result = await runner.runBackgroundSync(deadline: syncDeadline)
            self?.finish(run, with: result)
        }
        run.deadline = Task { [weak self] in
            try? await Task.sleep(for: budget)
            guard !Task.isCancelled, let self, !run.isFinished else { return }
            Log.print.warning("[SilentPush] Sync timed out")
            self.finish(run, with: .failed)
        }
    }

    /// The first call wins: cancels the run and the deadline, ends the
    /// background task, answers every waiter once.
    private func finish(_ run: Run, with result: BackgroundSyncResult) {
        guard !run.isFinished else { return }
        run.isFinished = true
        if inFlight === run { inFlight = nil }
        run.work?.cancel()
        run.deadline?.cancel()
        Log.print.notice("[SilentPush] Sync finished: \(String(describing: result), privacy: .public)")
        let waiters = run.waiters
        run.waiters = []
        waiters.forEach { $0(result) }
        if let identifier = run.backgroundTask, identifier != .invalid {
            run.backgroundTask = nil
            backgroundExecution.endBackgroundTask(identifier)
        }
    }
}

/// One bounded run and whoever waits for it.
@MainActor
private final class Run {
    var waiters: [@MainActor (BackgroundSyncResult) -> Void]
    var work: Task<Void, Never>?
    var deadline: Task<Void, Never>?
    var backgroundTask: UIBackgroundTaskIdentifier?
    var isFinished = false

    init(completion: @escaping @MainActor (BackgroundSyncResult) -> Void) {
        waiters = [completion]
    }
}

private extension Duration {
    var timeInterval: TimeInterval {
        let (seconds, attoseconds) = components
        return TimeInterval(seconds) + TimeInterval(attoseconds) / 1e18
    }
}
