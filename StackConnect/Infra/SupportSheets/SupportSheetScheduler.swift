import Foundation

/// Decides whether a support sheet shows in this launch and which one (plan
/// `support-sheets.md` §3).
///
/// Gate (all must hold, §3.2):
/// 1. The `supportSheets` flag is ON and the process is eligible (not a
///    unit-test host nor the DEBUG fake data mode).
/// 2. No support sheet shown yet in this process (at most one per run).
/// 3. Never consecutive runs: `launchCount - lastShownLaunch >=
///    minLaunches(k)`, at least 2.
/// 4. Time gap: `now - lastShownAt >= minDays(k)`.
/// 5. First time ever (`k = 0`): launch 5 or later and installed 3 days ago
///    or more (`firstSeenAt`).
/// 6. The cold start window is open (from the first `.active` of the
///    process until the first move to the background; no sync needed), and
///    7. the launch notice center grants the slot: both through
///    `SupportSheetLaunchNotice` (trigger `coldStart`, level `support`).
///
/// Picking (§3.3): the first kind of the queue that is not retired and is
/// eligible; an ineligible kind keeps its place. Presenting moves the kind to
/// the end of the queue (so the app killed with the sheet up counts as "Not
/// Now") and marks it unanswered until "Not Now" or the primary (reported at
/// the next launch otherwise, `takeUnansweredKind()`); "Not Now" (step 2
/// only) moves it to the end; the primary retires it for good.
/// When every kind is retired the feature is done for this install.
///
/// DEBUG only: a forced kind (`-SupportSheetForce <kind>`,
/// `SupportSheetForce`) is returned once per process whatever the gate, the
/// flag and the fake data mode say, and nothing is ever written.
@MainActor
final class SupportSheetScheduler {

    /// The backoff after the k-th sheet (both conditions apply).
    struct Backoff: Equatable, Sendable {
        let minLaunches: Int
        let minDays: Int
    }

    nonisolated static let firstTimeMinimumLaunch = 5
    nonisolated static let firstTimeMinimumInstallDays = 3
    /// Never two consecutive runs, whatever the table says.
    nonisolated static let minimumLaunchGap = 2

    private let store: SupportSheetStoring
    private let launchCounter: any LaunchCounting
    private let featureFlags: FeatureFlags
    private let isEnabledForProcess: Bool
    private let eligibility: any SupportSheetEligibilityProviding
    private let now: () -> Date
    /// DEBUG `-SupportSheetForce <kind>`: shown once, nothing recorded.
    private let forcedKind: SupportSheetKind?

    /// A sheet was presented in this process.
    private(set) var hasPresentedThisRun = false

    /// - Parameters:
    ///   - isEnabledForProcess: `false` in a unit-test host and in the DEBUG
    ///     fake data mode: nothing is shown nor written.
    ///   - forcedKind: the DEBUG force argument's kind (`nil` in Release).
    init(
        store: SupportSheetStoring,
        launchCounter: any LaunchCounting,
        featureFlags: FeatureFlags = .shared,
        isEnabledForProcess: Bool,
        eligibility: any SupportSheetEligibilityProviding,
        now: @escaping () -> Date = Date.init,
        forcedKind: SupportSheetKind? = nil
    ) {
        self.store = store
        self.launchCounter = launchCounter
        self.featureFlags = featureFlags
        self.isEnabledForProcess = isEnabledForProcess
        self.eligibility = eligibility
        self.now = now
        self.forcedKind = forcedKind
    }

    /// Whether this scheduler may write to its store: never while a kind is
    /// forced, nor outside an eligible process.
    private var canRecord: Bool { isEnabledForProcess && forcedKind == nil }

    // MARK: - Lifecycle

    /// Starts the install age of an existing user (the first launch that runs
    /// this code), whatever the flag says, so the 3 days are already counted
    /// when it turns ON.
    func recordFirstSeenIfNeeded() {
        guard canRecord else { return }
        var state = store.load()
        guard state.firstSeenAt == nil else { return }
        state.firstSeenAt = now()
        store.save(state)
    }

    /// The kind to show now, or `nil` (gate closed, nothing eligible). Changes
    /// no state: call `didPresent(_:)` once it is on screen.
    func nextKind() async -> SupportSheetKind? {
        if let forcedKind {
            guard !hasPresentedThisRun else { return nil }
            Log.print.info("[SupportSheets] Forced \(forcedKind.rawValue, privacy: .public)")
            return forcedKind
        }
        guard featureFlags.isEnabled(.supportSheets), isEnabledForProcess, !hasPresentedThisRun,
              launchCounter.hasRegisteredLaunch else { return nil }
        let state = store.load()
        guard Self.isGateOpen(state: state, launchCount: launchCounter.launchCount, now: now()) else {
            Log.print.info("[SupportSheets] Gate closed (launch #\(self.launchCounter.launchCount), shown \(state.shownCount))")
            return nil
        }
        let queue = Self.normalizedQueue(stored: state.queue, retired: state.retired)
        var eligible = Set<SupportSheetKind>()
        // Asked in queue order, up to the first eligible kind.
        for kind in queue {
            if await eligibility.isEligible(kind) {
                eligible.insert(kind)
                break
            }
        }
        let kind = Self.pick(queue: queue, retired: state.retired) { eligible.contains($0) }
        Log.print.info("[SupportSheets] Picked \(kind?.rawValue ?? "nothing", privacy: .public)")
        return kind
    }

