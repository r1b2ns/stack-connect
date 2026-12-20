import Foundation

/// Priority of a modal shown at launch (plan `support-sheets.md` §4.1). A
/// lower value wins when several are ready; the per-launch budget rules
/// below decide which levels may still show after others did.
enum LaunchNoticeLevel: Int, Comparable, CaseIterable, Sendable {
    /// App lock, account deletion cover. Not managed by the center: it only
    /// waits while they are up.
    case blocking = 0
    /// Apple ID "sign in again", and an imported account expired or
    /// expiring within a day (`AccountExpiryLaunchNotice`). Always shown, one
    /// at a time, after any other notice.
    case required = 1
    /// The onboarding of a fresh install. Excludes levels 3–6 for the launch.
    case onboarding = 2
    /// Release notes. Excludes levels 4–6 for the launch.
    case whatsNew = 3
    /// The push prompt after an update (and future feature announcements).
    /// Excludes levels 5–6 for the launch.
    case announcement = 4
    /// The StoreKit review request. Shares the promo budget with `support`.
    case reviewRequest = 5
    /// Support sheets. At most one of levels 5–6 per launch.
    case support = 6

    static func < (lhs: LaunchNoticeLevel, rhs: LaunchNoticeLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// Promotional levels (4–6): dropped for the launch when the app goes to
    /// the background before they show.
    var isPromotional: Bool {
        self >= .announcement
    }

    /// Levels sharing the "one per launch" promo budget (5–6).
    var sharesPromoBudget: Bool {
        self == .reviewRequest || self == .support
    }

    // MARK: - Budget rules (pure)

    /// Whether a notice of this level may still show in a launch where the
    /// notices of `shown` were already presented (in any order).
    ///
    /// - `blocking` is never managed (always `false`).
    /// - `required` and `onboarding` are always allowed (the onboarding comes
    ///   back after "Delete All Accounts", whatever showed before).
    /// - Any other level is excluded by a lower level that excludes it
    ///   (`excludes(_:)`), and levels 5–6 share one slot per launch.
    func isAllowed(afterShown shown: [LaunchNoticeLevel]) -> Bool {
        switch self {
        case .blocking:
            return false
        case .required, .onboarding:
            return true
        case .whatsNew, .announcement, .reviewRequest, .support:
            if shown.contains(where: { $0.excludes(self) }) { return false }
            if sharesPromoBudget, shown.contains(where: \.sharesPromoBudget) { return false }
            return true
        }
    }

    /// Whether showing this level excludes `other` for the rest of the launch.
    func excludes(_ other: LaunchNoticeLevel) -> Bool {
        switch self {
        case .onboarding:
            return other >= .whatsNew
        case .whatsNew:
            return other >= .announcement
        case .announcement:
            return other >= .reviewRequest
        case .blocking, .required, .reviewRequest, .support:
            return false
        }
    }
}

/// When the center asks a provider for its candidate.
enum LaunchNoticeTrigger: Sendable {
    /// At every evaluation once the scene was active (the provider answers
    /// `nil` until it has something pending): onboarding, release notes,
    /// Apple ID sign in again, account expiry.
    case anyTime
    /// From the first `.active` of the process until the first move to the
    /// background (the push prompt after an update, the support sheets). A
    /// provider whose answer may change inside the window (a remote flag
    /// fetched later) calls `setNeedsEvaluation()` to be asked again.
    case coldStart
    /// After a successful foreground sync, until the next move to the
    /// background (the review request).
    case successfulSync

    /// Pure rule: is a provider with this trigger asked now?
    func isArmed(isColdStartWindowOpen: Bool, isSyncArmed: Bool) -> Bool {
        switch self {
        case .anyTime: return true
        case .coldStart: return isColdStartWindowOpen
        case .successfulSync: return isSyncArmed
        }
    }
}
