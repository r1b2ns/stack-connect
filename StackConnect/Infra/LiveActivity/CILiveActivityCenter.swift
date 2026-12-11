import Combine
import Foundation
import UIKit

/// Told when a sync run finished (`SyncService`).
@MainActor
protocol CILiveActivitySyncObserving: AnyObject {
    func syncFinished(mode: SyncMode) async
}

/// Told when the person started a CI run from the app (`CodeCIActionRunner`).
@MainActor
protocol CIRunStartObserving: AnyObject {
    /// `returnedRun`: the run the host answered with, `nil` when it gave none
    /// (GitHub `workflow_dispatch`, GitHub / GitLab / Azure DevOps "restart
    /// failed", which rerun the same run id).
    func ciRunStarted(accountId: String, repository: CodeRepository, action: CodeCIAction, returnedRun: CodePipelineRun?)
}

/// Decides which CI runs get a Live Activity (flag `ciLiveActivity`), with no
/// server and no push: only the app starts and updates them.
///
/// - **Start** (only while the app is active: iOS refuses `Activity.request`
///   in the background, the error is logged): a run the person started from
///   the app (run workflow, restart), and every queued or running run a
///   foreground sync (`SyncMode.full`) finds without an activity. At most one
///   activity per run (`CIRunActivityAttributes.runKey`) and at most
///   `maxLiveActivities` live ones: running before queued, the newest first;
///   a run the person just started makes room by ending the oldest live one.
///   Nothing starts while Live Activities are off in Settings.
/// - **Update**: after every sync, foreground or background refresh, from
///   the stored snapshots (`CodeHostRepositorySnapshot`, with the stages the
///   sync read); a tracked run the sync doesn't store (an unwatched
///   repository) is read by id (`CILiveRunFetching`).
/// - **Final** (passed, failed, canceled, finished): updated once to the
///   final state, never ended (the person or iOS dismisses it), never
///   updated again and never started again for that run
///   (`CILiveActivityFinishedRuns`), unless the person restarts that run
///   from the app.
/// - **Flag OFF**: every CI activity ends at once (`.immediate`), nothing
///   starts, pending dispatches are dropped.
/// - **Dispatch without a run id** (GitHub `workflow_dispatch` answers 204):
///   kept as a `PendingDispatch` for `pendingDispatchLifetime` and matched
///   against the next runs read: same account and repository, same workflow
///   (id, else name), same branch / tag, started no earlier than
///   `dispatchMatchTolerance` before the dispatch, not followed yet; the
///   earliest such run wins (a later one is more likely someone else's).
///   "Next runs read" is the next sync and, while the app stays active, a
///   few targeted reads of the repository's recent runs (`resolveDelays`).
/// - **Return to the foreground** asks for a sync (at most every
///   `foregroundSyncMinimumInterval`) while the flag is ON, so the
///   activities follow each time the app opens.
/// - Does nothing in a unit-test host.
@MainActor
final class CILiveActivityCenter: CILiveActivitySyncObserving, CIRunStartObserving {

    static let shared: CILiveActivityCenter = {
        let isUnitTestHost = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        let storage: PersistentStorable = SwiftDataStorable.shared
        return CILiveActivityCenter(
            activities: isUnitTestHost ? DisabledCILiveActivities() : ActivityKitCILiveActivities(),
            storage: storage,
            fetcher: CodeHostCILiveRunFetcher(storage: storage),
            isHostEnabled: !isUnitTestHost
        )
    }()

    /// Live (not final) CI activities at once. iOS allows a handful per app;
    /// three runs is what fits a lock screen without burying everything else.
    static let maxLiveActivities = 3
    static let pendingDispatchLifetime: TimeInterval = 15 * 60
    /// Host clocks and our own differ a little.
    static let dispatchMatchTolerance: TimeInterval = 2 * 60
    static let foregroundSyncMinimumInterval: TimeInterval = 2 * 60

    /// A dispatched workflow whose run id is not known yet.
    struct PendingDispatch: Equatable {
        let accountId: String
        let repositoryId: String
        let workflowId: String
        let workflowName: String
        let ref: String
        let dispatchedAt: Date

        func matches(_ candidate: CILiveRunCandidate) -> Bool {
            let run = candidate.run
            guard candidate.accountId == accountId, candidate.repository.id == repositoryId, run.branch == ref else { return false }
            let sameWorkflow = run.workflowId.map { $0 == workflowId } ?? (run.name == workflowName)
            guard sameWorkflow else { return false }
            // A queued run may have no start yet: created now.
            guard let startedAt = run.startedAt else { return run.isLive }
            return startedAt >= dispatchedAt.addingTimeInterval(-CILiveActivityCenter.dispatchMatchTolerance)
        }
    }

