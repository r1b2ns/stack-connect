import SwiftUI

/// The push settings gate for a stack outside the Home stack (the project
/// editor sheet): the same check as `HomeCoordinator.openPushDestination`.
/// With a StackConnect Push subscription (or before iOS 17.2) the action
/// runs at once; without one the subscription flow shows from its first
/// page, presented over the sheet (`pushSubscriptionGate(_:)`), and the
/// action runs only once it ends subscribed. Closed or declined: nothing
/// opens.
@MainActor
final class PushDestinationGate: ObservableObject {

    /// The subscription flow shown over the stack, if any.
    @Published var flow: PushSubscriptionFlowRequest?

    private var gate: (any PushFeatureGating)?
    private var pendingAction: (() -> Void)?
    private var isChecking = false

    /// `nil` builds the live gate on first use (`PushSubscriptionGate.live()`).
    init(gate: (any PushFeatureGating)? = nil) {
        self.gate = gate
    }

    /// Runs `action` once the subscription is verified. Returns the check
    /// (awaited by the unit tests).
    @discardableResult
    func open(_ action: @escaping () -> Void) -> Task<Void, Never> {
        Task { await check(then: action) }
    }

    private func check(then action: @escaping () -> Void) async {
        guard !isChecking, flow == nil else { return }
        isChecking = true
        defer { isChecking = false }
        let gate = resolvedGate()
        guard gate.isGated, await !gate.hasSubscription() else {
            action()
            return
        }
        // A lapse whose one-time prompt wasn't answered: the settings screen
        // shows it (and its "subscription required" status), not the flow.
        if await gate.hasUnansweredLapse() {
            Log.print.info("[PushGate] No push subscription, unanswered lapse: opening the push settings for its prompt")
            action()
            return
        }
        Log.print.info("[PushGate] No push subscription: the subscription flow instead of the scoped push settings")
        let context = await gate.flowContext(origin: .pushSettings)
        pendingAction = action
        flow = PushSubscriptionFlowRequest(context: context)
    }

    /// The flow ended: it goes away, and the action asked for runs only when
    /// subscribed.
    func flowDidFinish(_ result: PushOnboardingResult) {
        let action = pendingAction
        pendingAction = nil
        flow = nil
        Log.print.info("[PushGate] Subscription flow ended: \(result.rawValue, privacy: .public)")
        if result == .subscribed {
            action?()
        }
    }

    private func resolvedGate() -> any PushFeatureGating {
        if let gate { return gate }
        let live = PushSubscriptionGate.live()
        gate = live
        return live
    }
}

extension View {
    /// The subscription flow of `gate`, full screen over this view.
    func pushSubscriptionGate(_ gate: PushDestinationGate) -> some View {
        modifier(PushDestinationGateModifier(gate: gate))
    }
}

private struct PushDestinationGateModifier: ViewModifier {
    @ObservedObject var gate: PushDestinationGate

    func body(content: Content) -> some View {
        content
            .fullScreenCover(item: $gate.flow) { request in
                PushOnboardingViewFactory.build(context: request.context, startStep: request.startStep) { result in
                    gate.flowDidFinish(result)
                }
            }
    }
}
