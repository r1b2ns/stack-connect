import Foundation

/// The providers Today asks (plan `today.md` §10): stores and Firebase
/// (phase 1), code hosts (phase 2) and deliveries (phase 4), from stored
/// data.
enum TodayProviders {

    @MainActor
    static func live(storage: PersistentStorable) -> [any TodayCardProviding] {
        [
            AppStoreTodayProvider(storage: storage),
            CertificatesTodayProvider(storage: storage),
            GooglePlayTodayProvider(storage: storage),
            CurrentReleaseTodayProvider(storage: storage),
            StoreReviewsTodayProvider(storage: storage),
            FirebaseTodayProvider(storage: storage),
            CodeHostTodayProvider(storage: storage),
            DeliveryTodayProvider(storage: storage)
        ]
    }

    /// Every provider's cards, in provider order, with the low reviews that
    /// may come from a crash spike marked (`TodayCrashSpikeReviewLinker`).
    @MainActor
    static func cards(from providers: [any TodayCardProviding], context: TodayContext) async -> [TodayCard] {
        var cards: [TodayCard] = []
        for provider in providers {
            cards += await provider.cards(context: context)
        }
        return TodayCrashSpikeReviewLinker.link(cards)
    }
}