    private(set) var pendingDispatches: [PendingDispatch] = []
    /// The targeted reads after a dispatch (tests await it).
    private(set) var resolutionTask: Task<Void, Never>?
    /// The explicit start after a CI action (tests await it).
    private(set) var startTask: Task<Void, Never>?

    private let activities: CILiveActivityControlling
    private let featureFlags: FeatureFlags
    private let storage: PersistentStorable
    private let fetcher: CILiveRunFetching
    private let finishedRuns: CILiveActivityFinishedRuns
    private let isAppActive: @MainActor () -> Bool
    private let requestSync: @MainActor () -> Void
    private let lastSyncedAt: @MainActor () -> Date?
    private let now: () -> Date
    private let resolveDelays: [TimeInterval]
    private let isHostEnabled: Bool
    private var cancellables: Set<AnyCancellable> = []
    private var lastForegroundSyncRequest: Date?

    init(
        activities: CILiveActivityControlling,
        featureFlags: FeatureFlags = .shared,
        storage: PersistentStorable,
        fetcher: CILiveRunFetching,
        finishedRuns: CILiveActivityFinishedRuns = CILiveActivityFinishedRuns(),
        isAppActive: @escaping @MainActor () -> Bool = { UIApplication.shared.applicationState == .active },
        requestSync: @escaping @MainActor () -> Void = { SyncService.shared.syncAll(trigger: .foreground, screen: nil) },
        lastSyncedAt: @escaping @MainActor () -> Date? = { SyncService.shared.state.lastSyncedAt },
        now: @escaping () -> Date = { Date() },
        resolveDelays: [TimeInterval] = [5, 15, 30],
        isHostEnabled: Bool = true
    ) {
        self.activities = activities
        self.featureFlags = featureFlags
        self.storage = storage
        self.fetcher = fetcher
        self.finishedRuns = finishedRuns
        self.isAppActive = isAppActive
        self.requestSync = requestSync
        self.lastSyncedAt = lastSyncedAt
        self.now = now
        self.resolveDelays = resolveDelays
        self.isHostEnabled = isHostEnabled
    }

    var isEnabled: Bool {
        isHostEnabled && featureFlags.isEnabled(.ciLiveActivity)
    }

    // MARK: - App wiring

