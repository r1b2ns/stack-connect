import SwiftUI

// MARK: - Factory

@MainActor
struct TodayViewFactory {

    /// The first tab's root: Today in its own
    /// `NavigationStack`, driven by the tab's `HomeCoordinator`.
    static func build<HomeVM: HomeViewModelProtocol>(homeViewModel: HomeVM, coordinator: HomeCoordinator) -> some View {
        TodayEntry(homeViewModel: homeViewModel, embedsNavigationStack: true)
            .pushSubscriptionGate(coordinator)
            .environmentObject(coordinator)
    }

    /// The split view's Dashboard: Today as the
    /// root of the detail column's stack (which brings the coordinator).
    static func buildDetailRoot<HomeVM: HomeViewModelProtocol>(homeViewModel: HomeVM) -> some View {
        TodayEntry(homeViewModel: homeViewModel, embedsNavigationStack: false)
    }
}

// MARK: - Entry

/// Owns the Today view model. The Home view model (banners, sync, the
/// account wizard and "All apps and accounts") is the app's, shared.
private struct TodayEntry<HomeVM: HomeViewModelProtocol>: View {

    @StateObject private var viewModel = TodayViewModel()
    let homeViewModel: HomeVM
    let embedsNavigationStack: Bool

    var body: some View {
        TodayView(viewModel: viewModel, homeViewModel: homeViewModel, embedsNavigationStack: embedsNavigationStack)
    }
}

// MARK: - View

