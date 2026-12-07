import SwiftUI
import TipKit

// MARK: - Factory

@MainActor
struct StoreAppListViewFactory {
    /// - Parameter showsUsersTab: the "Apps | Users" switch (the store's own
    ///   users screen, where invites and edits live).
    static func build(account: AccountModel, showsUsersTab: Bool = true) -> some View {
        StoreAppListEntry(account: account, showsUsersTab: showsUsersTab)
    }
}

// MARK: - Entry

/// Owns the "Apps | Users" switch of a store account, like the per-store
/// app lists: Apps is the unified list, Users the store's own users screen.
private struct StoreAppListEntry: View {
    let account: AccountModel
    let showsUsersTab: Bool

    @StateObject private var viewModel: StoreAppListViewModel
    @StateObject private var reconnectCoordinator = AccountReconnectCoordinator()
    @EnvironmentObject private var homeCoordinator: HomeCoordinator
    @State private var selectedTab: AppListTab = .apps

    init(account: AccountModel, showsUsersTab: Bool) {
        self.account = account
        self.showsUsersTab = showsUsersTab
        _viewModel = StateObject(wrappedValue: StoreAppListViewModel(account: account))
    }

    private var availableTabs: [AppListTab] {
        AppListTab.allCases.filter { tab in
            switch tab {
            case .apps: return true
            case .usersAndAccess: return showsUsersTab && account.canView(.users)
            }
        }
    }

    var body: some View {
        Group {
            switch selectedTab {
            case .apps:
                StoreAppListView(viewModel: viewModel)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            StackTrackedButton(.accountSettings, on: .storeAppList) {
                                homeCoordinator.navigateToAccountManagement(account)
                            } label: {
                                Image(systemName: "gearshape")
                            }
                            .accessibilityLabel(String(localized: "Manage Account"))
                        }
                    }
            case .usersAndAccess:
                StoreUsersContent(account: account)
            }
        }
        .environmentObject(reconnectCoordinator)
        .accountReconnectWizard(reconnectCoordinator) { await viewModel.reconnectDidFinish() }
        .navigationTitle(account.name)
        .toolbar {
            if availableTabs.count > 1 {
                ToolbarItem(placement: .principal) {
                    Picker(String(localized: "Section"), selection: $selectedTab) {
                        ForEach(availableTabs, id: \.self) { tab in
                            Text(tab.displayName).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                }
            }
        }
    }
}

// MARK: - View

