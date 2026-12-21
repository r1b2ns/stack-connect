import Combine
import Foundation
import StackProtocols

// MARK: - Sync seam

/// What Today needs from the sync: its state (to refresh when a run ends
/// and to show first loads) and a manual run (pull to refresh, Try again).
@MainActor
protocol TodaySyncControlling: AnyObject {
    var syncState: SyncState { get }
    var syncStatePublisher: AnyPublisher<SyncState, Never> { get }
    @discardableResult
    func syncAll(mode: SyncMode, trigger: SyncTrigger?, screen: AnalyticsScreen?) -> Task<Void, Never>
}

extension SyncService: TodaySyncControlling {
    var syncState: SyncState { state }
    var syncStatePublisher: AnyPublisher<SyncState, Never> { $state.eraseToAnyPublisher() }
}

// MARK: - Protocol

@MainActor
protocol TodayViewModelProtocol: ObservableObject, NowWidgetLayoutEditing {
    var uiState: TodayUiState { get }
    /// Today appeared: remembers when it was last opened (for "new"), then
    /// loads the stored data.
    func appeared() async
    /// Today is on screen again after a pushed screen or another tab: the
    /// cards opened meanwhile (All activity, a card's screen) are no longer
    /// "new"; when Today was last opened stays as it was.
    func reappeared() async
    /// Rebuilds the feed from stored data (no network). Calls that overlap
    /// one in flight share it and one more build with the newest data.
    func load() async
    /// Pull to refresh: a manual sync of every account, then a reload.
    func refresh() async
    /// "Try again" of a failed account: a manual sync (all accounts).
    func retry()
    /// The "Sign in again" row at the top of Now: the reconnect wizard of
    /// the account (`.none` in edit mode). Navigating is the View's job.
    @discardableResult
    func signIn(_ account: TodayAccountState) -> TodayDestination
    /// A card was opened: tracked and marked seen. Returns where it leads;
    /// navigating is the View's job.
    @discardableResult
    func open(_ card: TodayFeedCard) -> TodayDestination
    /// A row of a Phase D list widget was opened: tracked. Returns where it
    /// leads; navigating is the View's job.
    @discardableResult
    func open(_ row: NowWidgetRow, in kind: NowWidgetKind) -> TodayDestination
    /// "See all · N" of a list widget: tracked. Returns where it leads (the
    /// widget's full list; New reviews keeps All reviews, Q9); navigating is
    /// the View's job.
    @discardableResult
    func seeAll(_ kind: NowWidgetKind) -> TodayDestination
    /// A widget's title: tracked (`now_widget_tap`). Returns where it leads
    /// (list widgets: their full list; Numbers: All apps, Q14); navigating
    /// is the View's job.
    @discardableResult
    func openHeader(_ kind: NowWidgetKind) -> TodayDestination
    /// A widget's title, for a widget whose body knows its screen (a Growth
    /// widget opens its pinned project): tracked. Returns where it leads.
    @discardableResult
    func openHeader(_ widget: NowFeedWidget) -> TodayDestination
    /// A summary widget's number or one of its rows: tracked. Returns where
    /// it leads (the widget's main screen).
    @discardableResult
    func openSummary(_ widget: NowFeedWidget, element: NowWidgetElement) -> TodayDestination
    /// Refreshes the numbers of the Firebase projects Now's Growth widgets
    /// pin (throttled, like the Home's Firebase widgets), then reloads.
    func refreshPinnedFirebaseProjects() async
    /// "All apps and accounts" at the top of Now: tracked. Returns the
    /// Accounts list (the screen of Settings › Accounts); navigating is the
    /// View's job.
    @discardableResult
    func openAllApps() -> TodayDestination
    /// Dismisses a Live or Needs attention card (plan `now-tab.md` §3): it
    /// leaves Now and the full lists, the next card moves up, the Undo toast
    /// shows. Only hides it: nothing changes in the store or code host.
    func dismiss(_ card: TodayFeedCard, method: NowDismissMethod)
    /// Undo of the toast's dismissal: the card shows again.
    func undoDismiss()
    /// The toast's time is up (`undo` is the one it showed).
    func expireUndo(_ undo: NowDismissUndo)
    /// Adds a widget at the end of Now and saves the layout. `false` when the
    /// same widget is already there or its kind isn't offered yet.
    @discardableResult
    func addWidget(_ kind: NowWidgetKind, target: NowWidgetTarget?) -> Bool
    /// Removes a widget from Now and saves the layout.
    @discardableResult
    func removeWidget(id: UUID) -> Bool
    /// Moves a widget so it ends at `index`, saves the layout and tracks
    /// `now_widget_moved`.
    @discardableResult
    func moveWidget(id: UUID, to index: Int) -> Bool
    /// A drop on another widget: the dragged widget takes its place (after
    /// it when dragged down, before it when dragged up).
    @discardableResult
    func moveWidget(id: UUID, onto targetId: UUID) -> Bool
    /// VoiceOver "Move up" (-1) / "Move down" (+1).
    @discardableResult
    func moveWidget(id: UUID, by offset: Int) -> Bool
    /// Today is on screen with the app active (or not): live runs are polled
    /// only then (plan `today.md` §6.4).
    func setVisible(_ visible: Bool)

