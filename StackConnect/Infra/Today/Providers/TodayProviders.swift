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
    /// The providers run concurrently, off the main actor.
    static func cards(from providers: [any TodayCardProviding], context: TodayContext) async -> [TodayCard] {
        let results = await withTaskGroup(of: (Int, [TodayCard]).self) { group in
            for (index, provider) in providers.enumerated() {
                group.addTask { (index, await provider.cards(context: context)) }
            }
            var results: [(Int, [TodayCard])] = []
            for await result in group { results.append(result) }
            return results
        }
        let cards = results.sorted { $0.0 < $1.0 }.flatMap(\.1)
        return TodayCrashSpikeReviewLinker.link(cards)
    }
}
