import SwiftUI

// MARK: - Factory

@MainActor
struct TodayViewFactory {

    /// The first tab's root while flag `today` is ON: Today in its own
    /// `NavigationStack`, driven by the tab's `HomeCoordinator`.
    static func build<HomeVM: HomeViewModelProtocol>(homeViewModel: HomeVM, coordinator: HomeCoordinator) -> some View {
        TodayEntry(homeViewModel: homeViewModel, embedsNavigationStack: true)
            .pushSubscriptionGate(coordinator)
            .environmentObject(coordinator)
    }

    /// The split view's Dashboard while flag `today` is ON: Today as the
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

/// Today (plan `today.md` §8, prototype board 1): banners, the date and a
/// summary, then Live, Needs attention, Numbers, Activity and New reviews,
/// built from stored data, and "All apps and accounts" at the end.
struct TodayView<ViewModel: TodayViewModelProtocol, HomeVM: HomeViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @ObservedObject var homeViewModel: HomeVM
    let embedsNavigationStack: Bool
    @EnvironmentObject private var coordinator: HomeCoordinator
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Today's root is on screen (not covered by a pushed screen or another
    /// tab): live runs are polled only then.
    @State private var isOnScreen = false
    /// Today appeared once already: later appearances (back from a pushed
    /// screen, another tab) only re-read what was opened meanwhile.
    @State private var hasAppeared = false

    private var isRegularWidth: Bool { horizontalSizeClass == .regular }

    var body: some View {
        if embedsNavigationStack {
            NavigationStack(path: $coordinator.path) {
                buildScreen()
                    .homeNavigationDestinations()
            }
            .environment(\.homeViewModel, homeViewModel)
        } else {
            buildScreen()
        }
    }

    // MARK: - Screen

    private func buildScreen() -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                buildHeader()
                buildBanners()
                buildContent()
                if viewModel.uiState.hasLoaded {
                    TodayAllAppsRow { coordinator.navigateToAllAppsAndAccounts() }
                }
            }
            .padding(.horizontal, isRegularWidth ? 24 : 16)
            .padding(.bottom, 24)
            // Very wide windows: the columns stay readable, centered.
            .frame(maxWidth: isRegularWidth ? 1180 : .infinity)
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(TodayCopy.title)
        .trackScreen(.today)
        .toolbar { buildToolbar() }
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
        HomeReconnectingTip(appleIds: homeViewModel.uiState.reconnectingAppleIds)
        HomeSyncBanner(syncState: homeViewModel.uiState.syncState)
        HomeSignInAgainBanner(viewModel: homeViewModel)
        HomeAgreementsBanners(viewModel: homeViewModel)
        HomeTipCard(viewModel: homeViewModel) {
            coordinator.navigateToTipJar()
        }
    }

    // MARK: - Content

    @ViewBuilder
    private func buildContent() -> some View {
        let feed = viewModel.uiState.feed
        if feed.showsNoAccountsCard {
            TodayNoAccountsCard { coordinator.presentAddAccount() }
        } else if viewModel.uiState.hasLoaded {
            ForEach(feed.failedAccounts) { account in
                TodayFailedAccountRow(account: account) { viewModel.retry() }
            }
            ForEach(feed.loadingAccounts) { account in
                TodaySkeletonCard(account: account)
            }
            buildSections(TodayLayout.columns(feed.sections, isRegularWidth: isRegularWidth))
            if feed.isQuiet {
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
    private func buildSections(_ columns: TodayLayout.Columns) -> some View {
        if columns.isTwoColumns {
            HStack(alignment: .top, spacing: 20) {
                buildColumn(columns.leading, columns: columns)
                    .accessibilityIdentifier("today.column.leading")
                buildColumn(columns.trailing, columns: columns)
                    .accessibilityIdentifier("today.column.trailing")
            }
        } else {
            ForEach(columns.leading) { section in
                buildSection(section, columns: columns)
            }
        }
    }

    private func buildColumn(_ sections: [TodayFeedSection], columns: TodayLayout.Columns) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(sections) { section in
                buildSection(section, columns: columns)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
    }

    private func buildSection(_ section: TodayFeedSection, columns: TodayLayout.Columns) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            TodaySectionHeader(
                section: section.section,
                onSeeAll: section.canSeeAll ? { coordinator.open(viewModel.seeAll(section.section)) } : nil
            )
            switch section.section {
            case .numbers:
                buildMetrics(section.cards, columns: columns)
            case .reviews:
                buildReviewCarousel(section.cards, columns: columns)
            case .live, .attention, .activity:
                ForEach(section.cards) { item in
                    if case .delivery(let delivery) = item.card.content {
                        TodayDeliveryCardView(item: item, delivery: delivery) { open(item) }
                    } else if case .pipelineRun(let pipeline) = item.card.content, pipeline.run.isLive {
                        TodayRunCardView(item: item, pipeline: pipeline) { open(item) }
                    } else {
                        TodayEventCardView(item: item) { open(item) }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(section.section.identifier)
    }

    private func buildMetrics(_ cards: [TodayFeedCard], columns: TodayLayout.Columns) -> some View {
        let count = TodayLayout.metricColumnCount(isRegularWidth: isRegularWidth, isTwoColumns: columns.isTwoColumns,
                                                  isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: count), spacing: 12) {
            ForEach(cards) { item in
                if case .metric(let metric) = item.card.content {
                    TodayMetricTileView(metric: metric, action: item.card.destination == .none ? nil : { open(item) })
                }
            }
        }
    }

    private func buildReviewCarousel(_ cards: [TodayFeedCard], columns: TodayLayout.Columns) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(cards) { item in
                    if case .review(let review) = item.card.content {
                        TodayReviewCardView(item: item, review: review) { open(item) }
                    }
                }
            }
            .padding(.vertical, 2)
        }
        // Bleeds past the margins in one column; clipped to its own column
        // beside another one (it would scroll over the leading column).
        .scrollClipDisabled(!columns.isTwoColumns)
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            StackTrackedButton(.allAppsAndAccounts, on: .today) {
                coordinator.navigateToAllAppsAndAccounts()
            } label: {
                Label(TodayCopy.allAppsAndAccounts, systemImage: "square.grid.2x2")
            }
            .accessibilityIdentifier("today.toolbar.allApps")
        }
    }

    // MARK: - Actions

    private func open(_ item: TodayFeedCard) {
        coordinator.open(viewModel.open(item))
    }
}
