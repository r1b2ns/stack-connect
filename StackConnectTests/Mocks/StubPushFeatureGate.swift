import Foundation
@testable import StackConnect

/// `PushFeatureGating` with a scripted subscription (the push settings gate
/// and the push prompt after an update).
@MainActor
final class StubPushFeatureGate: PushFeatureGating {
    var isGated: Bool
    var isSubscribed: Bool
    var connected: PushConnectedAccounts = .stores
    private(set) var subscriptionReads = 0
    private(set) var contextOrigins: [PushOnboardingOrigin] = []

    init(isSubscribed: Bool, isGated: Bool = true) {
        self.isSubscribed = isSubscribed
        self.isGated = isGated
    }

    func hasSubscription() async -> Bool {
        subscriptionReads += 1
        return isSubscribed
    }

    func flowContext(origin: PushOnboardingOrigin) async -> PushOnboardingContext {
        contextOrigins.append(origin)
        return PushOnboardingContext(profile: nil, connected: connected, origin: origin)
    }
}
