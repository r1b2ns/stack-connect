import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol NowWidgetListViewModelProtocol: ObservableObject {
    var uiState: NowWidgetListUiState { get }
    /// The screen appeared: tracked (`now_widget_list`, with `kind`).
    func appeared()
    /// Reads every item of the widget from stored data (no network).
    func load() async
    /// An item was opened: tracked and marked seen. Returns where it leads;
    /// navigating is the View's job.
    @discardableResult
    func open(_ item: TodayFeedCard) -> TodayDestination
}

// MARK: - UiState

struct NowWidgetListUiState {
    let kind: NowWidgetKind
    /// Every item of the widget, newest first, not limited.
    var items: [TodayFeedCard] = []
    var hasLoaded = false

    var isEmpty: Bool { items.isEmpty }
}

// MARK: - Implementation

/// A Now widget's full list (plan `now-tab.md` §4.1): the same cards as the
/// widget (same providers, same dedupe and supersede rules as Now), every
/// one of them, newest first.
@MainActor
final class NowWidgetListViewModel: NowWidgetListViewModelProtocol {

    @Published private(set) var uiState: NowWidgetListUiState

    private let newSince: Date?
    private let storage: PersistentStorable
    private let readStateStore: TodayReadStateStoring
    private let providers: [any TodayCardProviding]
    private let analytics: AnalyticsTracking
    private let now: () -> Date

    private var cards: [TodayCard] = []
    /// `newSince` as the opening, with the ids opened so far.
    private var readState: TodayReadState

    init(
        kind: NowWidgetKind,
        newSince: Date?,
        storage: PersistentStorable? = nil,
        readStateStore: TodayReadStateStoring? = nil,
        providers: [any TodayCardProviding]? = nil,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        now: @escaping () -> Date = Date.init
    ) {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.uiState = NowWidgetListUiState(kind: kind)
        self.newSince = newSince
        self.storage = storage
        self.readStateStore = readStateStore ?? TodayReadStateStore(storage: storage)
        self.providers = providers ?? TodayProviders.live(storage: storage)
        self.analytics = analytics
        self.now = now
        self.readState = TodayReadState(lastOpenedAt: newSince)
    }

    func appeared() {
        analytics.track(.screenView(.nowWidgetList, parameters: [
            AnalyticsParameterKey.kind: .string(uiState.kind.analyticsValue)
        ]))
    }

    func load() async {
        let date = now()
        let accounts = await HomeWidgetDataLoader.loadAccounts(storage: storage)
        let all = await TodayProviders.cards(from: providers, context: TodayContext(now: date, accounts: accounts))
        if let section = uiState.kind.section {
            cards = Self.items(of: section, in: all)
        } else {
            cards = []
        }
        let stored = await readStateStore.load()
        readState = TodayReadState(lastOpenedAt: newSince, seenCardIds: stored.seenCardIds,
                                   dismissedCardIds: stored.dismissedCardIds)
        rebuild()
        uiState.hasLoaded = true
    }

    @discardableResult
    func open(_ item: TodayFeedCard) -> TodayDestination {
        analytics.track(.action(.todayCardOpened, on: .nowWidgetList, parameters: [
            AnalyticsParameterKey.kind: .string(item.card.content.analyticsKind),
            AnalyticsParameterKey.section: .string(item.card.section.analyticsValue),
            AnalyticsParameterKey.provider: .string(item.card.source.provider.rawValue)
        ]))
        readState.markSeen(item.id)
        let seenId = item.id
        let store = readStateStore
        Task {
            var stored = await store.load()
            stored.markSeen(seenId)
            await store.save(stored)
        }
        rebuild()
        return item.card.destination
    }

    // MARK: - Building

    /// The section's cards after Now's rules (supersede, dedupe), newest
    /// first (then id, stable).
    static func items(of section: TodaySection, in cards: [TodayCard]) -> [TodayCard] {
        TodayFeedBuilder.deduplicated(TodayFeedBuilder.withoutSuperseded(cards))
            .filter { $0.section == section }
            .sorted { ($0.date, $0.id) > ($1.date, $1.id) }
    }

    private func rebuild() {
        // The dismissed ids Now uses: a card dismissed on either screen is
        // gone from both.
        uiState.items = TodayFeedBuilder.withoutDismissed(cards, readState: readState).map { card in
            TodayFeedCard(card: card, isNew: TodayFeedBuilder.isNew(card, readState: readState))
        }
    }
}
