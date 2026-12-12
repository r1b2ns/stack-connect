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

/// The real ActivityKit side, for one kind of activity: the CI runs
/// (`CIRunActivityAttributes`, keyed by `runKey`) or the app reviews
/// (`AppReviewActivityAttributes`, keyed by `activityKey`).
@MainActor
final class ActivityKitTokenSource<Attributes: ActivityAttributes>: LiveActivityTokenSource {

    /// The activity's key the relay knows it by.
    private let key: (Attributes) -> String

    init(key: @escaping (Attributes) -> String) {
        self.key = key
    }

    var areActivitiesEnabled: Bool {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    func pushToStartTokens() -> AsyncStream<Data>? {
        guard #available(iOS 17.2, *) else { return nil }
        return AsyncStream { continuation in
            let task = Task { @MainActor in
                if let current = Activity<Attributes>.pushToStartToken {
                    continuation.yield(current)
                }
                for await token in Activity<Attributes>.pushToStartTokenUpdates {
                    continuation.yield(token)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func activityTokens() -> AsyncStream<LiveActivityToken> {
        let key = key
        return AsyncStream { continuation in
            let observers = ActivityTokenObservers<Attributes>(continuation: continuation, key: key)
            let task = Task { @MainActor in
                Activity<Attributes>.activities.forEach(observers.observe)
                for await activity in Activity<Attributes>.activityUpdates {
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
        let activities = Activity<Attributes>.activities
        for activity in activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        return activities.count
    }
}

extension ActivityKitTokenSource where Attributes == CIRunActivityAttributes {
    /// The CI run activities.
    convenience init() {
        self.init(key: { $0.runKey })
    }
}

extension ActivityKitTokenSource where Attributes == AppReviewActivityAttributes {
    /// The app review activities.
    static func appReview() -> ActivityKitTokenSource<AppReviewActivityAttributes> {
        ActivityKitTokenSource(key: { $0.activityKey })
    }
}

/// The per-activity token tasks of `activityTokens()`: one per activity,
/// its current token first.
@MainActor
private final class ActivityTokenObservers<Attributes: ActivityAttributes> {

    private let continuation: AsyncStream<LiveActivityToken>.Continuation
    private let key: (Attributes) -> String
    private var ids: Set<String> = []
    private var tasks: [Task<Void, Never>] = []

    init(continuation: AsyncStream<LiveActivityToken>.Continuation, key: @escaping (Attributes) -> String) {
        self.continuation = continuation
        self.key = key
    }

    func observe(_ activity: Activity<Attributes>) {
        guard ids.insert(activity.id).inserted else { return }
        let runKey = key(activity.attributes)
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

// MARK: - Channels

/// What differs between the kinds of activity the observer forwards tokens
/// for: when they're wanted, and which relay calls carry their tokens.
@MainActor
protocol LiveActivityTokenChannel: AnyObject {
    /// For logs ("CI", "review").
    var name: String { get }
    /// Something on the device wants these activities now (a repository,
    /// an App Store Connect app turned on).
    func isWanted() async -> Bool
    func lastPushToStartToken(on relay: any PushRelayClienting) -> String?
    func sendPushToStartToken(_ hex: String, to relay: any PushRelayClienting) async throws
    func clearPushToStartToken(on relay: any PushRelayClienting) async throws
    /// `key`: `LiveActivityToken.runKey` (the activity's key).
    func sendActivityToken(key: String, hex: String, to relay: any PushRelayClienting) async throws
}

/// The CI run activities: wanted while a repository is turned on in
/// Settings › Push; `pushToStartToken` and `{runKey, token}`.
@MainActor
final class CIRunTokenChannel: LiveActivityTokenChannel {

    private let injectedSubscriptions: CIPushSubscriptionStoring?

    init(subscriptions: CIPushSubscriptionStoring? = nil) {
        self.injectedSubscriptions = subscriptions
    }

    /// Built on first use: the DEBUG fake data mode swaps the store first.
    private lazy var subscriptions: CIPushSubscriptionStoring = injectedSubscriptions ?? CIPushSubscriptionStore()

    let name = "CI"

    func isWanted() async -> Bool {
        !(await subscriptions.subscriptions().isEmpty)
    }

    func lastPushToStartToken(on relay: any PushRelayClienting) -> String? {
        relay.lastPushToStartToken
    }

    func sendPushToStartToken(_ hex: String, to relay: any PushRelayClienting) async throws {
        try await relay.updatePushToStartToken(hex)
    }

    func clearPushToStartToken(on relay: any PushRelayClienting) async throws {
        try await relay.clearPushToStartToken()
    }

    func sendActivityToken(key: String, hex: String, to relay: any PushRelayClienting) async throws {
        try await relay.registerActivityToken(runKey: key, token: hex)
    }
}

/// The app review activities (plan `push-subscription.md`, Phase 4): wanted
/// while an App Store Connect app is turned on (its webhook enabled);
/// `reviewPushToStartToken` and `{kind: "review", activityKey, token}`.
@MainActor
final class AppReviewTokenChannel: LiveActivityTokenChannel {

    private let injectedHooks: AppStoreHookStoring?

    init(hooks: AppStoreHookStoring? = nil) {
        self.injectedHooks = hooks
    }

    private lazy var hooks: AppStoreHookStoring = injectedHooks ?? AppStoreHookStore()

    let name = "review"

    func isWanted() async -> Bool {
        await hooks.entries().contains(where: \.isEnabled)
    }

    func lastPushToStartToken(on relay: any PushRelayClienting) -> String? {
        relay.lastReviewPushToStartToken
    }

    func sendPushToStartToken(_ hex: String, to relay: any PushRelayClienting) async throws {
        try await relay.updateReviewPushToStartToken(hex)
    }

    func clearPushToStartToken(on relay: any PushRelayClienting) async throws {
        try await relay.clearReviewPushToStartToken()
    }

    func sendActivityToken(key: String, hex: String, to relay: any PushRelayClienting) async throws {
        try await relay.registerReviewActivityToken(activityKey: key, token: hex)
    }
}

// MARK: - Observer

/// What Settings › Push tells the observer when the repositories (or App
/// Store Connect apps) turned on change.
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
/// - Before forwarding starts, the relay's device status is read (once per
///   launch, `reconcileSentTokens()`): a push-to-start token the relay lost
///   is sent again.
///
/// One instance per kind of activity (`LiveActivityTokenChannel`): `shared`
/// for the CI runs, `appReview` for the App Store reviews (Phase 4: its own
/// push-to-start token, sent only while an App Store Connect app is on).
@MainActor
final class LiveActivityTokenObserver: LiveActivityTokenObserving {

    private static var isUnitTestHost: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    /// The CI run activities.
    static let shared = LiveActivityTokenObserver(source: ActivityKitTokenSource<CIRunActivityAttributes>(),
                                                  isHostEnabled: !isUnitTestHost)

    /// The app review activities.
    static let appReview = LiveActivityTokenObserver(source: ActivityKitTokenSource<AppReviewActivityAttributes>.appReview(),
                                                     channel: AppReviewTokenChannel(), isHostEnabled: !isUnitTestHost)

    private let source: LiveActivityTokenSource
    private let injectedRelay: (any PushRelayClienting)?
    private let channel: LiveActivityTokenChannel
    private let featureFlags: FeatureFlags
    private let isHostEnabled: Bool
    private var cancellables: Set<AnyCancellable> = []
    private var tasks: [Task<Void, Never>] = []
    /// "<runKey>|<token hex>" already accepted by the relay this launch.
    private var sentActivityTokens: Set<String> = []

    /// The tokens are being forwarded.
    private(set) var isForwarding = false

    /// The CI run activities.
    convenience init(
        source: LiveActivityTokenSource,
        relay: (any PushRelayClienting)? = nil,
        subscriptions: CIPushSubscriptionStoring? = nil,
        featureFlags: FeatureFlags = .shared,
        isHostEnabled: Bool = true
    ) {
        self.init(source: source, relay: relay, channel: CIRunTokenChannel(subscriptions: subscriptions),
                  featureFlags: featureFlags, isHostEnabled: isHostEnabled)
    }

    init(
        source: LiveActivityTokenSource,
        relay: (any PushRelayClienting)? = nil,
        channel: LiveActivityTokenChannel,
        featureFlags: FeatureFlags = .shared,
        isHostEnabled: Bool = true
    ) {
        self.source = source
        self.injectedRelay = relay
        self.channel = channel
        self.featureFlags = featureFlags
        self.isHostEnabled = isHostEnabled
    }

    /// Read late: the DEBUG fake data mode swaps it at launch.
    private var relay: any PushRelayClienting { injectedRelay ?? BackendEnvironment.pushRelay }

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
        let isWanted = await channel.isWanted()
        guard isWanted, relay.isRegistered else {
            stopForwarding()
            return
        }
        if !isForwarding {
            // Before the token stream starts (it yields the current token
            // first): a token the relay lost is forgotten here, so it's
            // sent again instead of skipped as unchanged.
            await relay.reconcileSentTokens()
        }
        startForwarding()
    }

    // MARK: - Forwarding

    /// Sends the push-to-start token unless the relay already has it.
    func forwardPushToStartToken(_ token: Data) async {
        let hex = token.pushTokenHex
        guard isForwarding, hex != channel.lastPushToStartToken(on: relay) else { return }
        do {
            try await channel.sendPushToStartToken(hex, to: relay)
        } catch {
            Log.print.error("[LiveActivity] \(self.channel.name, privacy: .public) push-to-start token not sent: \(PushRelayError.from(error).category, privacy: .public)")
        }
    }

    /// Sends an activity's update token once (again after a failure).
    func forwardActivityToken(_ token: LiveActivityToken) async {
        let hex = token.token.pushTokenHex
        let key = "\(token.runKey)|\(hex)"
        guard isForwarding, sentActivityTokens.insert(key).inserted else { return }
        do {
            try await channel.sendActivityToken(key: token.runKey, hex: hex, to: relay)
        } catch {
            sentActivityTokens.remove(key)
            Log.print.error("[LiveActivity] \(self.channel.name, privacy: .public) activity token not sent: \(PushRelayError.from(error).category, privacy: .public)")
        }
    }

    private func startForwarding() {
        guard !isForwarding else { return }
        isForwarding = true
        Log.print.info("[LiveActivity] Forwarding \(self.channel.name, privacy: .public) push tokens (Live Activities on: \(self.source.areActivitiesEnabled))")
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
            Log.print.info("[LiveActivity] Flag OFF: \(ended) \(self.channel.name, privacy: .public) activities ended")
        }
        guard relay.isRegistered, channel.lastPushToStartToken(on: relay) != nil else { return }
        do {
            try await channel.clearPushToStartToken(on: relay)
        } catch {
            Log.print.error("[LiveActivity] Push-to-start token not cleared: \(PushRelayError.from(error).category, privacy: .public)")
        }
    }
}
