import SwiftUI
import TipKit

// MARK: - Tips

struct AppListSwipeActionsTip: Tip {
    var title: Text {
        Text("Quick actions")
    }

    var message: Text? {
        Text("Swipe left on any app to hide it or mark it as favorite.")
    }

    var image: Image? {
        Image(systemName: "hand.draw.fill")
    }
}

// MARK: - Factory

@MainActor
struct AppListViewFactory {
    /// - Parameter showsUsersTab: `false` in the regular-width split view, where
    ///   Users and Access is its own sidebar item under the account.
    static func build(account: AccountModel, showsUsersTab: Bool = true) -> some View {
        AppListEntry(account: account, showsUsersTab: showsUsersTab)
    }
}

// MARK: - Tab

enum AppListTab: String, CaseIterable {
    case apps
    case usersAndAccess

    var displayName: String {
        switch self {
        case .apps:             return String(localized: "Apps")
        case .usersAndAccess:   return String(localized: "Users")
        }
    }
}

// MARK: - Entry

private struct AppListEntry: View {
    let account: AccountModel
    let showsUsersTab: Bool

    @StateObject private var coordinator = AppListCoordinator()
    @StateObject private var reconnectCoordinator = AccountReconnectCoordinator()
    @StateObject private var appListViewModel: AppListViewModel
    @StateObject private var userAccessViewModel: UserAccessViewModel
    @EnvironmentObject private var homeCoordinator: HomeCoordinator
    @State private var selectedTab: AppListTab = .apps

    init(account: AccountModel, showsUsersTab: Bool) {
        self.account = account
        self.showsUsersTab = showsUsersTab
        _appListViewModel = StateObject(wrappedValue: AppListViewModel(account: account))
        _userAccessViewModel = StateObject(wrappedValue: UserAccessViewModel(account: account))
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
                AppListView(viewModel: appListViewModel)
            case .usersAndAccess:
                UserAccessView(viewModel: userAccessViewModel)
            }
        }
        .environmentObject(coordinator)
        .environmentObject(reconnectCoordinator)
        .accountReconnectWizard(reconnectCoordinator) { await appListViewModel.reconnectDidFinish() }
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

            ToolbarItem(placement: .topBarTrailing) {
                switch selectedTab {
                case .apps:
                    StackTrackedButton(.accountSettings, on: .appList) {
                        homeCoordinator.navigateToAccountManagement(account)
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel(String(localized: "Manage Account"))
                case .usersAndAccess:
                    if account.canAdd(.users) {
                        StackTrackedButton(.inviteUser, on: .userAccess) {
                            userAccessViewModel.uiState.showInviteUser = true
                        } label: {
                            Image(systemName: "plus")
                        }
                        .accessibilityLabel(String(localized: "Invite User"))
                    }
                }
            }
        }
    }
}

// MARK: - View