    /// The sheet of `kind` is on screen.
    func didPresent(_ kind: SupportSheetKind) {
        hasPresentedThisRun = true
        guard canRecord else { return }
        store.save(Self.presenting(kind, in: store.load(), launchCount: launchCounter.launchCount, now: now()))
    }

    /// What analytics reports about presenting `kind` now: the counters as
    /// they will be once it is on screen (`didPresent(_:)` not called yet).
    /// A forced kind reads the real counters but writes nothing.
    func presentationContext(for kind: SupportSheetKind) -> SupportSheetPresentationContext {
        let state = store.load()
        return SupportSheetPresentationContext(
            kindShownCount: (state.shownByKind[kind] ?? 0) + 1,
            shownCount: state.shownCount + 1,
            launchCount: launchCounter.launchCount,
            isForced: forcedKind != nil
        )
    }

    /// The kind left unanswered by the previous run (the app killed with the
    /// sheet up), cleared so it is reported once. Call once at launch, before
    /// any sheet of this run is presented. `nil` while nothing may be
    /// recorded (forced kind, unit-test host, fake data mode).
    func takeUnansweredKind() -> SupportSheetKind? {
        guard canRecord else { return nil }
        var state = store.load()
        guard let kind = state.unansweredKind else { return nil }
        state.unansweredKind = nil
        store.save(state)
        return kind
    }

    /// "Not Now" (step 2).
    func notNow(_ kind: SupportSheetKind) {
        guard canRecord else { return }
        store.save(Self.notNow(kind, in: store.load()))
    }

    /// The primary of step 2: retired for good.
    func primaryTapped(_ kind: SupportSheetKind) {
        guard canRecord else { return }
        store.save(Self.primary(kind, in: store.load()))
    }

    // MARK: - Pure rules

    /// The backoff after `shownCount` sheets; `nil` before the first one (the
    /// first-time rule applies instead).
    nonisolated static func backoff(afterShownCount shownCount: Int) -> Backoff? {
        switch shownCount {
        case ..<1: return nil
        case 1: return Backoff(minLaunches: 3, minDays: 3)
        case 2: return Backoff(minLaunches: 4, minDays: 7)
        case 3: return Backoff(minLaunches: 6, minDays: 14)
        case 4: return Backoff(minLaunches: 10, minDays: 30)
        default: return Backoff(minLaunches: 16, minDays: 60)
        }
    }

    /// Rules 3–5 of the gate.
    nonisolated static func isGateOpen(state: SupportSheetState, launchCount: Int, now: Date) -> Bool {
        guard let backoff = backoff(afterShownCount: state.shownCount) else {
            guard launchCount >= firstTimeMinimumLaunch, let firstSeenAt = state.firstSeenAt else { return false }
            return now.timeIntervalSince(firstSeenAt) >= days(firstTimeMinimumInstallDays)
        }
        // A presentation with no record (a store written by hand) waits like
        // a fresh one.
        let lastLaunch = state.lastShownLaunch ?? launchCount
        let lastDate = state.lastShownAt ?? now
        let launchGap = max(minimumLaunchGap, backoff.minLaunches)
        return launchCount - lastLaunch >= launchGap
            && now.timeIntervalSince(lastDate) >= days(backoff.minDays)
    }

    /// The stored queue without retired or repeated kinds, with every catalog
    /// kind it lacks appended in catalog order (a fresh install gets the
    /// catalog; a later version's new kinds go to the end).
    nonisolated static func normalizedQueue(stored: [SupportSheetKind], retired: [SupportSheetKind]) -> [SupportSheetKind] {
        var queue: [SupportSheetKind] = []
        for kind in stored + SupportSheetKind.catalog where !retired.contains(kind) && !queue.contains(kind) {
            queue.append(kind)
        }
        return queue
    }

    /// The first kind of `queue` not retired and eligible.
    nonisolated static func pick(queue: [SupportSheetKind], retired: [SupportSheetKind],
                                 isEligible: (SupportSheetKind) -> Bool) -> SupportSheetKind? {
        queue.first { !retired.contains($0) && isEligible($0) }
    }

    /// Presenting `kind`: to the end of the queue, one more sheet shown, the
    /// kind waiting for an answer.
    nonisolated static func presenting(_ kind: SupportSheetKind, in state: SupportSheetState,
                                       launchCount: Int, now: Date) -> SupportSheetState {
        var state = notNow(kind, in: state)
        state.shownCount += 1
        state.shownByKind[kind, default: 0] += 1
        state.unansweredKind = kind
        state.lastShownLaunch = launchCount
        state.lastShownAt = now
        return state
    }

    /// "Not Now": `kind` to the end of the queue (idempotent), answered.
    nonisolated static func notNow(_ kind: SupportSheetKind, in state: SupportSheetState) -> SupportSheetState {
        var state = state
        if state.unansweredKind == kind {
            state.unansweredKind = nil
        }
        guard !state.retired.contains(kind) else { return state }
        var queue = normalizedQueue(stored: state.queue, retired: state.retired)
        queue.removeAll { $0 == kind }
        queue.append(kind)
        state.queue = queue
        return state
    }

    /// The primary: `kind` retired and out of the queue, answered.
    nonisolated static func primary(_ kind: SupportSheetKind, in state: SupportSheetState) -> SupportSheetState {
        var state = state
        if state.unansweredKind == kind {
            state.unansweredKind = nil
        }
        if !state.retired.contains(kind) {
            state.retired.append(kind)
        }
        state.queue = normalizedQueue(stored: state.queue, retired: state.retired)
        return state
    }

    private nonisolated static func days(_ count: Int) -> TimeInterval {
        TimeInterval(count) * 24 * 60 * 60
    }
}
