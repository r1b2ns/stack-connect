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
    /// Cancellation stops the run.
    func runBackgroundSync() async -> BackgroundSyncResult
}

/// `SyncService`'s lightweight run, as the `BGAppRefreshTask` does it.
@MainActor
final class SyncServiceBackgroundRunner: BackgroundSyncRunning {

    private let service: SyncService

    init(service: SyncService? = nil) {
        self.service = service ?? .shared
    }

    func runBackgroundSync() async -> BackgroundSyncResult {
        let task = service.syncAll(mode: .lightweight, trigger: .silentPush, screen: nil)
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        if Task.isCancelled { return .failed }
        let state = service.state
        guard state.lastRunAccountCount > 0 else { return .noData }
        return state.lastRunSucceeded ? .newData : .failed
    }
}

/// `application(_:didReceiveRemoteNotification:fetchCompletionHandler:)`
/// for the relay's `sync` pushes. Never runs in the DEBUG fake data mode nor
/// in a unit-test host (`isHostEnabled`), nor while `ciLiveActivity` is OFF.
@MainActor
final class SilentPushSyncHandler {

    static let kind = "sync"
    /// iOS gives a background push about 30 seconds.
    static let defaultTimeout: Duration = .seconds(25)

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
    private let featureFlags: FeatureFlags
    private let isHostEnabled: Bool
    private let timeout: Duration
    /// One run at a time: a push arriving during a run shares it.
    private var inFlight: Task<BackgroundSyncResult, Never>?

    init(runner: BackgroundSyncRunning? = nil, featureFlags: FeatureFlags = .shared, isHostEnabled: Bool = true,
         timeout: Duration = SilentPushSyncHandler.defaultTimeout) {
        self.injectedRunner = runner
        self.featureFlags = featureFlags
        self.isHostEnabled = isHostEnabled
        self.timeout = timeout
    }

    private lazy var runner: BackgroundSyncRunning = injectedRunner ?? SyncServiceBackgroundRunner()

    /// Whether `userInfo` is a relay `sync` push.
    nonisolated static func isSyncPush(_ userInfo: [AnyHashable: Any]) -> Bool {
        (userInfo["sc"] as? [String: Any])?["kind"] as? String == kind
    }

    /// `nil` when the push isn't a `sync` one (the caller answers `.noData`);
    /// else the run's result, `.failed` past the timeout.
    func handle(userInfo: [AnyHashable: Any]) async -> BackgroundSyncResult? {
        guard Self.isSyncPush(userInfo) else { return nil }
        return await run(source: "push")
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

    private func run(source: String) async -> BackgroundSyncResult {
        guard isHostEnabled else {
            Log.print.debug("[SilentPush] Sync push ignored: unit-test host or fake data mode")
            return .noData
        }
        guard featureFlags.isEnabled(.ciLiveActivity) else {
            Log.print.debug("[SilentPush] Sync push ignored: ciLiveActivity is off")
            return .noData
        }
        if let inFlight {
            return await inFlight.value
        }
        Log.print.notice("[SilentPush] Sync push received (\(source, privacy: .public))")
        let task = Task { await self.runBounded() }
        inFlight = task
        let result = await task.value
        inFlight = nil
        Log.print.notice("[SilentPush] Sync finished: \(String(describing: result), privacy: .public)")
        return result
    }

    /// The run, or `.failed` (and the run cancelled) once `timeout` passes,
    /// without waiting for the cancelled run to wind down.
    private func runBounded() async -> BackgroundSyncResult {
        let runner = runner
        let timeout = timeout
        return await withCheckedContinuation { continuation in
            let gate = ResumeOnce(continuation)
            let work = Task { @MainActor in
                gate.resume(with: await runner.runBackgroundSync())
            }
            Task { @MainActor in
                try? await Task.sleep(for: timeout)
                if gate.resume(with: .failed) {
                    Log.print.warning("[SilentPush] Sync timed out")
                    work.cancel()
                }
            }
        }
    }
}

/// Resumes a continuation once: the first of the run and the timeout wins.
@MainActor
private final class ResumeOnce {
    private var continuation: CheckedContinuation<BackgroundSyncResult, Never>?

    init(_ continuation: CheckedContinuation<BackgroundSyncResult, Never>) {
        self.continuation = continuation
    }

    /// `true` when this call resumed it.
    @discardableResult
    func resume(with result: BackgroundSyncResult) -> Bool {
        guard let continuation else { return false }
        self.continuation = nil
        continuation.resume(returning: result)
        return true
    }
}
