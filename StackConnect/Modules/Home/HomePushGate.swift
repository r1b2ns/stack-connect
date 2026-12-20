import SwiftUI
import StackProtocols

// MARK: - Request

/// One presentation of the StackConnect Push subscription flow (the
/// onboarding's push pages), always from its first page.
struct PushSubscriptionFlowRequest: Identifiable, Equatable {
    let id = UUID()
    let context: PushOnboardingContext
    var startStep: PushOnboardingStep = .first
}

/// Presents the subscription flow. `PushUpdatePromptCoordinator` conforms
/// (the prompt over the Home after an update); the push settings gate lives
/// in `HomeCoordinator.openPushDestination(_:)`.
@MainActor
protocol PushSubscriptionFlowPresenting: AnyObject {
    func presentPushSubscription(_ request: PushSubscriptionFlowRequest)
}

// MARK: - Gate

/// What the push settings gate asks before opening a push destination.
@MainActor
protocol PushFeatureGating: AnyObject {
    /// The gate applies: iOS 17.2+, like the onboarding's push pages. Before
    /// it the pages are never offered, so the destinations open as before.
    var isGated: Bool { get }
    /// An active StackConnect Push subscription (a purchase, a trial, a
    /// redeemed code).
    func hasSubscription() async -> Bool
    /// Without a subscription: the relay reports a lapse whose one-time
    /// prompt (Remove Webhooks / Keep for 30 Days) wasn't shown yet. The
    /// gate then opens the destination instead of the subscription flow, so
    /// the push settings screen shows that prompt (and marks it shown).
    /// `false` whenever the relay can't be read: never blocks.
    func hasUnansweredLapse() async -> Bool
    /// What the flow is told: no onboarding profile (Other's examples), the
    /// accounts stored.
    func flowContext(origin: PushOnboardingOrigin) async -> PushOnboardingContext
}

/// The live gate: StoreKit (or the DEBUG fake data mode's scripted
/// subscription), the relay's device status (an unanswered lapse) and the
/// stored accounts.
@MainActor
final class PushSubscriptionGate: PushFeatureGating {

    let isGated: Bool
    private let entitlement: any PushEntitlementReading
    private let storage: PersistentStorable
    /// `nil`: no lapse is ever reported (the DEBUG fake data mode).
    private let relay: (any PushRelayClienting)?
    private let lapsePrompts: (any PushLapsePromptStoring)?

    init(entitlement: any PushEntitlementReading, storage: PersistentStorable,
         relay: (any PushRelayClienting)? = nil, lapsePrompts: (any PushLapsePromptStoring)? = nil,
         isGated: Bool = PushOnboardingAvailability.isSupportedOS) {
        self.entitlement = entitlement
        self.storage = storage
        self.relay = relay
        self.lapsePrompts = lapsePrompts
        self.isGated = isGated
    }

    /// StoreKit, or in the DEBUG fake data mode a subscription unless
    /// `-StackFakePushSettingsPaywall YES` (UI tests reach the push screens).
    static func live() -> PushSubscriptionGate {
        #if DEBUG
        if let scenario = FakePushOnboardingScenario.current {
            return PushSubscriptionGate(entitlement: scenario.settingsEntitlementReader(), storage: SwiftDataStorable.shared)
        }
        #endif
        return PushSubscriptionGate(entitlement: StoreKitPushSubscriptionPurchasing(), storage: SwiftDataStorable.shared,
                                    relay: BackendEnvironment.pushRelay, lapsePrompts: PushLapsePromptStore())
    }

    func hasSubscription() async -> Bool {
        await entitlement.currentEntitlement() != nil
    }

    /// The same rule as `PushAccessResolver.lapsePrompt(for:)`, without
    /// marking the prompt shown (the settings screen does that).
    func hasUnansweredLapse() async -> Bool {
        guard let relay, let lapsePrompts, relay.isConfigured, relay.isRegistered else { return false }
        let status: PushRelayDeviceStatus
        do {
            status = try await relay.deviceStatus()
        } catch {
            Log.print.info("[PushGate] Device status unavailable, no lapse prompt: \(error.localizedDescription, privacy: .public)")
            return false
        }
        guard !status.canPush, let entitlement = status.entitlement, entitlement.hasLapsed,
              let lapsedAt = entitlement.lapsedAt, !lapsePrompts.wasShown(for: lapsedAt) else { return false }
        Log.print.info("[PushGate] Subscription lapsed and its prompt wasn't shown yet")
        return true
    }

    func flowContext(origin: PushOnboardingOrigin) async -> PushOnboardingContext {
        let providers = ((try? await storage.fetchAll(AccountModel.self)) ?? []).map(\.providerType)
        return PushOnboardingContext(profile: nil, connected: .from(providers), origin: origin)
    }
}

// MARK: - Presentation

extension View {
    /// The subscription flow of `coordinator`'s push settings gate, full
    /// screen. Applied once per `HomeCoordinator`, where its stack (or the
    /// split view's column) is built.
    func pushSubscriptionGate(_ coordinator: HomeCoordinator) -> some View {
        modifier(PushSubscriptionGateModifier(coordinator: coordinator))
    }
}

private struct PushSubscriptionGateModifier: ViewModifier {
    @ObservedObject var coordinator: HomeCoordinator

    func body(content: Content) -> some View {
        content
            .fullScreenCover(item: $coordinator.pushSubscriptionFlow) { request in
                PushOnboardingViewFactory.build(context: request.context, startStep: request.startStep) { result in
                    coordinator.pushSubscriptionFlowDidFinish(result)
                }
            }
    }
}
