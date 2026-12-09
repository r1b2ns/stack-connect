import SwiftUI

// MARK: - Factory

@MainActor
struct ArchivedAppsViewFactory {
    /// One route (`HomeRoute.archivedApps`) for every store: Google Play
    /// accounts get their own list (`GooglePlayArchivedAppsView`), since their
    /// apps are cached as `GooglePlayAppItem`, not `AppModel`.
    @ViewBuilder
    static func build(account: AccountModel) -> some View {
        switch account.providerType {
        case .googlePlay:
            GooglePlayArchivedAppsEntry(account: account)
        case .apple, .firebase, .github, .gitlab, .azureDevOps:
            ArchivedAppsEntry(account: account)
        }
    }
}

// MARK: - Entry

private struct ArchivedAppsEntry: View {
    let account: AccountModel

    @StateObject private var viewModel: ArchivedAppsViewModel

    init(account: AccountModel) {
        self.account = account
        _viewModel = StateObject(wrappedValue: ArchivedAppsViewModel(account: account))
    }

    var body: some View {
        ArchivedAppsView(viewModel: viewModel)
    }
}

// MARK: - View

struct ArchivedAppsView<ViewModel: ArchivedAppsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var homeCoordinator: HomeCoordinator

    var body: some View {
        buildContent()
            .navigationTitle(StackHideAction.hiddenAppsTitle)
            .trackScreen(.archivedApps)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(
                text: $viewModel.uiState.searchQuery,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: String(localized: "Search by name or bundle ID")
            )
            .stackSearchFieldBehavior()
            .trackSearch(query: viewModel.uiState.searchQuery, resultCount: viewModel.uiState.filteredApps.count, on: .archivedApps)
            .task { await viewModel.loadApps() }
            .refreshable { await viewModel.refresh() }
            .overlay(alignment: .bottom) {
                if viewModel.uiState.isSyncing {
                    buildSyncingIndicator()
                        .padding(.bottom, 24)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.3), value: viewModel.uiState.isSyncing)
            .toast(message: $viewModel.uiState.toastMessage)
    }

    // MARK: - Content

    @ViewBuilder
    private func buildContent() -> some View {
        if viewModel.uiState.isLoading && viewModel.uiState.apps.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.uiState.filteredApps.isEmpty {
            buildEmptyState()
        } else {
            buildList()
        }
    }

    @ViewBuilder
    private func buildEmptyState() -> some View {
        if !viewModel.uiState.searchQuery.isEmpty {
            ContentUnavailableView.search(text: viewModel.uiState.searchQuery)
        } else {
            ContentUnavailableView {
                Label(
                    String(localized: "No Hidden Apps", comment: "The hidden apps screen is empty."),
                    systemImage: StackHideAction.hiddenSystemImage
                )
            } description: {
                Text("Hidden apps will appear here.", comment: "The hidden apps screen is empty.")
            }
        }
    }

    private func buildList() -> some View {
        List(viewModel.uiState.filteredApps) { app in
            StackTrackedButton(.app, on: .archivedApps) {
                homeCoordinator.navigateToAppDetail(app, account: viewModel.uiState.account)
            } label: {
                buildAppRow(app)
            }
            .foregroundStyle(.primary)
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button {
                    Task { await viewModel.unarchive(app: app) }
                } label: {
                    Label(StackHideAction.showTitle, systemImage: StackHideAction.showSystemImage)
                }
                .tint(.blue)
            }
        }
    }

    private func buildAppRow(_ app: AppModel) -> some View {
        HStack(spacing: 12) {
            StackAppIcon(url: app.iconUrl.flatMap { URL(string: $0) }, size: 44, cornerRadius: 10)

            VStack(alignment: .leading, spacing: 2) {
                Text(app.name)
                    .font(.body)
                    .fontWeight(.medium)
                    .foregroundStyle(.primary)

                if let state = app.appStoreState {
                    buildStatusBadge(state: state, version: app.versionString)
                } else {
                    Text(app.bundleId)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }

    private func buildStatusBadge(state: AppStoreState, version: String?) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(statusColor(state.color))
                .frame(width: 6, height: 6)

            Text(state.displayName)
                .font(.caption)
                .foregroundStyle(.secondary)

            if let version {
                Text("(\(version))")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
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

    // MARK: - Sync Indicator

    private func buildSyncingIndicator() -> some View {
        HStack(spacing: 8) {
            ProgressView()
                .scaleEffect(0.8)
            Text(String(localized: "Syncing..."))
                .font(.subheadline)
                .fontWeight(.medium)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
        .clipShape(Capsule())
        .shadow(color: .black.opacity(0.1), radius: 8, y: 4)
    }
}
