import SwiftUI

/// The single arbiter of the modals shown at launch (plan `support-sheets.md`
/// §4): onboarding, release notes, the push prompt after an update, the Apple
/// ID "sign in again" prompt, the account expiry sheet, the review request
/// and the support sheets.
///
/// Rules:
/// - One notice at a time (`current`), drawn by the root host
///   (`.launchNoticeHost(center:)`).
/// - Among the providers asked, the lowest level wins; ties keep the
///   registration order. No preemption: a higher-priority candidate that
///   arrives while one shows waits until it finishes.
/// - Budgets per launch (`LaunchNoticeLevel.isAllowed(afterShown:)`).
/// - Ready means: the scene is active, the app is not locked, the root
///   host is not suppressed, no notice is on screen, nothing else is
///   presented in the scene (`ScenePresentationProbe`), and the settle delay
///   after the previous notice left has elapsed.
/// - Triggers (`LaunchNoticeTrigger`): cold start candidates are asked from
///   the first `.active` until the first move to the background; post-sync
///   candidates after a successful foreground sync, until the next move to
///   the background. So a promo candidate (levels 4–6) not shown before the
///   app goes to the background is dropped for this launch.
@MainActor
final class LaunchNoticeCenter: ObservableObject, LaunchNoticeArbitrating {

    /// The live center, fed by the root host. Providers are registered by
    /// `StackConnectApp` (never in a unit-test host).
    static let shared = LaunchNoticeCenter(
        isLocked: { AppLockController.shared.isLocked },
        isScenePresenting: { ScenePresentationProbe.isPresenting }
    )

    /// The notice on screen.
    @Published private(set) var current: LaunchNotice?

    /// Levels presented in this launch (process), in order.
    private(set) var shownLevels: [LaunchNoticeLevel] = []

    private var providers: [any LaunchNoticeProviding] = []
    private let isLocked: () -> Bool
    private let isScenePresenting: () -> Bool
    private let settleDelay: Duration
    private let probeRetryDelay: Duration
    private let sleep: (Duration) async -> Void
    private let now: () -> ContinuousClock.Instant

    private var isSceneActive = false
    private var isSuppressed = false
    private var hasBecomeActive = false
    private var isColdStartWindowOpen = false
    private var isSyncArmed = false
    private var settleUntil: ContinuousClock.Instant?
    private var needsEvaluation = false
    private var isAskingProviders = false
    private var evaluationTask: Task<Void, Never>?

    /// - Parameters:
    ///   - isLocked: the app lock covers the app.
    ///   - isScenePresenting: something is presented in the scene (a sheet or
    ///     cover that isn't ours, or ours still leaving).
    ///   - settleDelay: wait after a notice left before the next one.
    ///   - probeRetryDelay: how often to look again while something else is
    ///     presented in the scene and an evaluation is pending.
    ///   - sleep: injectable for tests.
    init(
        isLocked: @escaping () -> Bool,
        isScenePresenting: @escaping () -> Bool,
        settleDelay: Duration = .milliseconds(800),
        probeRetryDelay: Duration = .seconds(1),
        sleep: @escaping (Duration) async -> Void = { try? await Task.sleep(for: $0) },
        now: @escaping () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) {
        self.isLocked = isLocked
        self.isScenePresenting = isScenePresenting
        self.settleDelay = settleDelay
        self.probeRetryDelay = probeRetryDelay
        self.sleep = sleep
        self.now = now
    }

    // MARK: - Registration

    func register(_ provider: any LaunchNoticeProviding) {
        guard !providers.contains(where: { $0.id == provider.id }) else { return }
        provider.center = self
        providers.append(provider)
    }

    /// Something is presented by the center (screen-level sheets may wait).
    var isPresenting: Bool { current != nil }

    // MARK: - Inputs (root host)

    func sceneDidBecomeActive() {
        isSceneActive = true
        if !hasBecomeActive {
            hasBecomeActive = true
            isColdStartWindowOpen = true
        }
        setNeedsEvaluation()
    }

    func sceneDidBecomeInactive() {
        isSceneActive = false
    }

    /// Promo candidates not shown yet are dropped for this launch.
    func sceneDidEnterBackground() {
        isSceneActive = false
        if isColdStartWindowOpen || isSyncArmed {
            Log.print.info("[LaunchNotices] Background: pending promo candidates dropped for this launch")
        }
        isColdStartWindowOpen = false
        isSyncArmed = false
    }

    /// The root host is suppressed (DEBUG fake push pages on their own).
    func setSuppressed(_ suppressed: Bool) {
        isSuppressed = suppressed
        if !suppressed { setNeedsEvaluation() }
    }

    /// The lock (or anything read through the closures) changed.
    func inputsDidChange() {
        setNeedsEvaluation()
    }

