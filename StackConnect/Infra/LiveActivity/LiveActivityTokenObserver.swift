import ActivityKit
import Combine
import Foundation

// MARK: - Token source

/// One activity's update token, with the run it follows.
struct LiveActivityToken: Equatable, Sendable {
    /// `CIRunActivityAttributes.runKey`.
    let runKey: String
    let token: Data
}

/// ActivityKit behind a protocol, so the forwarding decisions are unit
/// tested without a device.
@MainActor
protocol LiveActivityTokenSource: AnyObject {
    /// The person allows Live Activities for the app (iOS Settings).
    var areActivitiesEnabled: Bool { get }
    /// The current push-to-start token (when known), then every new one;
    /// `nil` below iOS 17.2 (no push-to-start).
    func pushToStartTokens() -> AsyncStream<Data>?
    /// The update tokens of the CI activities on screen at launch and of
    /// every one started later (by push-to-start), current ones included.
    func activityTokens() -> AsyncStream<LiveActivityToken>
    /// Ends every CI activity at once (`.immediate`); how many ended.
    func endAllImmediately() async -> Int
}

/// The real ActivityKit side.
@MainActor
final class ActivityKitTokenSource: LiveActivityTokenSource {

    var areActivitiesEnabled: Bool {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    func pushToStartTokens() -> AsyncStream<Data>? {
        guard #available(iOS 17.2, *) else { return nil }
        return AsyncStream { continuation in
            let task = Task { @MainActor in
                if let current = Activity<CIRunActivityAttributes>.pushToStartToken {
                    continuation.yield(current)
                }
                for await token in Activity<CIRunActivityAttributes>.pushToStartTokenUpdates {
                    continuation.yield(token)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func activityTokens() -> AsyncStream<LiveActivityToken> {
        AsyncStream { continuation in
            let observers = ActivityTokenObservers(continuation: continuation)
            let task = Task { @MainActor in
                Activity<CIRunActivityAttributes>.activities.forEach(observers.observe)
                for await activity in Activity<CIRunActivityAttributes>.activityUpdates {
                    observers.observe(activity)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                task.cancel()
                Task { @MainActor in observers.cancelAll() }
            }
        }
    }

    func endAllImmediately() async -> Int {
        let activities = Activity<CIRunActivityAttributes>.activities
        for activity in activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        return activities.count
    }
}

/// The per-activity token tasks of `activityTokens()`: one per activity,
/// its current token first.
@MainActor
private final class ActivityTokenObservers {

    private let continuation: AsyncStream<LiveActivityToken>.Continuation
    private var ids: Set<String> = []
    private var tasks: [Task<Void, Never>] = []

    init(continuation: AsyncStream<LiveActivityToken>.Continuation) {
        self.continuation = continuation
    }

    func observe(_ activity: Activity<CIRunActivityAttributes>) {
        guard ids.insert(activity.id).inserted else { return }
        let runKey = activity.attributes.runKey
        let continuation = continuation
        if let token = activity.pushToken {
            continuation.yield(LiveActivityToken(runKey: runKey, token: token))
        }
        tasks.append(Task {
            for await token in activity.pushTokenUpdates {
                continuation.yield(LiveActivityToken(runKey: runKey, token: token))
            }
        })
    }

    func cancelAll() {
        tasks.forEach { $0.cancel() }
        tasks = []
    }
}

// MARK: - Observer

/// What Settings › Push tells the observer when the repositories turned on
/// change.
@MainActor
protocol LiveActivityTokenObserving: AnyObject {
    /// Starts or stops the forwarding to match the flag and the
    /// repositories turned on now.
    func refresh() async
}

/// Forwards the ActivityKit push tokens to the relay (plan
/// `push-subscription.md`, Phase 2 T2): the push-to-start token (iOS 17.2+,
/// `PUT /v1/devices/me`, only when it changed) and each CI activity's
/// update token (`POST /v1/activity-tokens`, once per token). Started on
/// every launch (`StackConnectApp`), background launches for push-to-start
/// included: it sends right away and does nothing heavy.
///
/// - Forwards only while flag `ciLiveActivity` is ON, a repository is
///   turned on in Settings › Push and the device registered on the relay.
/// - **Flag OFF**: every CI activity ends at once (`.immediate`), the
///   forwarding stops and the relay forgets the push-to-start token, so it
///   can't start a new activity until the flag is back ON.
/// - Never starts or updates an activity: the relay alone does.
/// - Does nothing in a unit-test host.
@MainActor
final class LiveActivityTokenObserver: LiveActivityTokenObserving {

    static let shared: LiveActivityTokenObserver = {
        let isUnitTestHost = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        return LiveActivityTokenObserver(source: ActivityKitTokenSource(), isHostEnabled: !isUnitTestHost)
    }()

    private let source: LiveActivityTokenSource
    private let injectedRelay: (any PushRelayClienting)?
    private let injectedSubscriptions: CIPushSubscriptionStoring?
    private let featureFlags: FeatureFlags
    private let isHostEnabled: Bool
    private var cancellables: Set<AnyCancellable> = []
    private var tasks: [Task<Void, Never>] = []
    /// "<runKey>|<token hex>" already accepted by the relay this launch.
    private var sentActivityTokens: Set<String> = []

    /// The tokens are being forwarded.
    private(set) var isForwarding = false

    init(
        source: LiveActivityTokenSource,
        relay: (any PushRelayClienting)? = nil,
        subscriptions: CIPushSubscriptionStoring? = nil,
        featureFlags: FeatureFlags = .shared,
        isHostEnabled: Bool = true
    ) {
        self.source = source
        self.injectedRelay = relay
        self.injectedSubscriptions = subscriptions
        self.featureFlags = featureFlags
        self.isHostEnabled = isHostEnabled
    }

    /// Read late: the DEBUG fake data mode swaps them at launch.
    private var relay: any PushRelayClienting { injectedRelay ?? BackendEnvironment.pushRelay }
    private lazy var subscriptions: CIPushSubscriptionStoring = injectedSubscriptions ?? CIPushSubscriptionStore()

    // MARK: - App wiring

    /// Called once at launch: follows the flag live.
    func start(flagChanges: AnyPublisher<Void, Never>? = nil) {
        guard isHostEnabled, cancellables.isEmpty else { return }
        (flagChanges ?? FeatureFlagsStore.shared.changes)
            .sink { [weak self] in
                guard let self else { return }
                Task { await self.refresh() }
            }
            .store(in: &cancellables)
        Task { await refresh() }
    }

    func refresh() async {
        guard isHostEnabled else { return }
        guard featureFlags.isEnabled(.ciLiveActivity) else {
            await turnedOff()
            return
        }
        let hasSubscriptions = !(await subscriptions.subscriptions().isEmpty)
        guard hasSubscriptions, relay.isRegistered else {
            stopForwarding()
            return
        }
        startForwarding()
    }

    // MARK: - Forwarding

    /// Sends the push-to-start token unless the relay already has it.
    func forwardPushToStartToken(_ token: Data) async {
        let hex = token.pushTokenHex
        guard isForwarding, hex != relay.lastPushToStartToken else { return }
        do {
            try await relay.updatePushToStartToken(hex)
        } catch {
            Log.print.error("[LiveActivity] Push-to-start token not sent: \(PushRelayError.from(error).category, privacy: .public)")
        }
    }

    /// Sends an activity's update token once (again after a failure).
    func forwardActivityToken(_ token: LiveActivityToken) async {
        let hex = token.token.pushTokenHex
        let key = "\(token.runKey)|\(hex)"
        guard isForwarding, sentActivityTokens.insert(key).inserted else { return }
        do {
            try await relay.registerActivityToken(runKey: token.runKey, token: hex)
        } catch {
            sentActivityTokens.remove(key)
            Log.print.error("[LiveActivity] Activity token not sent: \(PushRelayError.from(error).category, privacy: .public)")
        }
    }

    private func startForwarding() {
        guard !isForwarding else { return }
        isForwarding = true
        Log.print.info("[LiveActivity] Forwarding push tokens (Live Activities on: \(self.source.areActivitiesEnabled))")
        if let pushToStart = source.pushToStartTokens() {
            tasks.append(Task { [weak self] in
                for await token in pushToStart {
                    await self?.forwardPushToStartToken(token)
                }
            })
        }
        let activityTokens = source.activityTokens()
        tasks.append(Task { [weak self] in
            for await token in activityTokens {
                await self?.forwardActivityToken(token)
            }
        })
    }

    private func stopForwarding() {
        guard isForwarding else { return }
        isForwarding = false
        tasks.forEach { $0.cancel() }
        tasks = []
        Log.print.info("[LiveActivity] Push token forwarding stopped")
    }

    /// Flag OFF: activities end, forwarding stops, the relay forgets the
    /// push-to-start token.
    private func turnedOff() async {
        stopForwarding()
        sentActivityTokens = []
        let ended = await source.endAllImmediately()
        if ended > 0 {
            Log.print.info("[LiveActivity] Flag OFF: \(ended) CI activities ended")
        }
        guard relay.isRegistered, relay.lastPushToStartToken != nil else { return }
        do {
            try await relay.clearPushToStartToken()
        } catch {
            Log.print.error("[LiveActivity] Push-to-start token not cleared: \(PushRelayError.from(error).category, privacy: .public)")
        }
    }
}
