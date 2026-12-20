import Foundation

/// What analytics reports about one support sheet presentation (the
/// `support_sheet` step 1 `screen_view`): counters from the store and the
/// launch counter, never anything about the user.
struct SupportSheetPresentationContext: Equatable, Sendable {
    /// How many times this kind was presented, this presentation included
    /// (`times_shown`).
    var kindShownCount: Int
    /// How many support sheets were presented, this one included
    /// (`shown_count`, drives the backoff).
    var shownCount: Int
    /// The app launch number (`launch_count`).
    var launchCount: Int
    /// DEBUG `-SupportSheetForce <kind>`: every event of the sheet carries
    /// `forced=true`, so test sessions can be filtered out.
    var isForced = false

    /// A first presentation, for previews and tests.
    static let first = SupportSheetPresentationContext(kindShownCount: 1, shownCount: 1, launchCount: 1)
}