struct AppListView<ViewModel: AppListViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: AppListCoordinator
    @EnvironmentObject private var homeCoordinator: HomeCoordinator
    @EnvironmentObject private var reconnectCoordinator: AccountReconnectCoordinator

    private let swipeActionsTip = AppListSwipeActionsTip()

    private var isRunningOnMac: Bool {
        ProcessInfo.processInfo.isiOSAppOnMac
    }

    var body: some View {
        buildContent()
            .searchable(
                text: $viewModel.uiState.searchQuery,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: String(localized: "Search by name or bundle ID")
            )
            .stackSearchFieldBehavior()
            .trackSearch(query: viewModel.uiState.searchQuery, resultCount: viewModel.uiState.filteredApps.count, on: .appList)
            .stackSearchShortcutFocus()
            .toast(
                isPresented: $viewModel.uiState.showSyncToast,
                message: String(localized: "Syncing apps...")
            )
            .task { await viewModel.loadApps() }
            .refreshable { await viewModel.refresh() }
            .toast(message: $viewModel.uiState.toastMessage)
            .trackScreen(.appList)
    }

    // MARK: - Content

    @ViewBuilder
    private func buildContent() -> some View {
        if viewModel.uiState.isLoading && viewModel.uiState.apps.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.uiState.filteredApps.isEmpty {
            buildEmptyState()
                .stackAccountStatusInset(viewModel.uiState.accountStatus, action: reconnectAction)
        } else {
            buildList()
        }
    }

    /// Tapping the status banner of a disconnected account opens the
    /// reconnect wizard; `nil` when it can't be fixed from here.
    private var reconnectAction: StackAccountStatusAction? {
        let account = viewModel.uiState.account
        return StackAccountStatusAction(reconnect: viewModel.uiState.reconnectMethod, on: .appList) {
            reconnectCoordinator.presentReconnect(account)
        }
    }

    @ViewBuilder
    private func buildEmptyState() -> some View {
        if !viewModel.uiState.searchQuery.isEmpty {
            ContentUnavailableView.search(text: viewModel.uiState.searchQuery)
        } else {
            ContentUnavailableView {
                Label(
                    String(localized: "No Apps"),
                    systemImage: "app.dashed"
                )
            } description: {
                if let error = viewModel.uiState.syncError {
                    Text(error)
                } else {
                    Text("No apps found for this account.")
                }
            } actions: {
                // With every app archived this is the only way to reach them.
                StackArchivedAppsButton(screen: .appList) {
                    homeCoordinator.navigateToArchivedApps(account: viewModel.uiState.account)
                }
            }
        }
    }

    private func buildList() -> some View {
        List {
            StackAccountStatusSection(status: viewModel.uiState.accountStatus, action: reconnectAction)

            if !isRunningOnMac {
                TipView(swipeActionsTip)
                    .listRowBackground(Color(.secondarySystemGroupedBackground))
                    .padding(.zero)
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

            // Last, like Notes' "Recently Deleted" (was a bottom toolbar
            // button, drawn over the tab bar on iOS 26).
            StackArchivedAppsSection(screen: .appList) {
                homeCoordinator.navigateToArchivedApps(account: viewModel.uiState.account)
            }
        }
    }

    private func buildAppButton(_ app: AppModel) -> some View {
        StackTrackedButton(.app, on: .appList) {
            homeCoordinator.navigateToAppDetail(app, account: viewModel.uiState.account)
        } label: {
            buildAppRow(app)
        }
        .foregroundStyle(.primary)
        // Mac: Archive / Favorite on secondary click (the iPhone swipe actions).
        .stackContextMenu(isEnabled: isRunningOnMac) {
            Button {
                Task { await viewModel.toggleFavorite(app: app) }
            } label: {
                Label(
                    app.isFavorite ? String(localized: "Unfavorite") : String(localized: "Favorite"),
                    systemImage: app.isFavorite ? "star.slash.fill" : "star.fill"
                )
            }
            Button {
                Task { await viewModel.toggleArchive(app: app) }
            } label: {
                Label(StackHideAction.hideTitle, systemImage: StackHideAction.hideSystemImage)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button {
                Task { await viewModel.toggleArchive(app: app) }
            } label: {
                Label(StackHideAction.hideTitle, systemImage: StackHideAction.hideSystemImage)
            }
            .tint(.gray)

            Button {
                Task { await viewModel.toggleFavorite(app: app) }
            } label: {
                Label(
                    app.isFavorite ? String(localized: "Unfavorite") : String(localized: "Favorite"),
                    systemImage: app.isFavorite ? "star.slash.fill" : "star.fill"
                )
            }
            .tint(.yellow)
        }
    }

    private func buildAppRow(_ app: AppModel) -> some View {
        HStack(spacing: 12) {
            StackAppIcon(url: app.iconUrl.flatMap { URL(string: $0) }, size: 44, cornerRadius: 10)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(app.name)
                        .font(.body)
                        .fontWeight(.medium)
                        .foregroundStyle(.primary)

                    Spacer(minLength: 0)
                }

                buildStatusLines(app)
            }

            Spacer()

            if isRunningOnMac {
                buildInlineActions(app)
            }

            buildFavoriteStar(app)
            
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }

    private func buildInlineActions(_ app: AppModel) -> some View {
        HStack(spacing: 12) {
            Button {
                Task { await viewModel.toggleArchive(app: app) }
            } label: {
                Image(systemName: StackHideAction.hideSystemImage)
                    .foregroundStyle(.gray)
            }
            .buttonStyle(.borderless)
            .help(StackHideAction.hideTitle)
            .accessibilityLabel(StackHideAction.hideTitle)
        }
    }

    // MARK: - Favorite Star

    private func buildFavoriteStar(_ app: AppModel) -> some View {
        Button {
            Task { await viewModel.toggleFavorite(app: app) }
        } label: {
            Image(systemName: app.isFavorite ? "star.fill" : "star")
                .font(.caption)
                .foregroundStyle(app.isFavorite ? AnyShapeStyle(.yellow) : AnyShapeStyle(.tertiary))
        }
        .buttonStyle(.borderless)
        .help(app.isFavorite ? String(localized: "Unfavorite") : String(localized: "Favorite"))
        .accessibilityLabel(app.isFavorite ? String(localized: "Unfavorite") : String(localized: "Favorite"))
    }

    private func buildStatusBadge(state: AppStoreState, version: String?) -> some View {
        StackStatusLine(color: statusColor(state.color), text: state.displayName, detail: version)
    }

    /// Phased-release progress line (colored dot + "X of 7 days"), mirroring App
    /// Detail's `buildPhasedReleaseLabel` but styled for the list. Green while
    /// active, orange while paused.
    private func buildPhasedLine(day: Int, paused: Bool) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(paused ? Color.orange : Color.green)
                .frame(width: 6, height: 6)

            Text(String(localized: "Phased release: \(day) of 7 days"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    // MARK: - Status Lines

    @ViewBuilder
    private func buildStatusLines(_ app: AppModel) -> some View {
        if let platformVersions = app.platformVersions, !platformVersions.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(sortedPlatformVersions(platformVersions), id: \.self) { entry in
                    buildStatusLine(entry)
                }
            }
        } else if let state = app.appStoreState {
            // Single-platform fallback (looked up by app id, mirroring the widgets'
            // app-id fallback): a readyForSale app that is actively phasing shows
            // the phased line instead of the status badge.
            if state == .readyForSale, let phased = viewModel.uiState.phasedByVersionId[app.id],
               let day = phased.displayDayNumber {
                buildPhasedLine(day: day, paused: phased.isPausedRollout)
            } else {
                buildStatusBadge(state: state, version: app.versionString)
            }
        } else {
            Text(app.bundleId)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func buildStatusLine(_ entry: AppPlatformVersion) -> some View {
        let phased = entry.id.flatMap { viewModel.uiState.phasedByVersionId[$0] }
        return HStack(spacing: 4) {
            // A readyForSale version that is actively phasing shows ONLY the
            // phased-release progress line (matching App Detail); otherwise the
            // plain state text with its optional version. The platform icon is
            // always kept as the trailing element.
            if entry.appStoreState == .readyForSale, let phased, let day = phased.displayDayNumber {
                buildPhasedLine(day: day, paused: phased.isPausedRollout)
            } else {
                if let state = entry.appStoreState {
                    Circle()
                        .fill(statusColor(state.color))
                        .frame(width: 6, height: 6)

                    Text(state.displayName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if let version = entry.versionString {
                    Text("(\(version))")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }

            buildPlatformIcon(entry.platform)
        }
    }

    private func buildPlatformIcon(_ platform: String) -> some View {
        let symbol: String
        switch platform.uppercased() {
        case "IOS":
            symbol = "iphone"
        case "TV_OS", "TVOS":
            symbol = "appletv"
        case "MAC_OS", "MACOS":
            symbol = "desktopcomputer"
        case "VISION_OS", "XROS":
            symbol = "visionpro"
        default:
            symbol = "questionmark.square.dashed"
        }

        return Image(systemName: symbol)
            .font(.caption2)
            .foregroundStyle(.tertiary)
    }

    /// Sorts platform entries in canonical order: iOS, tvOS, macOS, visionOS,
    /// then any others (stable for unknowns).
    private func sortedPlatformVersions(_ versions: [AppPlatformVersion]) -> [AppPlatformVersion] {
        func rank(_ platform: String) -> Int {
            switch platform.uppercased() {
            case "IOS":                 return 0
            case "TV_OS", "TVOS":       return 1
            case "MAC_OS", "MACOS":     return 2
            case "VISION_OS", "XROS":   return 3
            default:                    return Int.max
            }
        }

        return versions.enumerated()
            .sorted { lhs, rhs in
                let lRank = rank(lhs.element.platform)
                let rRank = rank(rhs.element.platform)
                if lRank == rRank {
                    return lhs.offset < rhs.offset // stable for equal ranks
                }
                return lRank < rRank
            }
            .map(\.element)
    }

    private func statusColor(_ color: AppStoreStateColor) -> Color {
        switch color {
        case .green:  return .green
        case .orange: return .orange
        case .red:    return .red
        case .gray:   return .gray
        case .blue:   return .blue
        case .yellow: return .yellow
        }
    }
}
