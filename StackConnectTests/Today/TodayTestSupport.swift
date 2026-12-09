import Foundation
@testable import StackConnect

/// Builders shared by the Today tests.
enum TodayFixtures {

    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func card(
        _ id: String,
        section: TodaySection,
        priority: Int = 0,
        minutesAgo: Double = 10,
        provider: ProviderType = .apple,
        accountId: String = "acc",
        dedupeKey: String? = nil
    ) -> TodayCard {
        TodayCard(
            id: id,
            section: section,
            priority: priority,
            date: now.addingTimeInterval(-minutesAgo * 60),
            source: TodaySource(provider: provider, accountId: accountId),
            dedupeKey: dedupeKey,
            content: .metric(TodayMetric(kind: .downloads, value: 1, scope: nil, sampleCount: nil)),
            destination: .none
        )
    }

    static func account(
        _ id: String = "acc",
        name: String = "Northwind",
        provider: ProviderType = .apple,
        daysAgo: Double = 10
    ) -> AccountModel {
        AccountModel(id: id, name: name, providerType: provider, createdAt: now.addingTimeInterval(-daysAgo * 86_400))
    }

    static func readyAccount(_ id: String = "acc", provider: ProviderType = .apple) -> TodayAccountState {
        TodayAccountState(id: id, name: "Northwind", provider: provider, status: .ready)
    }

    static func input(
        _ cards: [TodayCard],
        readState: TodayReadState = .empty,
        accounts: [TodayAccountState] = [readyAccount()],
        isOffline: Bool = false,
        lastUpdatedAt: Date? = nil,
        expanded: Set<TodaySection> = []
    ) -> TodayFeedBuilder.Input {
        TodayFeedBuilder.Input(
            cards: cards,
            readState: readState,
            accounts: accounts,
            isOffline: isOffline,
            lastUpdatedAt: lastUpdatedAt,
            expandedSections: expanded,
            now: now
        )
    }
}

extension TodayFeedSection {
    var ids: [String] { cards.map(\.id) }
}