    // MARK: Edit mode (plan `now-tab.md` §4)

    /// A long press on Now (or its VoiceOver action, or the gallery's "Edit
    /// Widgets"): edit mode on. While it is on, nothing navigates and no
    /// card can be dismissed.
    func enterEditMode(source: NowEditModeSource)
    /// OK: edit mode off (the changes are already saved).
    func exitEditMode()
    /// The red "−" of a widget: asks to confirm its removal (the alert shows
    /// while `uiState.pendingRemoval` is set).
    func askToRemoveWidget(id: UUID)
    /// Remove in the alert: the widget leaves Now and the layout is saved.
    func confirmRemoval(_ removal: NowWidgetRemoval)
    /// Cancel in the alert: the widget stays.
    func cancelRemoval(_ removal: NowWidgetRemoval)
    /// The alert closed (either button): it no longer shows. Changes nothing.
    func clearPendingRemoval()
}

extension TodayViewModelProtocol {
    /// A long press on Now.
    func enterEditMode() {
        enterEditMode(source: .longPress)
    }
}

// MARK: - UiState

struct TodayUiState {
    var feed: TodayFeed = .empty
    /// The stored data was read at least once (first paint).
    var hasLoaded = false
    var isRefreshing = false
    /// The day the kicker shows.
    var date = Date()
    /// Today's previous opening: what happened after it is "new" (All
    /// activity takes it along).
    var newSince: Date?
    /// Now's widgets and their order (plan `now-tab.md` §2). The default
    /// until the stored one is read.
    var layout = NowWidgetLayout.makeDefault()
    /// The stored layout was read (or nothing was stored). Until then (and
    /// while the last read failed) the layout can't change: edit mode and
    /// the Widgets gallery stay closed, so an edit can't overwrite the
    /// user's stored layout with the default one.
    var isLayoutLoaded = false
    /// What the Phase D widgets show (Release radar…), read with the feed.
    var widgetData = NowWidgetData.empty
    /// The stored accounts' names: a widget with items of two accounts or
    /// more groups them under one header per account.
    var accountDirectory = NowAccountDirectory.empty
    /// The Undo toast after a dismissal; `nil` when none shows.
    var undo: NowDismissUndo?
    /// Browsing, or editing the widgets (long press, OK).
    var mode: NowMode = .browsing
    /// The widget whose removal waits for the user's confirmation.
    var pendingRemoval: NowWidgetRemoval?

    var isEditing: Bool { mode == .editing }

    /// Edit mode and the Widgets gallery can open.
    var canEditLayout: Bool { isLayoutLoaded }

    /// The toolbar's "+" (Add Account), browsing only. Like the accounts
    /// list's "Add Account" row, hidden while the no-accounts card shows (it
    /// already connects one), and until the feed was read so it doesn't
    /// flash in before that card.
    var showsAddAccountButton: Bool {
        !isEditing && hasLoaded && !feed.showsNoAccountsCard
    }

