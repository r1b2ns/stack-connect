import SwiftUI

// MARK: - Factory

@MainActor
struct GrowthProjectListViewFactory {
    static func build(account: AccountModel) -> some View {
        GrowthProjectListEntry(account: account)
    }
}

// MARK: - Entry

private struct GrowthProjectListEntry: View {
    let account: AccountModel

    @StateObject private var viewModel: GrowthProjectListViewModel
    @StateObject private var reconnectCoordinator = AccountReconnectCoordinator()

    init(account: AccountModel) {
        self.account = account
        _viewModel = StateObject(wrappedValue: GrowthProjectListViewModel(account: account))
    }

    var body: some View {
        GrowthProjectListView(viewModel: viewModel)
            .environmentObject(reconnectCoordinator)
            .accountReconnectWizard(reconnectCoordinator) { await viewModel.reconnectDidFinish() }
    }
}

// MARK: - View

struct GrowthProjectListView<ViewModel: GrowthProjectListViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var reconnectCoordinator: AccountReconnectCoordinator
    @EnvironmentObject private var homeCoordinator: HomeCoordinator

    var body: some View {
        buildContent()
            .searchable(
                text: $viewModel.uiState.searchQuery,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: String(localized: "Search by name or project ID")
            )
            .stackSearchFieldBehavior()
            .trackSearch(query: viewModel.uiState.searchQuery, resultCount: viewModel.uiState.visibleProjects.count, on: .growthProjectList)
            .toolbar { buildToolbar() }
            .googleAccessPrompt(viewModel.uiState.googleAccessPrompt) { await viewModel.resolveGoogleAccess() }
            // Outside the access prompt: the account's settings stay reachable.
            .toolbar { StackAccountSettingsToolbarItem(account: viewModel.uiState.account, screen: .growthProjectList) }
            .navigationTitle(viewModel.uiState.account.name)
            .trackScreen(.growthProjectList)
            .task { await viewModel.load() }
            .refreshable { await viewModel.refresh() }
            .toast(isPresented: $viewModel.uiState.showSyncToast, message: String(localized: "Syncing..."))
            .toast(message: $viewModel.uiState.toastMessage)
    }

    // MARK: - Content

    @ViewBuilder
    private func buildContent() -> some View {
        if viewModel.uiState.isLoading && viewModel.uiState.projects.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.uiState.visibleProjects.isEmpty {
            buildEmptyState()
                .stackAccountStatusInset(viewModel.uiState.accountStatus, action: reconnectAction)
        } else {
            buildList()
        }
    }

    private var reconnectAction: StackAccountStatusAction? {
        let account = viewModel.uiState.account
        return StackAccountStatusAction(reconnect: viewModel.uiState.reconnectMethod, on: .growthProjectList) {
            reconnectCoordinator.presentReconnect(account)
        }
    }

    @ViewBuilder
    private func buildEmptyState() -> some View {
        if !viewModel.uiState.searchQuery.isEmpty {
            ContentUnavailableView.search(text: viewModel.uiState.searchQuery)
        } else if let error = viewModel.uiState.error {
            ContentUnavailableView {
                Label(String(localized: "Error"), systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                StackTrackedButton(String(localized: "Retry"), button: .tryAgain, on: .growthProjectList) {
                    Task { await viewModel.load() }
                }
            }
        } else {
            ContentUnavailableView {
                Label(String(localized: "No Projects"), systemImage: viewModel.uiState.account.providerType.iconName)
            } description: {
                Text(String(localized: "No projects found for this account.", comment: "Growth project list: the account reaches no project."))
            }
        }
    }

    private func buildList() -> some View {
        List {
            StackAccountStatusSection(status: viewModel.uiState.accountStatus, action: reconnectAction)

            ForEach(viewModel.uiState.visibleProjects) { project in
                StackTrackedButton(.project, on: .growthProjectList) {
                    homeCoordinator.navigateToGrowthProjectDetail(project: project, account: viewModel.uiState.account)
                } label: {
                    buildProjectRow(project)
                }
                .foregroundStyle(.primary)
                .swipeActions(edge: .leading) {
                    buildFavoriteButton(project)
                }
                .swipeActions(edge: .trailing) {
                    buildArchiveButton(project)
                }
                .contextMenu {
                    buildFavoriteButton(project)
                    buildArchiveButton(project)
                }
            }
        }
    }

    // MARK: - Row

    private func buildProjectRow(_ project: GrowthProject) -> some View {
        HStack(spacing: 12) {
            Image(systemName: project.descriptor.iconName)
                .font(.body)
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(project.descriptor.color)
                .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(project.name)
                        .font(.body)
                        .fontWeight(.medium)
                    if viewModel.uiState.isFavorite(project) {
                        Image(systemName: StackPinAction.pinnedSystemImage)
                            .font(.caption2)
                            .foregroundStyle(StackPinAction.tint)
                            .accessibilityLabel(StackPinAction.pinnedTitle)
                    }
                }

                Text(project.origin.externalId)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let location = project.firebaseLocation {
                    HStack(spacing: 4) {
                        Image(systemName: "mappin.circle.fill")
                            .font(.caption2)
                        Text(location)
                            .font(.caption2)
                    }
                    .foregroundStyle(.tertiary)
                }
            }

            Spacer()

            if viewModel.uiState.isArchived(project) {
                Image(systemName: StackHideAction.hiddenSystemImage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(StackHideAction.hiddenTitle)
            }
            buildStateBadge(project.firebaseState)

            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }

    @ViewBuilder
    private func buildStateBadge(_ state: String?) -> some View {
        if let state {
            let (text, color): (String, Color) = {
                switch state {
                case "ACTIVE":  return (String(localized: "Active"), .green)
                case "DELETED": return (String(localized: "Deleted"), .red)
                default:        return ("–", .gray)
                }
            }()
            Text(text)
                .font(.caption2)
                .fontWeight(.medium)
                .foregroundStyle(color)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(color.opacity(0.12))
                .clipShape(Capsule())
        }
    }

    // MARK: - Actions

    private func buildFavoriteButton(_ project: GrowthProject) -> some View {
        let isFavorite = viewModel.uiState.isFavorite(project)
        return StackTrackedButton(.favorite, on: .growthProjectList) {
            Task { await viewModel.toggleFavorite(project) }
        } label: {
            Label(StackPinAction.title(isPinned: isFavorite),
                  systemImage: StackPinAction.actionSystemImage(isPinned: isFavorite))
        }
        .tint(StackPinAction.tint)
    }

    private func buildArchiveButton(_ project: GrowthProject) -> some View {
        let isArchived = viewModel.uiState.isArchived(project)
        return StackTrackedButton(isArchived ? .unarchive : .archive, on: .growthProjectList) {
            Task { await viewModel.toggleArchive(project) }
        } label: {
            Label(StackHideAction.title(isHidden: isArchived),
                  systemImage: StackHideAction.systemImage(isHidden: isArchived))
        }
        .tint(.gray)
    }

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        if viewModel.uiState.archivedCount > 0 {
            ToolbarItem(placement: .primaryAction) {
                let showsArchived = viewModel.uiState.showsArchived
                StackTrackedButton(showsArchived ? .hideArchived : .showArchived, on: .growthProjectList) {
                    viewModel.uiState.showsArchived.toggle()
                } label: {
                    // The icon is the action, like the rows' Hide / Show.
                    Image(systemName: showsArchived ? StackHideAction.hideSystemImage : StackHideAction.showSystemImage)
                }
                .accessibilityLabel(showsArchived
                                    ? String(localized: "Hide Hidden Projects", comment: "Growth project list toolbar: takes the hidden projects out of the list again.")
                                    : String(localized: "Show Hidden Projects", comment: "Growth project list toolbar: lists the hidden projects too."))
            }
        }
    }
}
