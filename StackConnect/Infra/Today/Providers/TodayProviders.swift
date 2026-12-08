import Foundation

/// The providers Today asks (plan `today.md` §10): stores and Firebase
/// (phase 1) and code hosts (phase 2), from stored data. Deliveries (phase
/// 4) join this list.
enum TodayProviders {

    @MainActor
    static func live(storage: PersistentStorable) -> [any TodayCardProviding] {
        [
            AppStoreTodayProvider(storage: storage),
            GooglePlayTodayProvider(storage: storage),
            StoreReviewsTodayProvider(storage: storage),
            FirebaseTodayProvider(storage: storage),
            CodeHostTodayProvider(storage: storage)
        ]
    }

    /// Every provider's cards, in provider order.
    @MainActor
    static func cards(from providers: [any TodayCardProviding], context: TodayContext) async -> [TodayCard] {
        var cards: [TodayCard] = []
        for provider in providers {
            cards += await provider.cards(context: context)
        }
        return cards
    }
}