    /// Accounts exist but the user removed every widget (or, browsing, only
    /// widgets that can't show anything now are left): the "Add widgets"
    /// empty state.
    var showsEmptyLayout: Bool {
        guard hasLoaded, !feed.showsNoAccountsCard else { return false }
        return layout.widgets.isEmpty || (!isEditing && displayableWidgetCount == 0)
    }

    private var displayableWidgetCount: Int {
        NowWidgetBoard.displayableCount(layout: layout, feed: feed, data: widgetData)
    }

    /// The widgets on screen: the layout's, in its order, each with its
    /// section. Browsing, a widget without cards is not shown; in edit mode
    /// every widget shows (an empty one with its empty text), so it can be
    /// moved or removed.
    var widgets: [NowFeedWidget] {
        NowWidgetBoard.widgets(layout: layout, feed: feed, data: widgetData, includesEmpty: isEditing)
    }

    /// Accounts exist and nothing is loading, but no widget has anything to
    /// show: the "all quiet" state. Never in edit mode (the empty widgets
    /// show there).
    var isQuiet: Bool {
        !isEditing && !feed.showsNoAccountsCard && feed.loadingAccounts.isEmpty && widgets.isEmpty && displayableWidgetCount > 0
    }
}

// MARK: - Implementation

@MainActor
final class TodayViewModel: TodayViewModelProtocol {

    @Published private(set) var uiState = TodayUiState()

    private let storage: PersistentStorable
    private let readStateStore: TodayReadStateStoring
    private let layoutStore: NowWidgetLayoutStoring
    /// Every read-state write of the app, in order (shared with the full
    /// lists and All activity).
    private let readStateQueue: TodayReadStateQueue
    /// The stored layout's read in flight (appearing and loading share it).
    private var layoutLoadTask: Task<Void, Never>?
    /// The layout saves, in order: the last change is the one stored.
    /// Internal for tests.
    private(set) var pendingLayoutSave: Task<Void, Never>?
    private let providers: [any TodayCardProviding]
    private let sync: TodaySyncControlling
    private let connectivity: ConnectivityProviding
    private let analytics: AnalyticsTracking
    private let liveRefresher: TodayLiveRefreshing
    private let serviceSnapshots: TodayServiceSnapshotRefreshing
    private let widgetDataReader: NowWidgetDataReading
    private let firebaseRefresher: () -> FirebaseAnalyticsWidgetRefreshing
    /// The account statuses the lists' badges show: Needs attention's
    /// "Sign in again" cards (`TodaySignInCards`).
    private let accountStatus: AccountStatusProviding
    /// Flag `appleIdSignIn`: the sign-in cards may name the Apple ID.
    private let namesAppleId: () -> Bool
    private var firebaseRefresherInstance: FirebaseAnalyticsWidgetRefreshing?
    private let now: () -> Date
    private var cancellables = Set<AnyCancellable>()
    private var isVisible = false
    /// The build in flight (`load()` is single-flight) and whether a call
    /// arrived meanwhile and needs one more build with the newest data.
    private var loadTask: Task<Void, Never>?
    private var reloadRequested = false

    /// Sync state changes closer than this (accounts finishing one after the
    /// other) rebuild the feed once.
    static let syncChangeDebounce: DispatchQueue.SchedulerTimeType.Stride = .milliseconds(400)

    /// The read state with `lastOpenedAt` as it was when Today appeared, so
    /// "new" marks stay while the user looks (the stored one moves to now).
    private var readState = TodayReadState.empty
    /// The last read-state write this screen asked (seen, dismissed, Undo,
    /// the opening); they run in order on `readStateQueue`. Internal for
    /// tests.
    private(set) var pendingReadStateWrite: Task<Void, Never>?
    /// The last input, to rebuild the feed without reading storage again
    /// (a card opened, "See all").
    private var lastInput: TodayFeedBuilder.Input?
    /// Widgets added, removed and moved since edit mode was entered
    /// (`changes` of `now_edit_mode_exited`).
    private var editChanges = 0