    /// Called once at launch (`StackConnectApp`): follows the flag live and
    /// syncs on every return to the foreground. Activities left by an earlier
    /// launch end now when the flag is OFF.
    func start(
        flagChanges: AnyPublisher<Void, Never>? = nil,
        notificationCenter: NotificationCenter = .default
    ) {
        guard isHostEnabled, cancellables.isEmpty else { return }
        (flagChanges ?? FeatureFlagsStore.shared.changes)
            .sink { [weak self] in
                guard let self else { return }
                Task { await self.applyFeatureFlag() }
            }
            .store(in: &cancellables)
        notificationCenter.publisher(for: UIApplication.willEnterForegroundNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.appWillEnterForeground() }
            }
            .store(in: &cancellables)
        Task { await applyFeatureFlag() }
    }

    /// The flag changed: OFF ends every CI activity at once.
    func applyFeatureFlag() async {
        guard isHostEnabled, !featureFlags.isEnabled(.ciLiveActivity) else { return }
        await endAll()
    }

    /// The app came back: a sync, unless one finished moments ago.
    func appWillEnterForeground() {
        guard isEnabled else { return }
        let current = now()
        let recent = [lastSyncedAt(), lastForegroundSyncRequest].compactMap { $0 }.max()
        if let recent, current.timeIntervalSince(recent) < Self.foregroundSyncMinimumInterval {
            Log.print.info("[LiveActivity] Foreground sync skipped: synced moments ago")
            return
        }
        lastForegroundSyncRequest = current
        Log.print.info("[LiveActivity] Foreground: asking for a sync")
        requestSync()
    }

    // MARK: - Sync

    func syncFinished(mode: SyncMode) async {
        guard isHostEnabled else { return }
        guard isEnabled else {
            await endAll()
            return
        }
        let accounts = ((try? await storage.fetchAll(AccountModel.self)) ?? [])
            .filter { $0.providerType.codeHost != nil && SyncService.isSynced($0, featureFlags: featureFlags) }
        let accountIds = Set(accounts.map(\.id))
        let snapshots = accountIds.isEmpty ? [] : ((try? await storage.fetchAll(CodeHostRepositorySnapshot.self)) ?? [])
            .filter { accountIds.contains($0.accountId) }
        await reconcile(candidates: CILiveRunCandidate.all(in: snapshots), canStart: mode == .full && isAppActive())
    }

    /// Updates every live activity from `candidates` (or a read by id), then,
    /// when `canStart`, starts activities for resolved dispatches and live
    /// runs without one.
    func reconcile(candidates: [CILiveRunCandidate], canStart: Bool) async {
        guard isHostEnabled else { return }
        guard isEnabled else {
            await endAll()
            return
        }
        let byKey = Dictionary(candidates.map { ($0.runKey, $0) }, uniquingKeysWith: { first, _ in first })
        let resolved = resolvePendingDispatches(in: candidates)

        for handle in activities.current() where !handle.state.isFinal {
            var candidate = byKey[handle.runKey]
            if candidate == nil {
                candidate = await fetcher.run(id: handle.attributes.runId, accountId: handle.attributes.accountId,
                                              repositoryId: handle.attributes.repositoryId)
            }
            guard let candidate else {
                Log.print.notice("[LiveActivity] A live run could not be read: left as it was (it goes stale)")
                continue
            }
            await update(handle.runKey, with: candidate)
        }

        guard canStart else { return }
        await startActivities(explicit: resolved.filter(\.run.isLive), automatic: candidates.filter(\.run.isLive))
    }

    // MARK: - Runs started from the app

    func ciRunStarted(accountId: String, repository: CodeRepository, action: CodeCIAction, returnedRun: CodePipelineRun?) {
        guard isEnabled else { return }
        let run: CodePipelineRun
        switch action {
        case .cancel:
            return
        case .restartFailed(let target), .restartAll(let target):
            // Without an answer, the host reran the same run id.
            run = returnedRun ?? Self.restarted(target, at: now())
        case .dispatch(let workflow, let ref, _):
            guard let returnedRun else {
                let pending = PendingDispatch(accountId: accountId, repositoryId: repository.id, workflowId: workflow.id,
                                              workflowName: workflow.name, ref: ref.name, dispatchedAt: now())
                pendingDispatches.append(pending)
                Log.print.info("[LiveActivity] Dispatch without a run id: resolved on the next read")
                scheduleResolution(of: pending)
                return
            }
            run = returnedRun
        }
        let key = CIRunActivityAttributes.runKey(accountId: accountId, repositoryId: repository.id, runId: run.id)
        // The person asked for this run again: its earlier final activity
        // makes way for a new one.
        finishedRuns.remove(key)
        startTask = Task { [weak self] in
            guard let self else { return }
            if let existing = self.activities.current().first(where: { $0.runKey == key }), existing.state.isFinal {
                await self.activities.endImmediately(runKey: key)
            }
            let snapshotId = CodeHostRepositorySnapshot.storageId(accountId: accountId, repositoryId: repository.id)
            let history = ((try? await self.storage.fetch(CodeHostRepositorySnapshot.self, id: snapshotId)) ?? nil)?.runs ?? []
            let candidate = CILiveRunCandidate(accountId: accountId, repository: repository, run: run, history: history)
            guard self.isAppActive() else {
                Log.print.notice("[LiveActivity] Run started from the app while in the background: no activity")
                return
            }
            await self.startActivities(explicit: [candidate], automatic: [])
        }
    }

    /// A rerun of `run` (same id), just queued.
    static func restarted(_ run: CodePipelineRun, at date: Date) -> CodePipelineRun {
        var run = run
        run.state = .queued
        run.conclusion = nil
        run.rawStatus = CodePipelineState.queued.rawValue
        run.startedAt = date
        run.finishedAt = nil
        return run
    }

    // MARK: - Private

    private func update(_ runKey: String, with candidate: CILiveRunCandidate) async {
        let state = CILiveActivityContent.state(for: candidate, now: now())
        await activities.update(runKey: runKey, state: state, staleDate: CILiveActivityContent.staleDate(for: state))
        if state.isFinal {
            finishedRuns.insert(runKey)
            Log.print.info("[LiveActivity] Run ended (\(state.phase.rawValue, privacy: .public)): final state shown")
        }
    }

    private func startActivities(explicit: [CILiveRunCandidate], automatic: [CILiveRunCandidate]) async {
        guard isEnabled else { return }
        guard activities.areActivitiesEnabled else {
            Log.print.info("[LiveActivity] Live Activities are off in Settings: nothing started")
            return
        }
        var current = activities.current()
        var taken = Set(current.map(\.runKey))
        let ordered = Self.ordered(explicit).map { ($0, true) }
            + Self.ordered(automatic).filter { !finishedRuns.contains($0.runKey) }.map { ($0, false) }

        for (candidate, isExplicit) in ordered where taken.insert(candidate.runKey).inserted {
            let live = current.filter { !$0.state.isFinal }
            if live.count >= Self.maxLiveActivities {
                guard isExplicit, let oldest = live.min(by: { ($0.state.startedAt ?? .distantPast) < ($1.state.startedAt ?? .distantPast) }) else {
                    continue
                }
                await activities.endImmediately(runKey: oldest.runKey)
                current.removeAll { $0.runKey == oldest.runKey }
                Log.print.info("[LiveActivity] Cap reached: the oldest live activity made room for a run started from the app")
            }
            let attributes = CILiveActivityContent.attributes(for: candidate)
            let state = CILiveActivityContent.state(for: candidate, now: now())
            do {
                try activities.start(attributes, state: state, staleDate: CILiveActivityContent.staleDate(for: state))
                current.append(CILiveActivityHandle(attributes: attributes, state: state))
                Log.print.info("[LiveActivity] Started for a \(candidate.repository.host.rawValue, privacy: .public) run")
            } catch {
                Log.print.error("[LiveActivity] Start refused: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Running before queued, the newest first.
    static func ordered(_ candidates: [CILiveRunCandidate]) -> [CILiveRunCandidate] {
        candidates.sorted { lhs, rhs in
            let left = lhs.run.state == .running ? 0 : 1
            let right = rhs.run.state == .running ? 0 : 1
            if left != right { return left < right }
            let leftStart = lhs.run.startedAt ?? .distantFuture
            let rightStart = rhs.run.startedAt ?? .distantFuture
            if leftStart != rightStart { return leftStart > rightStart }
            return lhs.runKey < rhs.runKey
        }
    }

    /// The runs `candidates` resolve pending dispatches to (finished ones
    /// included: they resolve, but get no activity). Expired dispatches go.
    private func resolvePendingDispatches(in candidates: [CILiveRunCandidate]) -> [CILiveRunCandidate] {
        let current = now()
        pendingDispatches.removeAll { current.timeIntervalSince($0.dispatchedAt) > Self.pendingDispatchLifetime }
        guard !pendingDispatches.isEmpty else { return [] }
        var claimed = Set(activities.current().map(\.runKey))
        var resolved: [CILiveRunCandidate] = []
        pendingDispatches.removeAll { pending in
            let match = candidates
                .filter { pending.matches($0) && !claimed.contains($0.runKey) }
                .min { ($0.run.startedAt ?? .distantFuture) < ($1.run.startedAt ?? .distantFuture) }
            guard let match else { return false }
            claimed.insert(match.runKey)
            resolved.append(match)
            Log.print.info("[LiveActivity] Dispatched run resolved")
            return true
        }
        return resolved
    }

    /// While the app stays active, reads the repository's recent runs a few
    /// times until the dispatched run shows up.
    private func scheduleResolution(of pending: PendingDispatch) {
        guard !resolveDelays.isEmpty else { return }
        resolutionTask = Task { [weak self, resolveDelays] in
            for delay in resolveDelays {
                try? await Task.sleep(nanoseconds: UInt64(max(0, delay) * 1_000_000_000))
                guard let self, !Task.isCancelled, self.pendingDispatches.contains(pending),
                      self.isEnabled, self.isAppActive() else { return }
                let since = pending.dispatchedAt.addingTimeInterval(-Self.dispatchMatchTolerance)
                guard let read = await self.fetcher.recentRuns(accountId: pending.accountId, repositoryId: pending.repositoryId, since: since) else {
                    continue
                }
                let candidates = read.runs.map {
                    CILiveRunCandidate(accountId: pending.accountId, repository: read.repository, run: $0, history: read.runs)
                }
                let resolved = self.resolvePendingDispatches(in: candidates)
                if !resolved.isEmpty {
                    await self.startActivities(explicit: resolved.filter(\.run.isLive), automatic: [])
                    return
                }
            }
        }
    }

    private func endAll() async {
        pendingDispatches.removeAll()
        resolutionTask?.cancel()
        let current = activities.current()
        guard !current.isEmpty else { return }
        for handle in current {
            await activities.endImmediately(runKey: handle.runKey)
        }
        Log.print.info("[LiveActivity] Flag OFF: \(current.count) CI activities ended")
    }
}

/// The runs whose activity reached a final state: never started again
/// (persisted, the newest `cap`).
final class CILiveActivityFinishedRuns {

    static let key = "ciLiveActivity.finishedRunKeys"
    static let cap = 200

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private var keys: [String] {
        get { defaults.stringArray(forKey: Self.key) ?? [] }
        set { defaults.set(Array(newValue.suffix(Self.cap)), forKey: Self.key) }
    }

    func contains(_ runKey: String) -> Bool {
        keys.contains(runKey)
    }

    func insert(_ runKey: String) {
        guard !contains(runKey) else { return }
        keys.append(runKey)
    }

    func remove(_ runKey: String) {
        keys.removeAll { $0 == runKey }
    }
}
