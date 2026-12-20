import SwiftUI

/// Holds the flow the push prompt after an update presents; the launch
/// notice center draws it full screen over the Home
/// (`PushUpdateLaunchNotice`). Nothing to push: the flow is driven by its own
/// step engine.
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