    init(
        storage: PersistentStorable? = nil,
        readStateStore: TodayReadStateStoring? = nil,
        layoutStore: NowWidgetLayoutStoring? = nil,
        readStateQueue: TodayReadStateQueue? = nil,
        providers: [any TodayCardProviding]? = nil,
        sync: TodaySyncControlling? = nil,
        connectivity: ConnectivityProviding = ConnectivityMonitor.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        liveRefresher: TodayLiveRefreshing? = nil,
        serviceSnapshots: TodayServiceSnapshotRefreshing? = nil,
        widgetDataReader: NowWidgetDataReading? = nil,
        firebaseRefresher: (() -> FirebaseAnalyticsWidgetRefreshing)? = nil,
        accountStatus: AccountStatusProviding? = nil,
        namesAppleId: @escaping () -> Bool = { FeatureFlags.shared.isEnabled(.appleIdSignIn) },
        now: @escaping () -> Date = Date.init,
        syncChangeDebounce: DispatchQueue.SchedulerTimeType.Stride = TodayViewModel.syncChangeDebounce
    ) {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.storage = storage
        self.readStateStore = readStateStore ?? TodayReadStateStore(storage: storage)
        self.layoutStore = layoutStore ?? NowWidgetLayoutStore(storage: storage)
        self.readStateQueue = readStateQueue ?? .shared
        self.providers = providers ?? TodayProviders.live(storage: storage)
        self.sync = sync ?? SyncService.shared
        self.connectivity = connectivity
        self.analytics = analytics
        self.liveRefresher = liveRefresher ?? TodayLiveRefresher(storage: storage, recorder: DeliveryRecorder(storage: storage))
        self.serviceSnapshots = serviceSnapshots ?? TodayServiceSnapshotRefresher(storage: storage)
        self.widgetDataReader = widgetDataReader ?? NowWidgetDataReader(storage: storage)
        self.firebaseRefresher = firebaseRefresher ?? { FirebaseAnalyticsWidgetRefresher(storage: storage) }
        self.accountStatus = accountStatus ?? AccountStatusService(storage: storage, keychain: KeychainStorable.shared)
        self.namesAppleId = namesAppleId
        self.now = now
        uiState.date = now()

        // A run starting (first loads), an account finishing and the run's
        // end all change what Today shows; a burst of them (many accounts
        // finishing together) rebuilds once.
        self.sync.syncStatePublisher
            .map { SyncProgress(isSyncing: $0.isSyncing, inProgress: $0.accountsInProgress, lastSyncedAt: $0.lastSyncedAt) }
            .removeDuplicates()
            .dropFirst()
            .debounce(for: syncChangeDebounce, scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { await self?.load() }
            }
            .store(in: &cancellables)

        // A sign-in expired or works again: the "Sign in again" cards follow.
        self.accountStatus.changes
            .sink { [weak self] _ in
                Task { await self?.load() }
            }
            .store(in: &cancellables)
    }

    private struct SyncProgress: Equatable {
        let isSyncing: Bool
        let inProgress: Set<String>
        let lastSyncedAt: Date?
    }

    // MARK: Loading

    func appeared() async {
        isVisible = true
        // The layout first: edit mode and the gallery wait for it.
        await loadLayoutIfNeeded()
        let stored = await readStateQueue.load(readStateStore)
        readState = stored
        uiState.newSince = stored.lastOpenedAt
        let openedAt = now()
        pendingReadStateWrite = readStateQueue.update(readStateStore) { $0.lastOpenedAt = openedAt }
        await load()
        await refreshServiceSnapshots()
    }

    func reappeared() async {
        // After this screen's and the other screens' pending writes, so a
        // card just dismissed doesn't flash back.
        let stored = await readStateQueue.load(readStateStore)
        // Seen and dismissed ids from the store (a full list may have
        // changed them), the opening kept: "new" still means after Today's
        // previous opening.
        readState = TodayReadState(lastOpenedAt: readState.lastOpenedAt, seenCardIds: stored.seenCardIds,
                                   dismissedCardIds: stored.dismissedCardIds)
        rebuild { $0.readState = readState }
    }