/// Now (plan `now-tab.md`, formerly Today): the date and a summary, "All
/// apps and accounts" (the Accounts list), banners, then Live, Needs
/// attention, Numbers, Activity and New reviews, built from stored data.
struct TodayView<ViewModel: TodayViewModelProtocol, HomeVM: HomeViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @ObservedObject var homeViewModel: HomeVM
    let embedsNavigationStack: Bool
    @EnvironmentObject private var coordinator: HomeCoordinator
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    /// Today's root is on screen (not covered by a pushed screen or another
    /// tab): live runs are polled only then.
    @State private var isOnScreen = false
    /// Today appeared once already: later appearances (back from a pushed
    /// screen, another tab) only re-read what was opened meanwhile.
    @State private var hasAppeared = false
    /// Edit mode: the widget being dragged and the one it hovers (the
    /// insertion marker).
    @State private var draggedWidgetId: UUID?
    @State private var dropTargetId: UUID?
    /// "Connect …" in the Widgets gallery: the account wizard opens once the
    /// gallery is gone.
    @State private var pendingConnect: AccountWizardEntry?

    private var isRegularWidth: Bool { horizontalSizeClass == .regular }
    private var isEditing: Bool { viewModel.uiState.isEditing }
    /// Dismiss (context menu) on Live and Needs attention; off in edit mode.
    private var isSwipeEnabled: Bool { !isEditing }
    /// A long press enters edit mode once Now shows the user's widgets and
    /// their stored layout was read.
    private var canEnterEditMode: Bool {
        !isEditing && viewModel.uiState.hasLoaded && viewModel.uiState.canEditLayout
            && !viewModel.uiState.feed.showsNoAccountsCard
    }

    var body: some View {
        // The alert sits above the stack, so a pushed full list shows it too.
        if embedsNavigationStack {
            NavigationStack(path: $coordinator.path) {
                buildScreen()
                    .homeNavigationDestinations()
            }
            .environment(\.homeViewModel, homeViewModel)
            .todayMissingAccountAlert(coordinator)
        } else {
            buildScreen()
                .todayMissingAccountAlert(coordinator)
        }
    }

    // MARK: - Screen

    private func buildScreen() -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if isEditing {
                    NowEditHint()
                } else {
                    buildHeader()
                        .simultaneousGesture(editModeLongPress, including: canEnterEditMode ? .all : .subviews)
                    if viewModel.uiState.hasLoaded {
                        TodayAllAppsRow { navigate(viewModel.openAllApps()) }
                    }
                    buildBanners()
                }
                buildContent()
            }
            .padding(.horizontal, isRegularWidth ? 24 : 16)
            .padding(.bottom, 24)
            // Very wide windows: the columns stay readable, centered.
            .frame(maxWidth: isRegularWidth ? 1180 : .infinity)
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemGroupedBackground))
        // The long press has no VoiceOver equivalent: an "Edit Widgets"
        // action on the screen.
        .accessibilityActions {
            if canEnterEditMode {
                Button(NowEditCopy.editWidgets) {
                    withAnimation(.snappy) { viewModel.enterEditMode(source: .voiceOver) }
                }
            }
        }
        .onChange(of: isEditing) { _, editing in
            // A drag cut short by leaving edit mode leaves no marker behind.
            if !editing { clearDrag() }
        }
        .navigationTitle(isEditing ? NowEditCopy.title : TodayCopy.title)
        .navigationBarTitleDisplayMode(isEditing ? .inline : .automatic)
        .toolbar(isEditing ? .hidden : .automatic, for: .tabBar)
        .trackScreen(.today)
        .toolbar { buildToolbar() }
        .sensoryFeedback(.impact(weight: .medium), trigger: isEditing) { wasEditing, editing in
            !wasEditing && editing
        }
        .nowWidgetRemovalAlert(viewModel.uiState.pendingRemoval) { removal in
            withAnimation(.snappy) { viewModel.confirmRemoval(removal) }
        } onCancel: { removal in
            viewModel.cancelRemoval(removal)
        } onClose: {
            viewModel.clearPendingRemoval()
        }
        .sheet(item: $coordinator.nowWidgetsRequest, onDismiss: {
            guard let entry = pendingConnect else { return }
            pendingConnect = nil
            coordinator.presentAddAccount(entry)
        }) { request in
            NowWidgetsViewFactory.build(
                request: request, editor: viewModel,
                onClose: { coordinator.dismissNowWidgets() },
                onConnect: { entry in
                    pendingConnect = entry
                    coordinator.dismissNowWidgets()
                },
                // Not from edit mode's + (already editing).
                onEditWidgets: (request.source == .editMode || !canEnterEditMode) ? nil : {
                    coordinator.dismissNowWidgets()
                    withAnimation(.snappy) { viewModel.enterEditMode(source: .gallery) }
                }
            )
        }
        .refreshable { await viewModel.refresh() }
        .onAppear {
            isOnScreen = true
            viewModel.setVisible(scenePhase == .active)
            if hasAppeared {
                Task { await viewModel.reappeared() }
            } else {
                hasAppeared = true
                // Not a `.task`: pushing a screen must not cancel the first
                // load, and coming back must not count as a new opening.
                Task {
                    homeViewModel.triggerSync()
                    await viewModel.appeared()
                    // Banners, alerts and the Firebase numbers (throttled),
                    // then the feed again with whatever that refreshed.
                    await homeViewModel.loadDashboard()
                    await viewModel.load()
                    // The projects Now's Growth widgets pin (the Home's
                    // refresh above only covers the Home's own).
                    await viewModel.refreshPinnedFirebaseProjects()
                }
            }
        }
        .onDisappear {
            isOnScreen = false
            viewModel.setVisible(false)
        }
        .onChange(of: scenePhase) { _, phase in
            viewModel.setVisible(isOnScreen && phase == .active)
        }
        .environment(\.nowEnterEditMode, canEnterEditMode ? { source in
            withAnimation(.snappy) { viewModel.enterEditMode(source: source) }
        } : nil)
        .nowUndoToast(viewModel.uiState.undo) {
            viewModel.undoDismiss()
        } onExpire: { undo in
            viewModel.expireUndo(undo)
        }
        .homePresentations(viewModel: homeViewModel)
        .homeAddAccountPresentation(coordinator: coordinator)
    }

    // MARK: - Header

    private func buildHeader() -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(viewModel.uiState.date.formatted(.dateTime.weekday(.wide).month(.wide).day().locale(.app)).uppercased())
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("today.date")
            if viewModel.uiState.hasLoaded, !viewModel.uiState.feed.showsNoAccountsCard {
                Text(TodayCopy.summary(viewModel.uiState.feed.summary))
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("today.summary")
            }
            if let freshness = viewModel.uiState.feed.freshness {
                Label(TodayCopy.freshness(freshness), systemImage: "wifi.slash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("today.freshness")
            }
        }
        .padding(.horizontal, 4)
    }

    @ViewBuilder
    private func buildBanners() -> some View {
        HomeBanners(viewModel: homeViewModel) {
            coordinator.navigateToTipJar()
        }
    }

    // MARK: - Content

    @ViewBuilder
    private func buildContent() -> some View {
        let feed = viewModel.uiState.feed
        if feed.showsNoAccountsCard {
            TodayNoAccountsCard { coordinator.presentAddAccount() }
                .disabled(isEditing)
        } else if viewModel.uiState.hasLoaded {
            ForEach(feed.signInAccounts) { account in
                TodaySignInAccountRow(account: account) { navigate(viewModel.signIn(account)) }
                    .disabled(isEditing)
            }
            ForEach(feed.failedAccounts) { account in
                // Nothing reacts to taps in edit mode.
                TodayFailedAccountRow(account: account) { viewModel.retry() }
                    .disabled(isEditing)
            }
            ForEach(feed.loadingAccounts) { account in
                TodaySkeletonCard(account: account)
            }
            buildWidgets(TodayLayout.columns(viewModel.uiState.widgets, isRegularWidth: isRegularWidth))
            if viewModel.uiState.showsEmptyLayout {
                NowEmptyLayoutCard { coordinator.presentNowWidgets(source: .emptyState) }
            } else if viewModel.uiState.isQuiet {
                TodayQuietCard()
            }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
        }
    }

    /// One column, or two side by side in regular width. Each column is its
    /// own accessibility container, so VoiceOver reads the leading column to
    /// its end before the trailing one (not row by row across both).
    @ViewBuilder
    private func buildWidgets(_ columns: TodayLayout.Columns<NowFeedWidget>) -> some View {
        if columns.isTwoColumns {
            HStack(alignment: .top, spacing: 20) {
                buildColumn(columns.leading, isTwoColumns: true)
                    .accessibilityIdentifier("today.column.leading")
                buildColumn(columns.trailing, isTwoColumns: true)
                    .accessibilityIdentifier("today.column.trailing")
            }
        } else {
            ForEach(columns.leading) { widget in
                buildWidget(widget, isTwoColumns: false)
            }
        }
    }

    private func buildColumn(_ widgets: [NowFeedWidget], isTwoColumns: Bool) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(widgets) { widget in
                buildWidget(widget, isTwoColumns: isTwoColumns)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
    }

    /// A long press enters edit mode (taps and scrolling still reach the
    /// content): on the header and on every widget, except on Live and Needs
    /// attention, whose cards show their context menu instead (with "Edit
    /// Widgets"); their header still enters edit mode (`NowWidgetView`).
    private var editModeLongPress: some Gesture {
        LongPressGesture(minimumDuration: 0.5).onEnded { _ in
            guard canEnterEditMode else { return }
            withAnimation(.snappy) { viewModel.enterEditMode(source: .longPress) }
        }
    }

    private func buildWidget(_ widget: NowFeedWidget, isTwoColumns: Bool) -> some View {
        let layoutWidgets = viewModel.uiState.layout.widgets
        let index = layoutWidgets.firstIndex { $0.id == widget.id } ?? 0
        // Move up / down follow the order on screen.
        let shown = viewModel.uiState.widgets
        let shownIndex = shown.firstIndex { $0.id == widget.id } ?? 0
        return NowBoardWidgetView(
            kind: widget.kind,
            content: widget.body,
            subtitle: widget.subtitle,
            isTwoColumns: isTwoColumns,
            isSwipeEnabled: isSwipeEnabled,
            accounts: viewModel.uiState.accountDirectory,
            onHeaderTap: { navigate(viewModel.openHeader(widget)) },
            onOpen: { open($0) },
            onOpenRow: { navigate(viewModel.open($0, in: widget.kind)) },
            onOpenSummary: { navigate(viewModel.openSummary(widget, element: $0)) },
            onDismiss: { viewModel.dismiss($0, method: $1) },
            onSeeAll: { navigate(viewModel.seeAll(widget.kind)) }
        )
        .simultaneousGesture(editModeLongPress, including: canEnterEditMode && !widget.kind.hasDismissibleCards ? .all : .subviews)
        .nowEditableWidget(
            kind: widget.kind, isEditing: isEditing, isAlternatePhase: index.isMultiple(of: 2) == false,
            onMoveUp: shownIndex > 0 ? { moveWidget(widget.id, by: -1) } : nil,
            onMoveDown: shownIndex < shown.count - 1 ? { moveWidget(widget.id, by: 1) } : nil,
            reorder: NowWidgetReorder(
                id: widget.id,
                marker: dropMarker(for: widget.id, at: index),
                onDragStart: { draggedWidgetId = widget.id },
                onDragEnd: { clearDrag() },
                onTargeted: { targeted in
                    if targeted {
                        dropTargetId = widget.id
                    } else if dropTargetId == widget.id {
                        dropTargetId = nil
                    }
                },
                onDrop: { dragged in
                    clearDrag()
                    var moved = false
                    withAnimation(.snappy) { moved = viewModel.moveWidget(id: dragged, onto: widget.id) }
                    return moved
                }
            )
        ) {
            viewModel.askToRemoveWidget(id: widget.id)
        }
    }

    private func clearDrag() {
        draggedWidgetId = nil
        dropTargetId = nil
    }

    /// The insertion bar on the hovered widget: the dragged widget takes its
    /// place, so the bar is below it when dragging down, above otherwise.
    private func dropMarker(for id: UUID, at index: Int) -> NowDropMarker? {
        guard isEditing, dropTargetId == id, draggedWidgetId != id else { return nil }
        let widgets = viewModel.uiState.layout.widgets
        if let dragged = draggedWidgetId, let from = widgets.firstIndex(where: { $0.id == dragged }), from < index {
            return .below
        }
        return .above
    }

    private func moveWidget(_ id: UUID, by offset: Int) {
        withAnimation(.snappy) { _ = viewModel.moveWidget(id: id, by: offset) }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        if isEditing {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    withAnimation(.snappy) { viewModel.exitEditMode() }
                } label: {
                    Text(NowEditCopy.done).fontWeight(.semibold)
                }
                .accessibilityIdentifier("now.edit.done")
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    coordinator.presentNowWidgets(source: .editMode)
                } label: {
                    Label(NowEditCopy.addWidget, systemImage: "plus")
                }
                .accessibilityIdentifier("now.edit.add")
            }
        } else {
            buildBrowsingToolbar()
        }
    }

    @ToolbarContentBuilder
    private func buildBrowsingToolbar() -> some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            // Tracked by the gallery (`now_widgets_opened`, source toolbar).
            Button {
                coordinator.presentNowWidgets(source: .toolbar)
            } label: {
                Label(NowWidgetsCopy.title, systemImage: "rectangle.stack")
            }
            // Until the stored layout was read, an edit could overwrite it.
            .disabled(!viewModel.uiState.canEditLayout)
            .accessibilityIdentifier("today.toolbar.widgets")
        }
        if viewModel.uiState.showsAddAccountButton {
            ToolbarItem(placement: .primaryAction) {
                StackTrackedButton(.addAccount, on: .today) {
                    coordinator.presentAddAccount(source: .now)
                } label: {
                    Label(String(localized: "Add Account"), systemImage: "plus")
                }
                .accessibilityIdentifier("today.toolbar.addAccount")
            }
        }
    }

    // MARK: - Actions

    private func open(_ item: TodayFeedCard) {
        navigate(viewModel.open(item))
    }

    /// Opens a destination; nothing for `.none` (edit mode: nothing
    /// navigates).
    private func navigate(_ destination: TodayDestination) {
        guard destination != .none else { return }
        coordinator.open(destination)
    }
}
