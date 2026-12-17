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
    /// A row of a Phase D list widget was opened: tracked. Returns where it
    /// leads; navigating is the View's job.
    @discardableResult
    func open(_ row: NowWidgetRow) -> TodayDestination
    /// Dismisses a Live or Needs attention item (plan `now-tab.md` §3); the
    /// same ids as Now, so it leaves Now too. The Undo toast shows.
    func dismiss(_ item: TodayFeedCard, method: NowDismissMethod)
    /// Undo of the toast's dismissal: the item shows again.
    func undoDismiss()
    /// The toast's time is up (`undo` is the one it showed).
    func expireUndo(_ undo: NowDismissUndo)
}

// MARK: - Content

/// What a full list shows: a widget's items, or the runs Numbers' Pipelines
/// tile counts (no widget of its own).
enum NowWidgetListContent: Hashable {
    case widget(NowWidgetKind)
    case pipelineRuns

    /// The widget kind the list reads and words its empty state as (CI/CD
    /// health for the runs: same repositories, same window).
    var kind: NowWidgetKind {
        switch self {
        case .widget(let kind): return kind
        case .pipelineRuns:     return .pipelinesHealth
        }
    }

    /// `kind` of the screen view and the screen's identifier suffix.
    var analyticsValue: String {
        switch self {
        case .widget(let kind): return kind.analyticsValue
        case .pipelineRuns:     return "pipeline_runs"
        }
    }

    var title: String {
        switch self {
        case .widget(let kind):
            return NowWidgetCopy.title(kind)
        case .pipelineRuns:
            return TodayMetricPresentation(metric: TodayMetric(kind: .pipelines, value: 0, scope: nil, sampleCount: nil)).title
        }
    }
}

// MARK: - UiState

struct NowWidgetListUiState {
    let content: NowWidgetListContent
    var kind: NowWidgetKind { content.kind }
    /// Every item of the widget, in Now's order, not limited.
    var items: [TodayFeedCard] = []
    /// Every row of a Phase D list widget (Release radar…), in the widget's
    /// order.
    var rows: [NowWidgetRow] = []
    var hasLoaded = false
    /// The stored accounts' names: items of two accounts or more show under
    /// one header per account.
    var accountDirectory = NowAccountDirectory.empty
    /// The Undo toast after a dismissal; `nil` when none shows.
    var undo: NowDismissUndo?

    var isEmpty: Bool { items.isEmpty && rows.isEmpty }
    /// Live and Needs attention items can be swiped away (the help line
    /// under the title says so).
    var isDismissible: Bool { kind.section?.isDismissible ?? false }

    /// The rows by account (one header-less section with one account, or
    /// for a kind that isn't grouped).
    var rowSections: [NowAccountSection<NowWidgetRow>] {
        (kind.groupsByAccount ? accountDirectory : .empty).sections(rows, accountId: \.accountId)
    }

    /// The items by account (Numbers stays one grid of totals).
    var itemSections: [NowAccountSection<TodayFeedCard>] {
        (kind.groupsByAccount ? accountDirectory : .empty).sections(items) { $0.card.source.accountId }
    }
}

// MARK: - Implementation

/// A Now widget's full list (plan `now-tab.md` §4.1): the same cards as the
/// widget (same providers, same dedupe and supersede rules as Now), every
/// one of them, in Now's order (priority, then newest).
@MainActor
final class NowWidgetListViewModel: NowWidgetListViewModelProtocol {

    @Published private(set) var uiState: NowWidgetListUiState

    private let newSince: Date?
    private let storage: PersistentStorable
    private let readStateStore: TodayReadStateStoring
    private let providers: [any TodayCardProviding]
    private let widgetDataReader: NowWidgetDataReading
    private let analytics: AnalyticsTracking
    private let now: () -> Date

    /// Every card of every section (the section is picked after the
    /// dismissed ones leave, like Now).
    private var cards: [TodayCard] = []
    /// `newSince` as the opening, with the ids opened so far.
    private var readState: TodayReadState
    /// Every read-state write of the app, in order (shared with Now).
    private let readStateQueue: TodayReadStateQueue
    /// The last read-state write this screen asked (seen, dismissed, Undo).
    /// Internal for tests.
    private(set) var pendingReadStateWrite: Task<Void, Never>?