    func load() async {
        if let inFlight = loadTask {
            reloadRequested = true
            await inFlight.value
            return
        }
        let task = Task { [weak self] in
            guard let self else { return }
            repeat {
                self.reloadRequested = false
                await self.performLoad()
            } while self.reloadRequested
            // Cleared in the same main-actor turn as the last check: a call
            // arriving after it starts a new build instead of joining one
            // that has already ended.
            self.loadTask = nil
        }
        loadTask = task
        await task.value
    }

    /// Reads the stored layout once. A failed read leaves the default on
    /// screen with editing off (`isLayoutLoaded` false); the next load tries
    /// again.
    private func loadLayoutIfNeeded() async {
        guard !uiState.isLayoutLoaded else { return }
        if let inFlight = layoutLoadTask {
            await inFlight.value
            return
        }
        let store = layoutStore
        let task = Task { [weak self] in
            do {
                let stored = try await store.load()
                guard let self else { return }
                self.uiState.layout = stored ?? .makeDefault()
                self.uiState.isLayoutLoaded = true
            } catch {
                // Logged by the store; nothing may be saved over the
                // stored layout until a read succeeds.
            }
            self?.layoutLoadTask = nil
        }
        layoutLoadTask = task
        await task.value
    }

    /// Number of feed builds so far (tests: churn is coalesced).
    private(set) var buildCount = 0

    private func performLoad() async {
        await loadLayoutIfNeeded()
        let date = now()
        let accounts = await HomeWidgetDataLoader.loadAccounts(storage: storage)
        var metadata: [String: SyncMetadata] = [:]
        for id in accounts.keys {
            if let stored = try? await storage.fetch(SyncMetadata.self, id: "sync.account.\(id)") {
                metadata[id] = stored
            }
        }
        let context = TodayContext(now: date, accounts: accounts)
        let accountList = Array(accounts.values)
        let statuses = accountStatus.statuses(for: accountList)
        let signInCards = TodaySignInCards.cards(accounts: accountList, statuses: statuses, namesAppleId: namesAppleId())
        let cards = signInCards + (await TodayProviders.cards(from: providers, context: context))
        let widgetData = await widgetDataReader.read(context: context, kinds: widgetKindsToRead)
        let state = sync.syncState
        let input = TodayFeedBuilder.Input(
            cards: cards,
            readState: readState,
            accounts: TodayAccountStateResolver.states(
                accounts: accountList, metadata: metadata, inProgress: state.accountsInProgress,
                signInAccountIds: TodaySignInCards.signInAccountIds(accounts: accountList, statuses: statuses),
                signInRequiredIds: TodaySignInCards.signInRequiredAccountIds(accounts: accountList, statuses: statuses)
            ),
            hasLoadedAccounts: true,
            isOffline: !connectivity.isCurrentlyOnline(),
            lastUpdatedAt: metadata.values.map(\.lastSyncedAt).max(),
            now: date
        )
        lastInput = input
        uiState.date = date
        uiState.feed = await Self.buildFeed(input)
        uiState.widgetData = widgetData
        uiState.accountDirectory = NowAccountDirectory(accounts: accounts)
        buildCount += 1
        uiState.hasLoaded = true
        updateLiveRefresh()
    }

    /// The Widgets gallery is open: it previews every kind, so every kind
    /// is read; otherwise only the layout's kinds are.
    private var isGalleryOpen = false

    /// The kinds a load reads (internal for tests).
    var widgetKindsToRead: Set<NowWidgetKind> {
        isGalleryOpen ? Set(NowWidgetKind.allCases) : Set(uiState.layout.kinds)
    }

    // MARK: Service snapshots

    /// TestFlight, downloads and Remote Config: fetched when stale (their
    /// freshness rules), then the feed is rebuilt if one changed.
    private func refreshServiceSnapshots() async {
        let pinned = Set(uiState.layout.widgets.compactMap { widget -> String? in
            guard widget.kind == .remoteConfig, case .firebaseProject(let accountId, let projectId)? = widget.target else { return nil }
            return FirebaseAnalyticsWidgetProject.id(accountId: accountId, projectId: projectId)
        })
        if await serviceSnapshots.refreshStale(prioritizing: pinned) {
            await load()
        }
    }

    // MARK: Live refresh

