import Foundation

/// Links a low review to a crash spike of the same app (plan `today.md` §5,
/// "Review linked to a crash spike", phase 5). Pure; adds a hint to the
/// review's cards, never a card.
///
/// Store reviews carry no app version, so a review is linked when:
/// - it is a low rating (`TodayReviewRules.isLowRating`);
/// - its app is one the spike's Firebase project reaches
///   (`TodayCrashSpike.linkedAppIds`: the store apps of the projects linking
///   the Firebase project, or the apps whose bundle ID / package name is
///   one of its Firebase apps' identifiers, per platform);
/// - it was written during the spike's window (`windowStart` → now).
///
/// When several spikes match, the one with the most affected users wins.
enum TodayCrashSpikeReviewLinker {

    static func link(_ cards: [TodayCard]) -> [TodayCard] {
        let spikes = cards.compactMap { card -> TodayCrashSpike? in
            guard case .crashSpike(let item) = card.content, !item.linkedAppIds.isEmpty else { return nil }
            return item
        }
        guard !spikes.isEmpty else { return cards }
        return cards.map { card in
            guard case .review(let row) = card.content,
                  let spike = spike(for: row, in: spikes) else { return card }
            var linked = card
            linked.hint = .relatedCrashSpike(appVersion: spike.spike.appVersion)
            if case .review(let destinationRow, _) = card.destination {
                linked.destination = .review(destinationRow, crashSpikeVersion: spike.spike.appVersion)
            }
            return linked
        }
    }

    /// The spike `row` may be about, `nil` when none.
    static func spike(for row: DashboardReview, in spikes: [TodayCrashSpike]) -> TodayCrashSpike? {
        guard TodayReviewRules.isLowRating(row.review), let created = row.review.createdDate else { return nil }
        return spikes
            .filter { $0.linkedAppIds.contains(row.appId) && created >= $0.windowStart }
            .max { ($0.spike.affectedUsers, $1.spike.appVersion) < ($1.spike.affectedUsers, $0.spike.appVersion) }
    }
}
