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
        lastUpdatedAt: Date? = nil
    ) -> TodayFeedBuilder.Input {
        TodayFeedBuilder.Input(
            cards: cards,
            readState: readState,
            accounts: accounts,
            isOffline: isOffline,
            lastUpdatedAt: lastUpdatedAt,
            now: now
        )
    }
}

extension TodayFeedSection {
    var ids: [String] { cards.map(\.id) }
}

/// Returns `data` for every read (the Phase D widgets) and records the
/// kinds each read asked.
final class StubNowWidgetDataReader: NowWidgetDataReading, @unchecked Sendable {
    var data: NowWidgetData
    private(set) var requestedKinds: [Set<NowWidgetKind>] = []

    init(_ data: NowWidgetData = .empty) {
        self.data = data
    }

    func read(context: TodayContext, kinds: Set<NowWidgetKind>) async -> NowWidgetData {
        requestedKinds.append(kinds)
        return data
    }
}

extension TodayFixtures {

    /// A Release radar row of an App Store version in review.
    static func releaseRow(_ id: String = "r1", accountId: String = "acc", destination: TodayDestination = .allReviews) -> NowWidgetRow {
        let app = AppModel(id: id, name: "Orbit", bundleId: "com.northwind.\(id)", platform: "IOS", accountId: accountId,
                           appStoreState: .inReview, versionString: "2.6.1")
        let entry = DashboardEntry(id: "asc.acc.\(id)", provider: .apple, accountId: accountId, appId: id, name: "Orbit", iconUrl: nil,
                                   platform: .iOS, statusText: "In Review", statusColor: .orange, versionText: "2.6.1",
                                   progress: nil, recency: now, target: .appStore(app), account: nil)
        return NowWidgetRow(id: "release.\(id)", date: now, accountId: accountId, content: .release(NowReleaseRadarItem(entry: entry, stage: .inReview)),
                            destination: destination)
    }
}
