import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol TodayActivityViewModelProtocol: ObservableObject {
    var uiState: TodayActivityUiState { get }
    /// Reads every Activity card from stored data (no network).
    func load() async
    /// Shows one host's activity, or all of it.
    func select(_ filter: TodayActivityFilter)
    /// A row was opened: tracked and marked seen. Returns where it leads;
    /// navigating is the View's job.
    @discardableResult
    func open(_ item: TodayActivityItem) -> TodayDestination
}

// MARK: - UiState

/// The host filter: everything, or one code host the user has an account of.
enum TodayActivityFilter: Hashable, Identifiable {
    case all
    case host(CodeHostKind)

    var id: String { analyticsValue }

    /// The `provider` analytics parameter (fixed values).
    var analyticsValue: String {
        switch self {
        case .all:            return "all"
        case .host(let host): return host.providerType.rawValue
        }
    }

    func includes(_ card: TodayCard) -> Bool {
        switch self {
        case .all:            return true
        case .host(let host): return card.source.provider == host.providerType
        }
    }
}

/// One row: an Activity card and its unread mark.
struct TodayActivityItem: Identifiable, Hashable {
    let card: TodayCard
    /// Happened after Today's previous opening and never opened.
    let isNew: Bool

    var id: String { card.id }
}

/// The rows of one day, newest first.
struct TodayActivityDay: Identifiable, Hashable {
    /// The day's start.
    let day: Date
    let items: [TodayActivityItem]

    var id: Date { day }
}

struct TodayActivityUiState {
    /// Newest day first.
    var days: [TodayActivityDay] = []
    /// `.all` then each code host the user has an account of; empty (no
    /// filter shown) without any.
    var filters: [TodayActivityFilter] = []
    var filter: TodayActivityFilter = .all
    var hasLoaded = false

    var isEmpty: Bool { days.isEmpty }
}

// MARK: - Implementation

/// Every card of Today's Activity section (plan `today.md` §8, prototype
/// board 5), not limited: grouped by day, filtered by code host, the new
/// ones marked. The same cards as Today (same providers, same dedupe: an
/// item in Needs attention is not repeated here).
@MainActor
final class TodayActivityViewModel: TodayActivityViewModelProtocol {

    @Published private(set) var uiState = TodayActivityUiState()

    private let newSince: Date?
    private let storage: PersistentStorable
    private let readStateStore: TodayReadStateStoring
    /// Every read-state write of the app, in order (shared with Now).
    private let readStateQueue: TodayReadStateQueue
    private let providers: [any TodayCardProviding]
    private let analytics: AnalyticsTracking
    private let featureFlags: FeatureFlags
    private let calendar: Calendar
    private let now: () -> Date

    private var cards: [TodayCard] = []
    /// `newSince` as the opening, with the ids opened so far.
    private var readState: TodayReadState

    init(
        newSince: Date?,
        storage: PersistentStorable? = nil,
        readStateStore: TodayReadStateStoring? = nil,
        readStateQueue: TodayReadStateQueue? = nil,
        providers: [any TodayCardProviding]? = nil,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        featureFlags: FeatureFlags = .shared,
        calendar: Calendar = .current,
        now: @escaping () -> Date = Date.init
    ) {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.newSince = newSince
        self.storage = storage
        self.readStateStore = readStateStore ?? TodayReadStateStore(storage: storage)
        self.readStateQueue = readStateQueue ?? .shared
        self.providers = providers ?? TodayProviders.live(storage: storage)
        self.analytics = analytics
        self.featureFlags = featureFlags
        self.calendar = calendar
        self.now = now
        self.readState = TodayReadState(lastOpenedAt: newSince)
    }

    func load() async {
        let accounts = await HomeWidgetDataLoader.loadAccounts(storage: storage)
        let all = await TodayProviders.cards(from: providers, context: TodayContext(now: now(), accounts: accounts))
        cards = TodayFeedBuilder.deduplicated(all)
            .filter { $0.section == .activity }
            .sorted { ($0.date, $0.id) > ($1.date, $1.id) }
        let stored = await readStateQueue.load(readStateStore)
        readState = TodayReadState(lastOpenedAt: newSince, seenCardIds: stored.seenCardIds)

        let hosts = CodeHostKind.allCases.filter { host in
            accounts.values.contains { $0.providerType == host.providerType && SyncService.isSynced($0, featureFlags: featureFlags) }
        }
        uiState.filters = hosts.isEmpty ? [] : [.all] + hosts.map(TodayActivityFilter.host)
        if !uiState.filters.contains(uiState.filter) {
            uiState.filter = .all
        }
        rebuild()
        uiState.hasLoaded = true
    }

    func select(_ filter: TodayActivityFilter) {
        guard filter != uiState.filter else { return }
        analytics.track(.buttonTap(.activityHostFilter, on: .todayActivity, parameters: [
            AnalyticsParameterKey.provider: .string(filter.analyticsValue)
        ]))
        uiState.filter = filter
        rebuild()
    }

    @discardableResult
    func open(_ item: TodayActivityItem) -> TodayDestination {
        analytics.track(.action(.todayCardOpened, on: .todayActivity, parameters: [
            AnalyticsParameterKey.kind: .string(item.card.content.analyticsKind),
            AnalyticsParameterKey.section: .string(item.card.section.analyticsValue),
            AnalyticsParameterKey.provider: .string(item.card.source.provider.rawValue)
        ]))
        readState.markSeen(item.id)
        let seenId = item.id
        readStateQueue.update(readStateStore) { $0.markSeen(seenId) }
        rebuild()
        return item.card.destination
    }

    // MARK: - Building

    private func rebuild() {
        let filter = uiState.filter
        let items = cards.filter(filter.includes).map { card in
            TodayActivityItem(card: card, isNew: TodayFeedBuilder.isNew(card, readState: readState))
        }
        uiState.days = Self.days(items, calendar: calendar)
    }

    /// `items` (newest first) grouped by their day, newest day first.
    static func days(_ items: [TodayActivityItem], calendar: Calendar) -> [TodayActivityDay] {
        var days: [TodayActivityDay] = []
        var current: (day: Date, items: [TodayActivityItem])?
        for item in items {
            let day = calendar.startOfDay(for: item.card.date)
            if let open = current, open.day == day {
                current?.items.append(item)
            } else {
                if let open = current { days.append(TodayActivityDay(day: open.day, items: open.items)) }
                current = (day, [item])
            }
        }
        if let open = current { days.append(TodayActivityDay(day: open.day, items: open.items)) }
        return days
    }
}
