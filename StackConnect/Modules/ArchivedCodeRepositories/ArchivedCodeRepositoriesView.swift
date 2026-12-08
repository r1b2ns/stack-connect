import SwiftUI

// MARK: - Factory

@MainActor
struct ArchivedCodeRepositoriesViewFactory {
    /// The archived repositories of a GitHub, GitLab or Azure DevOps account
    /// (`HomeRoute.archivedCodeRepositories`).
    static func build(account: AccountModel) -> some View {
        ArchivedCodeRepositoriesEntry(account: account)
    }
}

// MARK: - Copy

/// What the repository list and the archived screen share.
enum ArchivedCodeRepositoriesCopy {
    /// "Archived Repositories": the list's last row, its empty state's button
    /// and this screen's title.
    static var title: String {
        String(localized: "Archived Repositories", comment: "Code host account: the screen (and the row leading to it) listing the archived repositories.")
    }

    /// UI test hook of the list's "Archived Repositories" row and button.
    static let accessibilityIdentifier = "codeRepositoryList.archivedRepositories"
}

// MARK: - Entry

private struct ArchivedCodeRepositoriesEntry: View {
    @StateObject private var viewModel: ArchivedCodeRepositoriesViewModel

    init(account: AccountModel) {
        _viewModel = StateObject(wrappedValue: ArchivedCodeRepositoriesViewModel(account: account))
    }

    var body: some View {
        ArchivedCodeRepositoriesView(viewModel: viewModel)
    }
}

// MARK: - View

/// Like an app list's archived apps: search, a row opens the repository's
/// detail, swipe (iPhone), context menu or the inline button (Mac) unarchive.
struct ArchivedCodeRepositoriesView<ViewModel: ArchivedCodeRepositoriesViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var homeCoordinator: HomeCoordinator

    private var state: ArchivedCodeRepositoriesUiState { viewModel.uiState }

    private var isRunningOnMac: Bool {
        ProcessInfo.processInfo.isiOSAppOnMac
    }

    var body: some View {
        buildContent()
            .navigationTitle(ArchivedCodeRepositoriesCopy.title)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(
                text: $viewModel.uiState.searchQuery,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: String(localized: "Search repositories", comment: "Code host account: placeholder of the repository search.")
            )
            .stackSearchFieldBehavior()
            .trackSearch(query: state.searchQuery, resultCount: state.filteredRepositories.count, on: .archivedCodeRepositories)
            .trackScreen(.archivedCodeRepositories)
            .task { await viewModel.load() }
            .toast(message: $viewModel.uiState.toastMessage)
    }

    // MARK: - Content

    @ViewBuilder
    private func buildContent() -> some View {
        if state.isLoading && state.repositories.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if state.filteredRepositories.isEmpty {
            buildEmptyState()
        } else {
            buildList()
        }
    }

    @ViewBuilder
    private func buildEmptyState() -> some View {
        if !state.searchQuery.isEmpty {
            ContentUnavailableView.search(text: state.searchQuery)
        } else {
            ContentUnavailableView {
                Label(String(localized: "No Archived Repositories", comment: "Code host account: the archived repositories screen is empty."),
                      systemImage: "archivebox")
            } description: {
                Text("Archived repositories will appear here.", comment: "Code host account: empty archived repositories screen.")
            }
        }
    }

    private func buildList() -> some View {
        List(state.filteredRepositories) { repository in
            StackTrackedButton(.repository, on: .archivedCodeRepositories) {
                homeCoordinator.navigateToCodeRepositoryDetail(repository: repository, account: state.account)
            } label: {
                CodeRepositoryRow(repository: repository, summary: state.summaries[repository.id], isArchived: true) {
                    if isRunningOnMac {
                        buildInlineUnarchiveButton(repository)
                    }
                }
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("archivedCodeRepository.\(repository.fullPath)")
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                buildUnarchiveButton(repository)
            }
            .contextMenu {
                buildUnarchiveButton(repository)
            }
        }
        .listStyle(.insetGrouped)
    }

    private func buildUnarchiveButton(_ repository: CodeRepository) -> some View {
        StackTrackedButton(.unarchive, on: .archivedCodeRepositories) {
            Task { await viewModel.unarchive(repository) }
        } label: {
            Label(String(localized: "Unarchive"), systemImage: "arrow.uturn.backward")
        }
        .tint(.blue)
    }

    /// Mac: one-click unarchive in the row (the iPhone swipe action).
    private func buildInlineUnarchiveButton(_ repository: CodeRepository) -> some View {
        StackTrackedButton(.unarchive, on: .archivedCodeRepositories) {
            Task { await viewModel.unarchive(repository) }
        } label: {
            Image(systemName: "tray.and.arrow.up")
                .foregroundStyle(.gray)
        }
        .buttonStyle(.borderless)
        .help(String(localized: "Unarchive"))
        .accessibilityLabel(String(localized: "Unarchive"))
    }
}
