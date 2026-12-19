import SwiftUI

/// How the root host draws a notice.
enum LaunchNoticePresentation: Sendable {
    case sheet
    case fullScreenCover
}

/// One modal the center presents (at most one at a time).
struct LaunchNotice: Identifiable {
    let id = UUID()
    /// The provider that offered it (`LaunchNoticeProviding.id`).
    let providerId: String
    let level: LaunchNoticeLevel
    let presentation: LaunchNoticePresentation
}

/// How a notice left the screen.
enum LaunchNoticeOutcome: Equatable, Sendable {
    /// It ended through its own flow (a button, a finished sign-in…).
    case finished
    /// The user swiped it away (only notices that allow it).
    case dismissed
}

/// What a provider reads while it builds its candidate.
@MainActor
struct LaunchNoticeContext {
    /// Whether the center could present right now (scene active, not locked,
    /// nothing presented). A provider that awaits something (a StoreKit
    /// read) checks it again before committing to a notice.
    let isReady: () -> Bool
}

/// A modal shown at launch, registered with `LaunchNoticeCenter`.
///
/// The provider owns the rules (whether it has something to show) and the
/// view; the center owns the order, the per-launch budgets and the moment.
@MainActor
protocol LaunchNoticeProviding: AnyObject {
    /// Stable identifier (logs, `LaunchNotice.providerId`).
    var id: String { get }
    var level: LaunchNoticeLevel { get }
    var trigger: LaunchNoticeTrigger { get }
    /// Set by the center on registration: the provider calls
    /// `setNeedsEvaluation()` when something becomes pending, and
    /// `finish(_:outcome:)` when its notice leaves by itself.
    var center: LaunchNoticeCenter? { get set }

    /// The notice to show now, or `nil`. Called only when the center is
    /// ready and the level's budget allows it. Returning a notice commits
    /// the provider: the center presents it right away.
    func candidate(context: LaunchNoticeContext) async -> LaunchNotice?
    /// The notice is on screen.
    func didPresent(_ notice: LaunchNotice)
    /// The notice left the screen (`current` is already `nil`).
    func didFinish(_ notice: LaunchNotice, outcome: LaunchNoticeOutcome)
    /// The view the root host shows for `notice`. `finish` ends it.
    func makeView(for notice: LaunchNotice, finish: @escaping (LaunchNoticeOutcome) -> Void) -> AnyView
}

/// What the post-sync prompts need from the center, so they stay testable.
@MainActor
protocol LaunchNoticeArbitrating: AnyObject {
    /// A notice with no view of ours (the StoreKit review request): `true`
    /// when it may happen now (ready, the budget allows it); the slot is
    /// then recorded as shown and finished.
    func claimInstantSlot(level: LaunchNoticeLevel, providerId: String) -> Bool
    /// A successful foreground sync just ended: arms the post-sync
    /// candidates (levels 5–6) until the next move to the background.
    func successfulForegroundSyncDidEnd()
}
