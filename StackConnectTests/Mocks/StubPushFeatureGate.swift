import Foundation
@testable import StackConnect

/// `PushFeatureGating` with a scripted subscription (the push settings gate
/// and the push prompt after an update).
@MainActor
final class StubPushFeatureGate: PushFeatureGating {
    var isGated: Bool
    var isSubscribed: Bool
    var connected: PushConnectedAccounts = .stores
    var unansweredLapse: Bool
    private(set) var subscriptionReads = 0
    private(set) var lapseReads = 0
    private(set) var contextOrigins: [PushOnboardingOrigin] = []

    init(isSubscribed: Bool, isGated: Bool = true, unansweredLapse: Bool = false) {
        self.isSubscribed = isSubscribed
        self.isGated = isGated
        self.unansweredLapse = unansweredLapse
    }

    func hasUnansweredLapse() async -> Bool {
        lapseReads += 1
        return unansweredLapse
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
