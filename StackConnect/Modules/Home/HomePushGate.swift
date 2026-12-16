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
    /// What the flow is told: no onboarding profile (Other's examples), the
    /// accounts stored.
    func flowContext(origin: PushOnboardingOrigin) async -> PushOnboardingContext
}

/// The live gate: StoreKit (or the DEBUG fake data mode's scripted
/// subscription) and the stored accounts.
@MainActor
final class PushSubscriptionGate: PushFeatureGating {

    let isGated: Bool
    private let entitlement: any PushEntitlementReading
    private let storage: PersistentStorable

    init(entitlement: any PushEntitlementReading, storage: PersistentStorable,
         isGated: Bool = PushOnboardingAvailability.isSupportedOS) {
        self.entitlement = entitlement
        self.storage = storage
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
        return PushSubscriptionGate(entitlement: StoreKitPushSubscriptionPurchasing(), storage: SwiftDataStorable.shared)
    }

    func hasSubscription() async -> Bool {
        await entitlement.currentEntitlement() != nil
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