struct StoreAppListView<ViewModel: StoreAppListViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var homeCoordinator: HomeCoordinator
    @EnvironmentObject private var reconnectCoordinator: AccountReconnectCoordinator

    private let swipeActionsTip = AppListSwipeActionsTip()

    var body: some View {
        buildContent()
            .searchable(
                text: $viewModel.uiState.searchQuery,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: viewModel.uiState.provider == .googlePlay
                    ? String(localized: "Search by name or package")
                    : String(localized: "Search by name or bundle ID")
            )
            .stackSearchFieldBehavior()
            .trackSearch(query: viewModel.uiState.searchQuery, resultCount: viewModel.uiState.visibleApps.count, on: .storeAppList)
            .stackSearchShortcutFocus()
            .toolbar { buildBottomToolbar() }
            .sheet(isPresented: $viewModel.uiState.showAddApp) {
                AddGooglePlayAppSheet(
                    isAdding: viewModel.uiState.isAdding,
                    error: viewModel.uiState.addError,
                    footer: GooglePlayAppListUiState(account: viewModel.uiState.account).addAppFooter,
                    onAdd: { packageName in Task { await viewModel.addApp(packageName: packageName) } },
                    onCancel: { viewModel.uiState.showAddApp = false }
                )
            }
            .task { await viewModel.load() }
            .refreshable { await viewModel.refresh() }
            .toast(isPresented: $viewModel.uiState.showSyncToast, message: String(localized: "Syncing apps..."))
            .toast(message: $viewModel.uiState.toastMessage)
            .trackScreen(.storeAppList)
    }

    // MARK: - Content

    @ViewBuilder
    private func buildContent() -> some View {
        if viewModel.uiState.isLoading && viewModel.uiState.apps.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.uiState.visibleApps.isEmpty {
            buildEmptyState()
                .stackAccountStatusInset(viewModel.uiState.accountStatus, action: reconnectAction)
        } else {
            buildList()
        }
    }

    private var reconnectAction: StackAccountStatusAction? {
        let account = viewModel.uiState.account
        return StackAccountStatusAction(reconnect: viewModel.uiState.reconnectMethod, on: .storeAppList) {
            reconnectCoordinator.presentReconnect(account)
        }
    }

    @ViewBuilder
    private func buildEmptyState() -> some View {
        if !viewModel.uiState.searchQuery.isEmpty {
            ContentUnavailableView.search(text: viewModel.uiState.searchQuery)
        } else if let error = viewModel.uiState.error {
            ContentUnavailableView {
                Label(String(localized: "No Apps"), systemImage: "app.dashed")
            } description: {
                Text(error)
            } actions: {
                StackTrackedButton(String(localized: "Retry"), button: .tryAgain, on: .storeAppList) {
                    Task { await viewModel.refresh() }
                }
            }
        } else {
            ContentUnavailableView {
                Label(String(localized: "No Apps"), systemImage: "app.dashed")
            } description: {
                Text("No apps found for this account.")
            }
        }
    }

    private func buildList() -> some View {
        List {
            StackAccountStatusSection(status: viewModel.uiState.accountStatus, action: reconnectAction)

            if let error = viewModel.uiState.error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }

            if !ProcessInfo.processInfo.isiOSAppOnMac {
                TipView(swipeActionsTip)
                    .listRowBackground(Color(.secondarySystemGroupedBackground))
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
            }

            if !viewModel.uiState.favoriteApps.isEmpty {
                Section {
                    ForEach(viewModel.uiState.favoriteApps) { app in
                        buildAppButton(app)
                    }
                } header: {
                    Label(String(localized: "Favorites"), systemImage: "star.fill")
                }
            }

            Section {
                ForEach(viewModel.uiState.regularApps) { app in
                    buildAppButton(app)
                }
            } header: {
                if !viewModel.uiState.favoriteApps.isEmpty {
                    Text(String(localized: "All Apps"))
                }
            }
        }
    }

    private func buildAppButton(_ app: StoreApp) -> some View {
        StackTrackedButton(.app, on: .storeAppList) {
            homeCoordinator.push(.storeAppDetail(app: app, account: viewModel.uiState.account))
        } label: {
            buildAppRow(app)
        }
        .foregroundStyle(.primary)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            buildArchiveButton(app)
            buildFavoriteButton(app)
        }
        .contextMenu {
            buildFavoriteButton(app)
            buildArchiveButton(app)
            if viewModel.uiState.canRemove(app) {
                StackTrackedButton(.remove, on: .storeAppList, role: .destructive) {
                    Task { await viewModel.removeApp(app) }
                } label: {
                    Label(String(localized: "Remove"), systemImage: "trash")
                }
            }
        }
    }

    /// The row of the per-store lists: icon, name, one status line per
    /// platform / track (the identifier when no status is cached), then the
    /// favorite star.
    private func buildAppRow(_ app: StoreApp) -> some View {
        let summary = viewModel.uiState.summaries[app.id]
        return HStack(spacing: 12) {
            StackAppIcon(url: summary?.iconURL, size: 44, cornerRadius: 10) {
                StackIconTile(systemName: app.descriptor.iconName, color: app.descriptor.color, size: 44, font: .title3)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(app.name)
                    .font(.body)
                    .fontWeight(.medium)
                    .lineLimit(1)

                buildStatusLines(app, lines: summary?.lines ?? [])

                if viewModel.uiState.manuallyAddedIds.contains(app.id) {
                    Text(String(localized: "Added manually"))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }

            Spacer()

            if viewModel.uiState.isArchived(app) {
                Image(systemName: "archivebox")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(String(localized: "Archived"))
            }

            if ProcessInfo.processInfo.isiOSAppOnMac {
                buildInlineArchiveButton(app)
            }

            buildFavoriteStar(app)

            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }

    @ViewBuilder
    private func buildStatusLines(_ app: StoreApp, lines: [StoreAppRowLine]) -> some View {
        if lines.isEmpty {
            Text(app.identifier)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(lines) { line in
                    StackStatusLine(
                        color: line.tone.color,
                        text: line.text,
                        detail: line.detail,
                        trailingGlyph: line.platform?.rowGlyph,
                        wraps: app.origin.provider == .googlePlay
                    )
                }
            }
        }
    }

    /// Star toggle, like the per-store lists'.
    private func buildFavoriteStar(_ app: StoreApp) -> some View {
        let isFavorite = viewModel.uiState.isFavorite(app)
        return StackTrackedButton(.favorite, on: .storeAppList) {
            Task { await viewModel.toggleFavorite(app) }
        } label: {
            Image(systemName: isFavorite ? "star.fill" : "star")
                .font(.caption)
                .foregroundStyle(isFavorite ? AnyShapeStyle(.yellow) : AnyShapeStyle(.tertiary))
        }
        .buttonStyle(.borderless)
        .help(isFavorite ? String(localized: "Unfavorite") : String(localized: "Favorite"))
        .accessibilityLabel(isFavorite ? String(localized: "Unfavorite") : String(localized: "Favorite"))
    }

    /// Mac: one-click archive in the row (the iPhone swipe action).
    private func buildInlineArchiveButton(_ app: StoreApp) -> some View {
        let isArchived = viewModel.uiState.isArchived(app)
        return StackTrackedButton(isArchived ? .unarchive : .archive, on: .storeAppList) {
            Task { await viewModel.toggleArchive(app) }
        } label: {
            Image(systemName: isArchived ? "tray.and.arrow.up" : "archivebox.fill")
                .foregroundStyle(.gray)
        }
        .buttonStyle(.borderless)
        .help(isArchived ? String(localized: "Unarchive") : String(localized: "Archive"))
        .accessibilityLabel(isArchived ? String(localized: "Unarchive") : String(localized: "Archive"))
    }

    // MARK: - Actions

    private func buildFavoriteButton(_ app: StoreApp) -> some View {
        let isFavorite = viewModel.uiState.isFavorite(app)
        return StackTrackedButton(.favorite, on: .storeAppList) {
            Task { await viewModel.toggleFavorite(app) }
        } label: {
            Label(isFavorite ? String(localized: "Unfavorite") : String(localized: "Favorite"),
                  systemImage: isFavorite ? "star.slash.fill" : "star.fill")
        }
        .tint(.yellow)
    }

    private func buildArchiveButton(_ app: StoreApp) -> some View {
        let isArchived = viewModel.uiState.isArchived(app)
        return StackTrackedButton(isArchived ? .unarchive : .archive, on: .storeAppList) {
            Task { await viewModel.toggleArchive(app) }
        } label: {
            Label(isArchived ? String(localized: "Unarchive") : String(localized: "Archive"),
                  systemImage: isArchived ? "tray.and.arrow.up" : "archivebox.fill")
        }
        .tint(.gray)
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildBottomToolbar() -> some ToolbarContent {
        ToolbarItemGroup(placement: .bottomBar) {
            if viewModel.uiState.canAddApps {
                StackTrackedButton(.add, on: .storeAppList) {
                    viewModel.uiState.addError = nil
                    viewModel.uiState.showAddApp = true
                } label: {
                    Label(String(localized: "Add App"), systemImage: "plus")
                }
                .accessibilityLabel(String(localized: "Add App"))
            }
            Spacer()
            // Always there, like the per-store lists: the archived apps
            // screen (unarchive), which reads the same legacy flags.
            StackTrackedButton(.archivedApps, on: .storeAppList) {
                homeCoordinator.navigateToArchivedApps(account: viewModel.uiState.account)
            } label: {
                Label(String(localized: "Archived"), systemImage: "archivebox")
            }
        }
    }
}

// MARK: - Users

/// The store's own users screen (App Store Connect `UserAccess`, Google Play
/// `GooglePlayUsers`) with its invite button: where every user write and the
/// Google Play developer ID live. Shown in the Users tab and from the team
/// screen ("Manage Users").
@MainActor
struct StoreUsersViewFactory {
    static func build(account: AccountModel) -> some View {
        StoreUsersContent(account: account)
            .navigationTitle(account.name)
    }
}

struct StoreUsersContent: View {
    let account: AccountModel

    var body: some View {
        switch account.providerType {
        case .googlePlay:
            PlayUsersContent(account: account)
        default:
            AppStoreUsersContent(account: account)
        }
    }
}

private struct AppStoreUsersContent: View {
    let account: AccountModel
    @StateObject private var coordinator = AppListCoordinator()
    @StateObject private var viewModel: UserAccessViewModel

    init(account: AccountModel) {
        self.account = account
        _viewModel = StateObject(wrappedValue: UserAccessViewModel(account: account))
    }

    var body: some View {
        UserAccessView(viewModel: viewModel)
            .environmentObject(coordinator)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if account.canAdd(.users) {
                        StackTrackedButton(.inviteUser, on: .userAccess) {
                            viewModel.uiState.showInviteUser = true
                        } label: {
                            Image(systemName: "plus")
                        }
                        .accessibilityLabel(String(localized: "Invite User"))
                    }
                }
            }
    }
}

private struct PlayUsersContent: View {
    let account: AccountModel
    @StateObject private var viewModel: GooglePlayUsersViewModel

    init(account: AccountModel) {
        self.account = account
        _viewModel = StateObject(wrappedValue: GooglePlayUsersViewModel(account: account))
    }

    var body: some View {
        GooglePlayUsersView(viewModel: viewModel)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if viewModel.uiState.canShowInvite {
                        StackTrackedButton(.inviteUser, on: .googlePlayUsers) {
                            viewModel.uiState.showInvite = true
                        } label: {
                            Image(systemName: "plus")
                        }
                        .accessibilityLabel(String(localized: "Invite User"))
                    }
                }
            }
    }
}
