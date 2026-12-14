import Foundation

/// The review cards of both stores (plan `today.md` §5), from the reviews the
/// sync caches (`review.<appId>.<reviewId>`), the same rows as the Home
/// Recent Reviews widget:
///
/// - a rating of 2 stars or less without a reply, under 30 days old: Needs
///   attention;
/// - any review without a reply, under 7 days old: New reviews (the same
///   review in Needs attention is not repeated);
/// - the average rating of the synced reviews: Numbers.
///
/// A replied review leaves both sections.
struct StoreReviewsTodayProvider: TodayCardProviding {

    enum Priority {
        static let lowRating = 80
        static let averageRating = 80
    }

    let storage: PersistentStorable

    func cards(context: TodayContext) async -> [TodayCard] {
        guard context.accounts.values.contains(where: { $0.providerType.category == .stores }) else { return [] }
        guard let reviews = try? await storage.fetchAll(CustomerReviewModel.self), !reviews.isEmpty else { return [] }
        let accounts = await HomeWidgetDataLoader.loadAccounts(storage: storage)
        let allApps = (try? await storage.fetchAll(AppModel.self)) ?? []
        let appStoreApps = HomeWidgetDataLoader.filterKnownAccounts(allApps.filter { !$0.isArchived }, accountsMap: accounts)
        let googlePlay = await HomeWidgetDataLoader.loadGooglePlaySources(
            storage: storage, accounts: accounts, requiring: .review, includesReleaseCaches: false
        )
        let rows = DashboardEntryBuilder.reviews(
            reviews, appStoreApps: appStoreApps, googlePlaySources: googlePlay, accounts: accounts
        )
        var cards = rows.flatMap { Self.cards(for: $0, now: context.now) }
        if let average = Self.averageRatingCard(rows: rows, now: context.now) {
            cards.append(average)
        }
        return cards
    }

    /// The Needs attention and New reviews cards of one review. Internal for
    /// tests.
    static func cards(for row: DashboardReview, now: Date) -> [TodayCard] {
        guard !row.review.hasResponse, let created = row.review.createdDate else { return [] }
        let age = now.timeIntervalSince(created)
        var cards: [TodayCard] = []
        if TodayReviewRules.isLowRating(row.review), age < TodayReviewRules.lowRatingWindow {
            cards.append(card(row, id: "today.review.low.\(row.id)", section: .attention, priority: Priority.lowRating, date: created))
        }
        if age < TodayReviewRules.newReviewWindow {
            cards.append(card(row, id: "today.review.\(row.id)", section: .reviews, priority: 0, date: created))
        }
        return cards
    }

    private static func card(_ row: DashboardReview, id: String, section: TodaySection, priority: Int, date: Date) -> TodayCard {
        TodayCard(
            id: id,
            section: section,
            priority: priority,
            date: date,
            source: TodaySource(provider: row.provider, accountId: row.accountId),
            dedupeKey: "review.\(row.appId).\(row.review.id)",
            content: .review(row),
            destination: .review(row)
        )
    }

    /// The average rating of the synced reviews of both stores (ratings 1 to
    /// 5 only). Internal for tests.
    static func averageRating(of rows: [DashboardReview]) -> Double? {
        let ratings = rows.map(\.review.rating).filter { (1...5).contains($0) }
        guard !ratings.isEmpty else { return nil }
        return Double(ratings.reduce(0, +)) / Double(ratings.count)
    }

    private static func averageRatingCard(rows: [DashboardReview], now: Date) -> TodayCard? {
        guard let average = averageRating(of: rows), let first = rows.first else { return nil }
        let byStore = Dictionary(grouping: rows, by: \.provider)
        let provider = byStore.max { $0.value.count < $1.value.count }?.key ?? first.provider
        return TodayCard(
            id: "today.metric.averageRating",
            section: .numbers,
            priority: Priority.averageRating,
            date: now,
            source: TodaySource(provider: provider, accountId: first.accountId),
            dedupeKey: nil,
            content: .metric(TodayMetric(kind: .averageRating, value: average, scope: nil, sampleCount: rows.count)),
            destination: .allReviews
        )
    }
}