    // MARK: - LaunchNoticeArbitrating

    func successfulForegroundSyncDidEnd() {
        guard isSceneActive else { return }
        isSyncArmed = true
        setNeedsEvaluation()
    }

    func claimInstantSlot(level: LaunchNoticeLevel, providerId: String) -> Bool {
        guard isReady, !isAskingProviders, level.isAllowed(afterShown: shownLevels) else {
            Log.print.info("[LaunchNotices] Instant slot denied for \(providerId, privacy: .public)")
            return false
        }
        shownLevels.append(level)
        Log.print.info("[LaunchNotices] Instant slot granted to \(providerId, privacy: .public)")
        return true
    }

    // MARK: - Providers

    /// A provider has something pending, or an input changed.
    func setNeedsEvaluation() {
        needsEvaluation = true
        guard evaluationTask == nil else { return }
        evaluationTask = Task { [weak self] in
            await self?.evaluationLoop()
        }
    }

    /// Ends the notice on screen. Ignored when `notice` is not the current one.
    func finish(_ notice: LaunchNotice, outcome: LaunchNoticeOutcome) {
        guard current?.id == notice.id else { return }
        current = nil
        settleUntil = now() + settleDelay
        Log.print.info("[LaunchNotices] \(notice.providerId, privacy: .public) ended (\(String(describing: outcome), privacy: .public))")
        provider(for: notice)?.didFinish(notice, outcome: outcome)
        setNeedsEvaluation()
    }

    /// The view of `notice`, built by its provider.
    func view(for notice: LaunchNotice) -> AnyView {
        guard let provider = provider(for: notice) else { return AnyView(EmptyView()) }
        return provider.makeView(for: notice) { [weak self] outcome in
            self?.finish(notice, outcome: outcome)
        }
    }

    /// Waits until no evaluation is running (tests).
    func waitUntilIdle() async {
        while let task = evaluationTask {
            await task.value
        }
    }

    // MARK: - Readiness

    private enum Readiness {
        case ready
        /// Only something else presented in the scene: look again later.
        case waitingForScene
        /// Inactive, locked, suppressed or showing: a later input restarts.
        case blocked
    }

    var isReady: Bool { readiness == .ready && !isSettling }

    private var isSettling: Bool {
        guard let settleUntil else { return false }
        return now() < settleUntil
    }

    private var readiness: Readiness {
        guard isSceneActive, !isSuppressed, current == nil, !isLocked() else { return .blocked }
        guard !isScenePresenting() else { return .waitingForScene }
        return .ready
    }

    // MARK: - Evaluation

    private func evaluationLoop() async {
        defer { evaluationTask = nil }
        while needsEvaluation {
            if let settleUntil, now() < settleUntil {
                await sleep(settleUntil - now())
                continue
            }
            switch readiness {
            case .blocked:
                return
            case .waitingForScene:
                await sleep(probeRetryDelay)
            case .ready:
                needsEvaluation = false
                await askProviders()
            }
        }
    }

    private func askProviders() async {
        isAskingProviders = true
        defer { isAskingProviders = false }
        let context = LaunchNoticeContext(isReady: { [weak self] in
            guard let self else { return false }
            return self.readiness == .ready
        })
        for provider in orderedProviders() {
            guard provider.trigger.isArmed(isColdStartWindowOpen: isColdStartWindowOpen, isSyncArmed: isSyncArmed),
                  provider.level.isAllowed(afterShown: shownLevels) else { continue }
            guard let notice = await provider.candidate(context: context) else { continue }
            guard readiness == .ready else {
                // Something took the screen while the candidate was read:
                // the provider is told it ended unseen, and asked again later.
                Log.print.info("[LaunchNotices] \(provider.id, privacy: .public) lost its slot before presenting")
                provider.didFinish(notice, outcome: .dismissed)
                needsEvaluation = true
                return
            }
            present(notice, by: provider)
            return
        }
    }

    private func present(_ notice: LaunchNotice, by provider: any LaunchNoticeProviding) {
        current = notice
        shownLevels.append(notice.level)
        Log.print.info("[LaunchNotices] Presenting \(provider.id, privacy: .public) (level \(notice.level.rawValue))")
        provider.didPresent(notice)
    }

    /// Lowest level first; ties keep the registration order (stable sort).
    private func orderedProviders() -> [any LaunchNoticeProviding] {
        providers.enumerated()
            .sorted { lhs, rhs in
                lhs.element.level == rhs.element.level ? lhs.offset < rhs.offset : lhs.element.level < rhs.element.level
            }
            .map(\.element)
    }

    private func provider(for notice: LaunchNotice) -> (any LaunchNoticeProviding)? {
        providers.first { $0.id == notice.providerId }
    }
}
