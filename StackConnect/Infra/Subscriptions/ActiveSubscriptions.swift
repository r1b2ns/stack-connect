import Combine
import Foundation

// "Is this Apple ID paying for anything?" across every subscription group the
// app sells. A subscriber already supports the project, so the proactive tip
// prompts (`TipJarPromptService`) stay off for them.
//
// Adding a subscription group (the future AI subscription): write its
// `ActiveSubscriptionReading` and list it in
// `ActiveSubscriptionCatalog.liveReaders()` (and the DEBUG fake data mode's
// `FakePushOnboardingScenario.supporterReaders()` or its own scenario). Nothing
// else changes: the union happens in `ActiveSubscriptionsMonitor`.

// MARK: - Reading one group

/// Whether one subscription group has an active subscription on this Apple ID
/// (a purchase, a free trial, a redeemed code, a grace period).
protocol ActiveSubscriptionReading: Sendable {
    /// For the logs only (`push`, `ai`, ...).
    var groupName: String { get }
    /// Never throws: a group that can't be read counts as not subscribed.
    func hasActiveSubscription() async -> Bool
}

/// The StackConnect Push group (`PushSubscriptionCatalog`), through the same
/// entitlement read as the push settings gate.
struct PushActiveSubscriptionReader: ActiveSubscriptionReading {
    let entitlement: any PushEntitlementReading
    var groupName: String { "push" }

    func hasActiveSubscription() async -> Bool {
        await entitlement.currentEntitlement() != nil
    }
}

// MARK: - Supporter state

/// The union of every group, as last read.
enum SupporterState: Equatable, Sendable {
    /// Not read yet in this launch: treated as a subscriber by the tip prompts
    /// (nothing shows until the first read says otherwise).
    case unknown
    /// At least one group has an active subscription.
    case supporter
    /// No group has an active subscription.
    case notSupporter
}

/// What the tip prompts read: the cached state and its changes.
@MainActor
protocol SupporterStatusProviding: AnyObject {
    var supporterState: SupporterState { get }
    /// Emits the current state, then every change.
    var supporterStatePublisher: AnyPublisher<SupporterState, Never> { get }
}

/// Reads every group again: on each return to the foreground and after a
/// purchase, a redeemed code or a restore.
@MainActor
protocol SupporterStatusRefreshing: AnyObject {
    func refreshSupporterState() async
}

// MARK: - Monitor

/// Caches the union of every subscription group (`SupporterState`). Starts
/// `.unknown`; each `refreshSupporterState()` reads every group concurrently
/// and publishes the result. A refresh that ends after a newer one started is
/// dropped, so the latest read always wins.
@MainActor
final class ActiveSubscriptionsMonitor: ObservableObject, SupporterStatusProviding, SupporterStatusRefreshing {

    /// The live groups (or the DEBUG fake data mode's scripted ones). Never
    /// reads the App Store in a unit-test host: it stays `.unknown` there.
    static let shared = ActiveSubscriptionsMonitor(
        readers: ActiveSubscriptionCatalog.currentReaders(),
        isEnabled: ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
    )

    @Published private(set) var supporterState: SupporterState = .unknown

    private let readers: [any ActiveSubscriptionReading]
    private let isEnabled: Bool
    private var latestRefresh = 0

    init(readers: [any ActiveSubscriptionReading], isEnabled: Bool = true) {
        self.readers = readers
        self.isEnabled = isEnabled
    }

    var supporterStatePublisher: AnyPublisher<SupporterState, Never> {
        $supporterState.eraseToAnyPublisher()
    }

    func refreshSupporterState() async {
        guard isEnabled else { return }
        latestRefresh += 1
        let refresh = latestRefresh
        let readers = readers
        let results = await withTaskGroup(of: (String, Bool).self) { group in
            for reader in readers {
                group.addTask { (reader.groupName, await reader.hasActiveSubscription()) }
            }
            var results: [(String, Bool)] = []
            for await result in group { results.append(result) }
            return results
        }
        guard refresh == latestRefresh else { return }
        let state = Self.state(of: results.map(\.1))
        let active = results.filter(\.1).map(\.0).sorted().joined(separator: ", ")
        Log.print.info("[Subscriptions] Supporter state: \(String(describing: state), privacy: .public) (active: \(active.isEmpty ? "none" : active, privacy: .public))")
        if state != supporterState { supporterState = state }
    }

    /// Any active group makes a supporter.
    nonisolated static func state(of groups: [Bool]) -> SupporterState {
        groups.contains(true) ? .supporter : .notSupporter
    }
}

// MARK: - Catalog

/// Every subscription group the app sells: the one place to list a new one.
enum ActiveSubscriptionCatalog {

    /// StoreKit, one reader per group.
    static func liveReaders() -> [any ActiveSubscriptionReading] {
        [
            PushActiveSubscriptionReader(entitlement: StoreKitPushSubscriptionPurchasing())
            // The AI subscription's reader goes here.
        ]
    }

    /// The live readers, or in the DEBUG fake data mode the scripted ones
    /// (`-StackFakePushSubscribed YES` makes a subscriber).
    static func currentReaders() -> [any ActiveSubscriptionReading] {
        #if DEBUG
        if let scenario = FakePushOnboardingScenario.current {
            return scenario.supporterReaders()
        }
        #endif
        return liveReaders()
    }
}