    init(
        kind: NowWidgetKind,
        newSince: Date?,
        content: NowWidgetListContent? = nil,
        storage: PersistentStorable? = nil,
        readStateStore: TodayReadStateStoring? = nil,
        readStateQueue: TodayReadStateQueue? = nil,
        providers: [any TodayCardProviding]? = nil,
        widgetDataReader: NowWidgetDataReading? = nil,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        now: @escaping () -> Date = Date.init
    ) {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.uiState = NowWidgetListUiState(content: content ?? .widget(kind))
        self.newSince = newSince
        self.storage = storage
        self.readStateStore = readStateStore ?? TodayReadStateStore(storage: storage)
        self.readStateQueue = readStateQueue ?? .shared
        self.providers = providers ?? TodayProviders.live(storage: storage)
        self.widgetDataReader = widgetDataReader ?? NowWidgetDataReader(storage: storage)
        self.analytics = analytics
        self.now = now
        self.readState = TodayReadState(lastOpenedAt: newSince)
    }

    func appeared() {
        analytics.track(.screenView(.nowWidgetList, parameters: [
            AnalyticsParameterKey.kind: .string(uiState.content.analyticsValue)
        ]))
    }

    func load() async {
        let date = now()
        let accounts = await HomeWidgetDataLoader.loadAccounts(storage: storage)
        let context = TodayContext(now: date, accounts: accounts)
        uiState.accountDirectory = NowAccountDirectory(accounts: accounts)
        if uiState.kind.section != nil {
            cards = await TodayProviders.cards(from: providers, context: context)
        } else {
            cards = []
            // Only this list's kind is read.
            let data = await widgetDataReader.read(context: context, kinds: [uiState.kind])
            uiState.rows = uiState.content == .pipelineRuns ? data.pipelineRuns : data.rows(of: uiState.kind)
        }
        // After every pending write (this screen's and Now's), so a card
        // just dismissed doesn't flash back.
        let stored = await readStateQueue.load(readStateStore)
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
        analytics.track(NowWidgetTap.event(widget: uiState.kind, element: NowWidgetElement(card: item.card),
                                           destination: item.card.destination, on: .nowWidgetList))
        readState.markSeen(item.id)
        let seenId = item.id
        pendingReadStateWrite = readStateQueue.update(readStateStore) { $0.markSeen(seenId) }
        rebuild()
        return item.card.destination
    }

    @discardableResult
    func open(_ row: NowWidgetRow) -> TodayDestination {
        analytics.track(NowWidgetTap.event(widget: uiState.kind, element: .row, destination: row.destination, on: .nowWidgetList))
        return row.destination
    }

    func dismiss(_ item: TodayFeedCard, method: NowDismissMethod) {
        guard item.card.section.isDismissible, !readState.isDismissed(item.id) else { return }
        analytics.track(NowCardDismissal.event(item.card, method: method, on: .nowWidgetList))
        readState.dismiss(item.id)
        saveDismissal(item.id, dismissed: true)
        rebuild()
        uiState.undo = NowDismissUndo(cardId: item.id)
    }

    func undoDismiss() {
        guard let undo = uiState.undo else { return }
        uiState.undo = nil
        readState.undismiss(undo.cardId)
        saveDismissal(undo.cardId, dismissed: false)
        rebuild()
    }

    func expireUndo(_ undo: NowDismissUndo) {
        guard uiState.undo == undo else { return }
        uiState.undo = nil
    }

    private func saveDismissal(_ cardId: String, dismissed: Bool) {
        pendingReadStateWrite = NowCardDismissal.save(cardId, dismissed: dismissed, store: readStateStore, queue: readStateQueue)
    }

    // MARK: - Building

    /// The section's cards after Now's rules (supersede, dismissed, dedupe)
    /// in Now's order (priority, then newest, then id), so the widget's
    /// first items are the list's first items.
    static func items(of section: TodaySection, in cards: [TodayCard], readState: TodayReadState = .empty) -> [TodayCard] {
        TodayFeedBuilder.sorted(TodayFeedBuilder.visible(cards, readState: readState).filter { $0.section == section })
    }

    private func rebuild() {
        // The dismissed ids Now uses: a card dismissed on either screen is
        // gone from both.
        guard let section = uiState.kind.section else {
            uiState.items = []
            return
        }
        uiState.items = Self.items(of: section, in: cards, readState: readState).map { card in
            TodayFeedCard(card: card, isNew: TodayFeedBuilder.isNew(card, readState: readState))
        }
    }
}
