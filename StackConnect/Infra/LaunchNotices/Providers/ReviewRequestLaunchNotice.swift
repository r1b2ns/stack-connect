import Foundation

/// The StoreKit review request as a launch notice (level `reviewRequest`).
///
/// It has no view of ours: `PostSyncPrompts` keeps every rule of
/// `ReviewPromptService` and, once they hold, claims an instant slot here.
/// The request is made only when the center grants it (ready, and no
/// onboarding, release notes, push prompt or support sheet in this launch);
/// otherwise it is deferred to a later sync of the same launch.
@MainActor
struct ReviewRequestLaunchNotice {

    static let providerId = "reviewRequest"

    /// `nil`: no arbitration (always granted).
    let arbiter: (any LaunchNoticeArbitrating)?

    func claimSlot() -> Bool {
        arbiter?.claimInstantSlot(level: .reviewRequest, providerId: Self.providerId) ?? true
    }
}
