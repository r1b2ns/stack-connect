import SwiftUI

// MARK: - Factory

@MainActor
struct CodeFeedViewFactory {
    /// The Feed of a GitHub, GitLab or Azure DevOps account.
    static func build(account: AccountModel) -> some View {
        CodeFeedEntry(account: account)
    }
}

// MARK: - Entry

private struct CodeFeedEntry: View {
    @StateObject private var viewModel: CodeFeedViewModel

    init(account: AccountModel) {
        _viewModel = StateObject(wrappedValue: CodeFeedViewModel(account: account))
    }

    var body: some View {
        CodeFeedView(viewModel: viewModel)
    }
}

// MARK: - Navigator

/// The Feed's taps: routes on the first tab's `HomeCoordinator`, web pages
/// with the environment's `openURL`.
struct CodeFeedNavigator: CodeFeedNavigating {
    let coordinator: HomeCoordinator
    let openURL: OpenURLAction

    func show(_ route: HomeRoute) {
        coordinator.push(route)
    }

    func openWeb(_ url: URL) {
        openURL(url)
    }
}

// MARK: - View

/// The Feed (plan `code-repositories-and-feed.md`, phase 6, Feed board):
/// Activity | Notifications (GitLab To-Do; Azure DevOps only Pending, no
/// segments), the chips, the Activity by day or the inbox threads, "Read
/// All" in the toolbar, swipe to mark read / mute (GitHub). A row opens what
/// the plan's tap map says.
struct CodeFeedView<ViewModel: CodeFeedViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: HomeCoordinator
    @Environment(\.openURL) private var openURL

    private var state: CodeFeedUiState { viewModel.uiState }
    private var host: CodeHostKind { state.host }

    private var navigator: CodeFeedNavigator {
        CodeFeedNavigator(coordinator: coordinator, openURL: openURL)
    }

    private var errorReportContext: ErrorReportContext {
        ErrorReportContext(screen: CodeFeedCopy.title, account: state.account, appName: nil)
    }

    var body: some View {
        List {
            buildTabsSection()
            buildChipsSection()
            switch state.tab {
            case .activity:
                buildActivity()
            case .inbox:
                buildInbox()
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(CodeFeedCopy.title)
        .toolbar { buildToolbar() }
        .refreshable { await viewModel.refresh() }
        .task { await viewModel.load() }
        .trackScreen(.codeFeed)
        .toast(message: $viewModel.uiState.toast)
        .codeReadOnlyTokenFlow(
            state.readOnlyFlow, host: host, purpose: .inbox, account: state.account,
            onCloseSheet: { viewModel.closeReadOnlySheet(updateToken: $0) },
            onSheetDismiss: { viewModel.readOnlySheetDidDismiss() },
            onTokenUpdateFinished: { Task { await viewModel.tokenUpdateDidFinish() } }
        )
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if state.tab == .inbox, host.inboxHasReadState, !state.isInboxUnavailable {
                Button(CodeFeedCopy.readAll(host)) {
                    Task { await viewModel.markAllRead() }
                }
                .disabled(!state.canReadAll)
                .accessibilityIdentifier("codeFeed.readAll")
            }
        }
    }

    // MARK: - Tabs and chips

    @ViewBuilder
    private func buildTabsSection() -> some View {
        if state.showsActivity {
            Section {
                Picker(selection: Binding(get: { state.tab }, set: { viewModel.selectTab($0) })) {
                    Text(CodeFeedCopy.activityTab).tag(CodeFeedTab.activity)
                    Text(CodeFeedCopy.inboxTab(host, unread: state.inboxBadgeCount)).tag(CodeFeedTab.inbox)
                } label: {
                    EmptyView()
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                .accessibilityIdentifier("codeFeed.tabs")
            }
        }
    }

    @ViewBuilder
    private func buildChipsSection() -> some View {
        switch state.tab {
        case .activity:
            Section {
                StackFilterChips(
                    items: state.activityFilters,
                    selection: state.activityFilter,
                    title: { CodeFeedCopy.activityFilter($0, host: host) },
                    onSelect: { viewModel.selectActivityFilter($0) },
                    identifier: { "codeFeed.filter.\($0.rawValue)" }
                )
            }
        case .inbox:
            if !state.isInboxUnavailable {
                Section {
                    StackFilterChips(
                        items: state.inboxChips,
                        selection: state.inboxChip,
                        title: { CodeFeedCopy.inboxFilter($0, host: host) },
                        onSelect: { chip in Task { await viewModel.selectInboxChip(chip) } },
                        identifier: { "codeFeed.inboxFilter.\($0.rawValue)" }
                    )
                }
            }
        }
    }

    // MARK: - Activity

    @ViewBuilder
    private func buildActivity() -> some View {
        if let error = state.activityError, state.events.isEmpty {
            StackInlineErrorSection(message: error, reportContext: errorReportContext)
        } else if !state.hasLoadedActivity {
            buildLoadingSection()
        } else if state.hasNoActivityProjects {
            Section {
                Text(CodeFeedCopy.gitLabNoProjects)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("codeFeed.activity.noProjects")
            } footer: {
                Text(CodeFeedCopy.activityFooter(host))
            }
        } else if state.days.isEmpty {
            Section {
                Text(CodeFeedCopy.noActivity)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("codeFeed.activity.empty")
            } footer: {
                Text(CodeFeedCopy.activityFooter(host))
            }
        } else {
            let days = state.days
            ForEach(days, id: \.start) { day in
                Section {
                    ForEach(day.events) { event in
                        buildEventRow(event)
                    }
                } header: {
                    Text(StackDayTitle.title(day.start))
                } footer: {
                    if day.start == days.last?.start {
                        Text(CodeFeedCopy.activityFooter(host))
                    }
                }
            }
        }
    }

    private func buildEventRow(_ event: CodeFeedEvent) -> some View {
        Button {
            Task { await viewModel.open(event, navigator: navigator) }
        } label: {
            CodeFeedEventRow(event: event, host: host, isOpening: state.openingId == event.id)
        }
        .foregroundStyle(.primary)
        .accessibilityIdentifier("codeFeed.event.\(event.id)")
    }

    // MARK: - Inbox

    @ViewBuilder
    private func buildInbox() -> some View {
        if state.isInboxUnavailable {
            buildUnavailableSection()
        } else if let error = state.inboxError, state.inboxItems.isEmpty {
            StackInlineErrorSection(message: error, reportContext: errorReportContext)
        } else if !state.hasLoadedInbox {
            buildLoadingSection()
        } else {
            let items = state.shownInbox
            Section {
                if items.isEmpty {
                    Text(CodeFeedCopy.allCaughtUp)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("codeFeed.inbox.empty")
                }
                ForEach(items) { item in
                    buildInboxRow(item)
                }
            } header: {
                Text(CodeFeedCopy.inboxHeader(host, chip: state.inboxChip, unread: state.unreadCount ?? 0, shown: items.count))
                    .accessibilityIdentifier("codeFeed.inbox.header")
            } footer: {
                Text(CodeFeedCopy.inboxFooter(host))
            }
        }
    }

    private func buildInboxRow(_ item: CodeInboxItem) -> some View {
        Button {
            Task { await viewModel.open(item, navigator: navigator) }
        } label: {
            CodeInboxRow(item: item, host: host, isOpening: state.openingId == item.id)
        }
        .foregroundStyle(.primary)
        .accessibilityIdentifier("codeFeed.inbox.\(item.id)")
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if item.isUnread, item.canMarkRead, host.inboxHasReadState {
                Button {
                    Task { await viewModel.markRead(item) }
                } label: {
                    Label(CodeFeedCopy.markRead(host), systemImage: host == .gitlab ? "checkmark" : "envelope.open")
                }
                .tint(.blue)
                .accessibilityIdentifier("codeFeed.markRead")
            }
            if host.supportsInboxMute {
                Button {
                    Task { await viewModel.mute(item) }
                } label: {
                    Label(CodeFeedCopy.mute, systemImage: "bell.slash")
                }
                .tint(.gray)
                .accessibilityIdentifier("codeFeed.mute")
            }
        }
    }

    /// GitHub with a fine-grained token (Feed board): notifications need a
    /// classic token.
    private func buildUnavailableSection() -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(CodeFeedCopy.notificationsUnavailableTitle)
                    .font(.subheadline.weight(.semibold))
                Text(CodeFeedCopy.notificationsUnavailableMessage)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("codeFeed.unavailable")
            Button(CodeCIActionsCopy.updateToken) {
                viewModel.updateToken()
            }
            .accessibilityIdentifier("codeFeed.updateToken")
        }
        .listRowBackground(Color.orange.opacity(0.12))
    }

    private func buildLoadingSection() -> some View {
        Section {
            ProgressView()
                .frame(maxWidth: .infinity)
        }
    }
}
