import SwiftUI

// MARK: - Factory

@MainActor
struct NowWidgetListViewFactory {
    static func build(kind: NowWidgetKind, newSince: Date?) -> some View {
        NowWidgetListEntry(content: .widget(kind), newSince: newSince)
    }

    /// The runs Numbers' Pipelines tile counts.
    static func buildPipelineRuns() -> some View {
        NowWidgetListEntry(content: .pipelineRuns, newSince: nil)
    }
}

// MARK: - Entry

private struct NowWidgetListEntry: View {
    @StateObject private var viewModel: NowWidgetListViewModel

    init(content: NowWidgetListContent, newSince: Date?) {
        _viewModel = StateObject(wrappedValue: NowWidgetListViewModel(kind: content.kind, newSince: newSince, content: content))
    }

    var body: some View {
        NowWidgetListView(viewModel: viewModel)
    }
}

// MARK: - View

/// A Now widget's full list (plan `now-tab.md` §4.1): the widget's name as a
/// large title, every item in Now's order with the same card views as on Now,
/// and an empty state with a way back.
struct NowWidgetListView<ViewModel: NowWidgetListViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var homeCoordinator: HomeCoordinator
    @Environment(\.dismiss) private var dismiss

    private var state: NowWidgetListUiState { viewModel.uiState }

    var body: some View {
        List {
            if state.hasLoaded {
                if !state.rows.isEmpty {
                    buildRowSections()
                } else {
                    buildItemSections()
                }
            }
        }
        .listStyle(.insetGrouped)
        // The cards draw as plain rows: the list's rows are their surface.
        .environment(\.nowCardsArePlain, true)
        .overlay {
            buildPlaceholder()
        }
        .navigationTitle(state.content.title)
        .navigationBarTitleDisplayMode(.large)
        .environment(\.analyticsScreen, .nowWidgetList)
        .onAppear { viewModel.appeared() }
        .task { await viewModel.load() }
        .refreshable { await viewModel.load() }
        .nowUndoToast(state.undo) {
            viewModel.undoDismiss()
        } onExpire: { undo in
            viewModel.expireUndo(undo)
        }
        .accessibilityIdentifier("nowWidgetList.\(state.content.analyticsValue)")
    }

    // MARK: - Content

    /// Loading, or the empty state with a way back.
    @ViewBuilder
    private func buildPlaceholder() -> some View {
        if !state.hasLoaded {
            ProgressView()
        } else if state.isEmpty {
            ScrollView {
                StackEmptyStateView(
                    systemImage: NowWidgetCopy.systemImage(state.kind),
                    title: NowWidgetListCopy.emptyTitle,
                    message: NowWidgetListCopy.emptyMessage(state.kind),
                    actionTitle: NowWidgetListCopy.backToNow,
                    identifier: "nowWidgetList.empty",
                    buttonIdentifier: "nowWidgetList.empty.back"
                ) {
                    dismiss()
                }
                .padding(.horizontal, 16)
                .padding(.top, 40)
            }
            .background(Color(.systemGroupedBackground))
        }
    }

    /// A Phase D list (Release radar…): one row per item, one section per
    /// account when they come from two accounts or more.
    private func buildRowSections() -> some View {
        ForEach(state.rowSections) { section in
            Section {
                ForEach(section.items) { row in
                    // The row brings its own padding.
                    NowWidgetRowView(row: row) { homeCoordinator.open(viewModel.open(row)) }
                        .listRowInsets(EdgeInsets())
                }
            } header: {
                buildHeader(section)
            }
        }
    }

    /// A Today section's items; Live and Needs attention swipe left to
    /// dismiss.
    private func buildItemSections() -> some View {
        ForEach(state.itemSections) { section in
            Section {
                ForEach(section.items) { item in
                    buildCard(item)
                        .nowDismissSwipeAction(isEnabled: item.card.section.isDismissible) { method in
                            viewModel.dismiss(item, method: method)
                        }
                }
            } header: {
                buildHeader(section)
            }
        }
    }

    /// An account's header, when the list mixes two accounts or more.
    @ViewBuilder
    private func buildHeader<Item>(_ section: NowAccountSection<Item>) -> some View {
        if let label = section.label, let accountId = section.accountId {
            NowAccountSectionHeader(kind: state.kind, accountId: accountId, label: label)
                .textCase(nil)
        }
    }

    @ViewBuilder
    private func buildCard(_ item: TodayFeedCard) -> some View {
        switch item.card.content {
        case .review(let review):
            TodayReviewCardView(item: item, review: review, fillsWidth: true) { open(item) }
        case .metric(let metric):
            TodayMetricTileView(metric: metric) { open(item) }
        default:
            TodayFeedCardView(item: item) { open(item) }
        }
    }

    // MARK: - Actions

    private func open(_ item: TodayFeedCard) {
        homeCoordinator.open(viewModel.open(item))
    }
}

