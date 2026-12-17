import SwiftUI

/// Owns the presentation of the push prompt after an update (full screen
/// over the Home). Nothing to push: the flow is driven by its own step
/// engine.
@MainActor
final class PushUpdatePromptCoordinator: ObservableObject, PushSubscriptionFlowPresenting {

    @Published var flow: PushSubscriptionFlowRequest?

    func presentPushSubscription(_ request: PushSubscriptionFlowRequest) {
        flow = request
    }

    func dismiss() {
        flow = nil
    }
}