    func setVisible(_ visible: Bool) {
        isVisible = visible
        if visible {
            updateLiveRefresh()
        } else {
            liveRefresher.stop()
        }
    }

    /// Polls while Today is visible and a pipeline runs, a delivery is in
    /// progress or a TestFlight build processes, among the cards Now still
    /// shows: once every live card is dismissed, polling stops. The
    /// refresher also ends on its own once nothing is live.
    private func updateLiveRefresh() {
        let hasLive = uiState.feed.sections.contains { $0.allCards.contains { Self.isLive($0.card) } }
        if isVisible, hasLive {
            guard !liveRefresher.isRunning else { return }
            liveRefresher.start { [weak self] in
                await self?.load()
            }
        } else if !hasLive, liveRefresher.isRunning {
            liveRefresher.stop()
        }
    }

    static func isLive(_ card: TodayCard) -> Bool {
        switch card.content {
        case .pipelineRun(let item):     return item.run.isLive
        case .delivery(let delivery):    return delivery.state.isInProgress
        case .testFlightBuild(let build): return build.state == .processing
        default:                         return false
        }
    }

    func refresh() async {
        uiState.isRefreshing = true
        await sync.syncAll(mode: .full, trigger: .manual, screen: .today).value
        await load()
        await refreshServiceSnapshots()
        await refreshPinnedFirebaseProjects()
        uiState.isRefreshing = false
        let failed = sync.syncState.lastError != nil || !uiState.feed.failedAccounts.isEmpty
        analytics.track(.action(.refresh, on: .today, result: failed ? .failure : .success))
    }

    func retry() {
        // Nothing reacts to taps in edit mode.
        guard !uiState.isEditing else { return }
        sync.syncAll(mode: .full, trigger: .manual, screen: .today)
    }

    @discardableResult
    func signIn(_ account: TodayAccountState) -> TodayDestination {
        // Nothing reacts to taps in edit mode.
        guard !uiState.isEditing else { return .none }
        return .reconnectAccount(accountId: account.id)
    }

    // MARK: Interaction

    @discardableResult
    func open(_ card: TodayFeedCard) -> TodayDestination {
        guard !uiState.isEditing else { return .none }
        analytics.track(.action(.todayCardOpened, on: .today, parameters: [
            AnalyticsParameterKey.kind: .string(card.card.content.analyticsKind),
            AnalyticsParameterKey.section: .string(card.card.section.analyticsValue),
            AnalyticsParameterKey.provider: .string(card.card.source.provider.rawValue)
        ]))
        analytics.track(NowWidgetTap.event(widget: NowWidgetKind(section: card.card.section), element: NowWidgetElement(card: card.card),
                                           destination: card.card.destination, on: .today))
        readState.markSeen(card.id)
        let seenId = card.id
        pendingReadStateWrite = readStateQueue.update(readStateStore) { $0.markSeen(seenId) }
        rebuild { $0.readState = readState }
        return card.card.destination
    }

    @discardableResult
    func open(_ row: NowWidgetRow, in kind: NowWidgetKind) -> TodayDestination {
        guard !uiState.isEditing else { return .none }
        analytics.track(NowWidgetTap.event(widget: kind, element: .row, destination: row.destination, on: .today))
        return row.destination
    }

    @discardableResult
    func seeAll(_ kind: NowWidgetKind) -> TodayDestination {
        guard !uiState.isEditing else { return .none }
        let total = kind.section.map { uiState.feed.section($0)?.total ?? 0 } ?? uiState.widgetData.rows(of: kind).count
        analytics.track(.action(.nowWidgetSeeAll, on: .today, parameters: [
            AnalyticsParameterKey.kind: .string(kind.analyticsValue),
            AnalyticsParameterKey.total: .string(NowWidgetTotalBucket(total: total).rawValue)
        ]))
        let destination: TodayDestination
        switch kind {
        case .reviews: destination = .allReviews
        default:       destination = .nowWidgetList(kind, newSince: readState.lastOpenedAt)
        }
        analytics.track(NowWidgetTap.event(widget: kind, element: .seeAll, destination: destination, on: .today))
        return destination
    }