// MARK: - Copy

enum NowWidgetListCopy {

    static var emptyTitle: String {
        String(localized: "now.widgetList.empty.title", defaultValue: "Nothing Here Right Now",
               comment: "Now, a widget's full list with no item: title of the empty state.")
    }

    static var backToNow: String {
        String(localized: "now.widgetList.empty.back", defaultValue: "Back to Now",
               comment: "Now, a widget's full list with no item: button that goes back to Now. \"Now\" is the product name of the tab, never translated.")
    }

    /// The widget's empty text.
    static func emptyMessage(_ kind: NowWidgetKind) -> String {
        switch kind {
        case .live:
            return String(localized: "now.widgetList.empty.live", defaultValue: "Nothing is live right now: no version in review, rollout or running pipeline.",
                          comment: "Now, Live full list with no item.")
        case .attention:
            return String(localized: "now.widgetList.empty.attention", defaultValue: "Nothing needs your attention right now.",
                          comment: "Now, Needs Attention full list with no item.")
        case .reviews:
            return String(localized: "now.widgetList.empty.reviews", defaultValue: "No new reviews.",
                          comment: "Now, New Reviews full list with no item.")
        case .releaseRadar:
            return String(localized: "now.widgetList.empty.releaseRadar",
                          defaultValue: "No version is waiting for review, in review, rejected, waiting to go out or rolling out.",
                          comment: "Now, Release Radar widget or full list with no version to show.")
        case .betaFeedback:
            return String(localized: "now.widgetList.empty.betaFeedback",
                          defaultValue: "No feedback from TestFlight testers in the last 30 days.",
                          comment: "Now, Beta Feedback widget or full list with no feedback to show.")
        case .realtime:
            return String(localized: "now.widgetList.empty.realtime",
                          defaultValue: "No numbers for this project yet. Open its Analytics dashboard once to load them.",
                          comment: "Now, Realtime widget whose Firebase project has no numbers yet.")
        case .stability:
            return String(localized: "now.widgetList.empty.stability",
                          defaultValue: "No crash numbers for this project yet. Open its Analytics dashboard once to load them.",
                          comment: "Now, Stability widget whose Firebase project has no crash-free numbers yet.")
        case .remoteConfig:
            return String(localized: "now.widgetList.empty.remoteConfig",
                          defaultValue: "No Remote Config template read for this project yet.",
                          comment: "Now, Remote Config widget whose Firebase project's template was not read yet.")
        case .ratings:
            return String(localized: "now.widgetList.empty.ratings",
                          defaultValue: "No reviews synced yet. They show once your store accounts have synced.",
                          comment: "Now, Ratings widget with no synced review to average.")
        case .expirations:
            return String(localized: "now.widgetList.empty.expirations",
                          defaultValue: "No certificate or provisioning profile expires in the next 30 days.",
                          comment: "Now, Expirations widget or full list with nothing expiring soon.")
        case .pullRequests:
            return String(localized: "now.widgetList.empty.pullRequests",
                          defaultValue: "No open pull or merge requests in your watched repositories.",
                          comment: "Now, Pull Requests widget or full list with no open pull request to show.")
        case .pipelinesHealth:
            return String(localized: "now.widgetList.empty.pipelinesHealth",
                          defaultValue: "No CI/CD runs in the last 24 hours in your watched repositories.",
                          comment: "Now, CI/CD Health widget or full list with no repository run to show.")
        case .projectSpotlight:
            return String(localized: "now.widgetList.empty.projectSpotlight",
                          defaultValue: "This project is gone. Remove the widget, or add it again for another project.",
                          comment: "Now, Project Spotlight widget whose project was deleted.")
        default:
            return TodayActivityCopy.empty
        }
    }
}
