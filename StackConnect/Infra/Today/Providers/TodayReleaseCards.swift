import Foundation

/// Turns the Home's store release rows (`DashboardEntryBuilder`, both
/// stores) into Today cards, so Today and the In Review / Awaiting Release
/// widgets agree on what is in review, rejected, awaiting release or rolling
/// out.
enum TodayReleaseCards {

    enum Priority {
        static let rejected = 100
        static let awaitingRelease = 70
        static let haltedRollout = 65
        static let inReview = 60
        static let phasedRelease = 55
        static let rollout = 50
    }

    /// Rows of the In Review widget: a refused row (red status: App Store
    /// rejection, invalid binary; Google Play "not approved") needs
    /// attention, the others are live.
    static func inReviewCards(_ entries: [DashboardEntry]) -> [TodayCard] {
        entries.map { entry in
            let rejected = entry.statusColor == .red
            return card(entry, kind: rejected ? .rejected : .inReview,
                        priority: rejected ? Priority.rejected : Priority.inReview)
        }
    }

    /// Rows of the Awaiting Release widget: approved versions (and phased
    /// releases running), Google Play approved releases and staged rollouts.
    /// A rollout at 100 % is not a row, so its card is gone.
    static func awaitingReleaseCards(_ entries: [DashboardEntry]) -> [TodayCard] {
        entries.map { entry in
            switch entry.progress {
            case .rollout(_, let halted, _):
                return card(entry, kind: .rollout, priority: halted ? Priority.haltedRollout : Priority.rollout)
            case .phased:
                return card(entry, kind: .awaitingRelease, priority: Priority.phasedRelease)
            case nil:
                return card(entry, kind: .awaitingRelease, priority: Priority.awaitingRelease)
            }
        }
    }

    private static func card(_ entry: DashboardEntry, kind: TodayReleaseKind, priority: Int) -> TodayCard {
        TodayCard(
            id: "today.\(entry.id)",
            section: kind == .rejected ? .attention : .live,
            priority: priority,
            date: date(of: entry),
            source: TodaySource(provider: entry.provider, accountId: entry.accountId),
            // The same release reached through two accounts shows once.
            dedupeKey: "release.\(entry.id.replacingOccurrences(of: ".\(entry.accountId).", with: "."))",
            content: .release(kind, entry),
            destination: .app(entry.target, accountId: entry.accountId, account: entry.account)
        )
    }

    /// The App Store version's last change; Google Play lists no dates, so a
    /// rollout is dated by its tracks read and the rest are undated (never
    /// "new", sorted last).
    private static func date(of entry: DashboardEntry) -> Date {
        if let recency = entry.recency { return recency }
        if case .rollout(_, _, let asOf?) = entry.progress { return asOf }
        return .distantPast
    }
}