    @discardableResult
    func openHeader(_ widget: NowFeedWidget) -> TodayDestination {
        guard let destination = widget.body.mainDestination else { return openHeader(widget.kind) }
        guard !uiState.isEditing else { return .none }
        analytics.track(NowWidgetTap.event(widget: widget.kind, element: .header, destination: destination, on: .today))
        return destination
    }

    @discardableResult
    func openSummary(_ widget: NowFeedWidget, element: NowWidgetElement) -> TodayDestination {
        guard !uiState.isEditing, let destination = widget.body.mainDestination else { return .none }
        analytics.track(NowWidgetTap.event(widget: widget.kind, element: element, destination: destination, on: .today))
        return destination
    }

    func refreshPinnedFirebaseProjects() async {
        let projects = uiState.widgetData.firebaseProjects
        let pinned: [HomeWidgetFirebaseTarget] = uiState.layout.widgets.compactMap { widget in
            guard case .firebaseProject(let accountId, let projectId)? = widget.target else { return nil }
            return projects.first { $0.target.accountId == accountId && $0.target.projectId == projectId }?.target
                ?? HomeWidgetFirebaseTarget(accountId: accountId, projectId: projectId, displayName: projectId)
        }
        guard !pinned.isEmpty else { return }
        let refresher = firebaseRefresherInstance ?? firebaseRefresher()
        firebaseRefresherInstance = refresher
        await refresher.refresh(pinned: pinned)
        await load()
    }

    @discardableResult
    func openHeader(_ kind: NowWidgetKind) -> TodayDestination {
        guard !uiState.isEditing else { return .none }
        let destination = NowWidgetTap.headerDestination(kind, newSince: readState.lastOpenedAt)
        analytics.track(NowWidgetTap.event(widget: kind, element: .header, destination: destination, on: .today))
        return destination
    }

    func dismiss(_ card: TodayFeedCard, method: NowDismissMethod) {
        guard !uiState.isEditing, card.card.isDismissible, !readState.isDismissed(card.id) else { return }
        analytics.track(NowCardDismissal.event(card.card, method: method, on: .today))
        readState.dismiss(card.id)
        saveDismissal(card.id, dismissed: true)
        rebuild { $0.readState = readState }
        uiState.undo = NowDismissUndo(cardId: card.id)
        updateLiveRefresh()
    }

    func undoDismiss() {
        guard let undo = uiState.undo else { return }
        uiState.undo = nil
        readState.undismiss(undo.cardId)
        saveDismissal(undo.cardId, dismissed: false)
        rebuild { $0.readState = readState }
        updateLiveRefresh()
    }

    func expireUndo(_ undo: NowDismissUndo) {
        guard uiState.undo == undo else { return }
        uiState.undo = nil
    }

    private func saveDismissal(_ cardId: String, dismissed: Bool) {
        pendingReadStateWrite = NowCardDismissal.save(cardId, dismissed: dismissed, store: readStateStore, queue: readStateQueue)
    }

    @discardableResult
    func openAllApps() -> TodayDestination {
        guard !uiState.isEditing else { return .none }
        analytics.track(.action(.nowAllAppsOpened, on: .today))
        return .accountsList
    }

    // MARK: Layout

    @discardableResult
    func addWidget(_ kind: NowWidgetKind, target: NowWidgetTarget? = nil) -> Bool {
        guard kind.isAvailable else { return false }
        return changeLayout { $0.add(kind, target: target) }
    }

    @discardableResult
    func removeWidget(id: UUID) -> Bool {
        changeLayout { $0.remove(id: id) }
    }

    @discardableResult
    func moveWidget(id: UUID, to index: Int) -> Bool {
        let widgets = uiState.layout.widgets
        guard let from = widgets.firstIndex(where: { $0.id == id }) else { return false }
        guard changeLayout({ $0.move(id: id, to: index) }),
              let to = uiState.layout.widgets.firstIndex(where: { $0.id == id }) else { return false }
        analytics.track(.action(.nowWidgetMoved, on: .today, parameters: [
            AnalyticsParameterKey.kind: .string(widgets[from].kind.analyticsValue),
            AnalyticsParameterKey.fromIndex: .int(from),
            AnalyticsParameterKey.toIndex: .int(to)
        ]))
        return true
    }

