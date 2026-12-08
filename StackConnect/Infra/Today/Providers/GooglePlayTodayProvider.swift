import Foundation

/// Google Play's release cards (plan `today.md` §5), from the release caches
/// the sync and the Tracks screen store (`googleplay-releases.*`,
/// `googleplay-tracks.*`): releases in review (Live), not approved (Needs
/// attention), approved and waiting (Live) and staged rollouts per track
/// (Live, gone at 100 %). Reviews come from `StoreReviewsTodayProvider`.
@MainActor
struct GooglePlayTodayProvider: TodayCardProviding {

    let storage: PersistentStorable

    func cards(context: TodayContext) async -> [TodayCard] {
        guard context.accounts.values.contains(where: { $0.providerType == .googlePlay }) else { return [] }
        let sources = await HomeWidgetDataLoader.loadGooglePlaySources(
            storage: storage, accounts: context.accounts, requiring: .version, includesReleaseCaches: true
        )
        guard !sources.isEmpty else { return [] }
        return TodayReleaseCards.inReviewCards(DashboardEntryBuilder.googlePlayInReview(sources))
            + TodayReleaseCards.awaitingReleaseCards(DashboardEntryBuilder.googlePlayAwaitingRelease(sources))
    }
}