    @discardableResult
    func moveWidget(id: UUID, onto targetId: UUID) -> Bool {
        guard id != targetId, let target = uiState.layout.widgets.firstIndex(where: { $0.id == targetId }) else { return false }
        return moveWidget(id: id, to: target)
    }

    /// Moves past the neighbour *on screen* (`uiState.widgets`), not the
    /// next slot of the layout: a hidden widget is never the one passed.
    @discardableResult
    func moveWidget(id: UUID, by offset: Int) -> Bool {
        let shown = uiState.widgets
        guard let from = shown.firstIndex(where: { $0.id == id }) else { return false }
        let to = from + offset
        guard shown.indices.contains(to) else { return false }
        return moveWidget(id: id, onto: shown[to].id)
    }

    // MARK: Edit mode

    func enterEditMode(source: NowEditModeSource) {
        guard !uiState.isEditing, uiState.canEditLayout else { return }
        editChanges = 0
        uiState.mode = .editing
        analytics.track(.action(.nowEditModeEntered, on: .today, parameters: [
            AnalyticsParameterKey.source: .string(source.rawValue)
        ]))
    }

    func exitEditMode() {
        guard uiState.isEditing else { return }
        uiState.mode = .browsing
        uiState.pendingRemoval = nil
        analytics.track(.action(.nowEditModeExited, on: .today, parameters: [
            AnalyticsParameterKey.changes: .int(editChanges)
        ]))
        editChanges = 0
    }

    func askToRemoveWidget(id: UUID) {
        guard let widget = uiState.layout.widgets.first(where: { $0.id == id }) else { return }
        uiState.pendingRemoval = NowWidgetRemoval(id: widget.id, kind: widget.kind, source: .editMode)
    }

    func confirmRemoval(_ removal: NowWidgetRemoval) {
        if uiState.pendingRemoval?.id == removal.id { uiState.pendingRemoval = nil }
        guard removeWidget(id: removal.id) else { return }
        analytics.track(removal.removedEvent(on: .today))
    }

    func cancelRemoval(_ removal: NowWidgetRemoval) {
        if uiState.pendingRemoval?.id == removal.id { uiState.pendingRemoval = nil }
        analytics.track(removal.cancelledEvent(on: .today))
    }

    func clearPendingRemoval() {
        uiState.pendingRemoval = nil
    }

    /// Applies a change and, when something changed, saves it right away
    /// (and counts it while edit mode is on). Nothing changes before the
    /// stored layout was read. Saves run one after the other, so the last
    /// change is the one stored.
    private func changeLayout(_ change: (inout NowWidgetLayout) -> Bool) -> Bool {
        guard uiState.canEditLayout else { return false }
        var layout = uiState.layout
        guard change(&layout) else { return false }
        if uiState.isEditing { editChanges += 1 }
        uiState.layout = layout
        let previous = pendingLayoutSave
        let store = layoutStore
        pendingLayoutSave = Task {
            await previous?.value
            await store.save(layout)
        }
        return true
    }

    // MARK: NowWidgetLayoutEditing

    var widgetLayout: NowWidgetLayout { uiState.layout }
    var canEditLayout: Bool { uiState.canEditLayout }

    func galleryOpened() async {
        isGalleryOpen = true
        await load()
    }

    func galleryClosed() {
        isGalleryOpen = false
    }
    var widgetFeed: TodayFeed { uiState.feed }
    var widgetData: NowWidgetData { uiState.widgetData }

    /// Builds the feed off the main actor (sorting and deduplicating every
    /// card of many accounts).
    nonisolated private static func buildFeed(_ input: TodayFeedBuilder.Input) async -> TodayFeed {
        TodayFeedBuilder.build(input)
    }

    private func rebuild(_ change: (inout TodayFeedBuilder.Input) -> Void) {
        guard var input = lastInput else { return }
        change(&input)
        lastInput = input
        uiState.feed = TodayFeedBuilder.build(input)
    }
}
