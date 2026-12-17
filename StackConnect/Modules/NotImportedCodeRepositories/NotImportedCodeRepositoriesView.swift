import SwiftUI

// MARK: - Factory

@MainActor
struct NotImportedCodeRepositoriesViewFactory {
    /// The repositories a GitHub, GitLab or Azure DevOps account's token
    /// reaches that are not in its scope (`HomeRoute.notImportedCodeRepositories`).
    static func build(account: AccountModel) -> some View {
        NotImportedCodeRepositoriesEntry(account: account)
    }
}

// MARK: - Copy

/// What the repository list, its rows' "Stop Importing" and this screen share.
enum NotImportedCodeRepositoriesCopy {
    /// "Not Imported Repositories": the list's row under "Hidden
    /// Repositories" and this screen's title.
    static var title: String {
        String(localized: "codeRepositories.notImported.title", defaultValue: "Not Imported Repositories",
               comment: "Code host account: the screen (and the row leading to it) listing the repositories the token reaches that are not in this account's list.")
    }

    static let systemImage = "tray.and.arrow.down"

    /// UI test hook of the list's "Not Imported Repositories" row.
    static let accessibilityIdentifier = "codeRepositoryList.notImportedRepositories"

    static var importTitle: String {
        String(localized: "codeRepositories.import.action", defaultValue: "Import",
               comment: "Code host account: button adding a repository the token reaches to this account's list.")
    }

    static var importedToast: String {
        String(localized: "codeRepositories.import.toast", defaultValue: "Repository imported",
               comment: "Code host account: toast after a repository was added to this account's list.")
    }

    static var emptyTitle: String {
        String(localized: "codeRepositories.notImported.emptyTitle", defaultValue: "All Repositories Are Imported",
               comment: "Code host account: the Not Imported Repositories screen is empty.")
    }

    static var emptyMessage: String {
        String(localized: "codeRepositories.notImported.emptyMessage", defaultValue: "Every repository this token reaches is in this account's list.",
               comment: "Code host account: description of the empty Not Imported Repositories screen.")
    }

    static var footer: String {
        String(localized: "codeRepositories.notImported.footer", defaultValue: "Repositories this token reaches that you left out when adding the account. Import one to see it in the account's list and its alerts.",
               comment: "Code host account: footer of the Not Imported Repositories list.")
    }

    // MARK: Stop Importing

    static var stopImportingTitle: String {
        String(localized: "codeRepositories.stopImporting.action", defaultValue: "Stop Importing",
               comment: "Code host account: action taking a repository out of this account's list (nothing is deleted on the host).")
    }

    static let stopImportingSystemImage = "tray.and.arrow.up"

    static func stopImportingConfirmTitle(_ repository: CodeRepository) -> String {
        String(localized: "codeRepositories.stopImporting.confirmTitle", defaultValue: "Stop importing \(repository.name)?",
               comment: "Code host account: title of the Stop Importing confirmation. The placeholder is the repository's name.")
    }

    static var stopImportingConfirmMessage: String {
        String(localized: "codeRepositories.stopImporting.confirmMessage",
               defaultValue: "It leaves this account's list and its alerts. Nothing is deleted on the host. You can import it again from Not Imported Repositories.",
               comment: "Code host account: message of the Stop Importing confirmation.")
    }

    static var stoppedToast: String {
        String(localized: "codeRepositories.stopImporting.toast", defaultValue: "No longer imported",
               comment: "Code host account: toast after a repository was taken out of this account's list.")
    }

    static var cancel: String {
        String(localized: "Cancel")
    }
}

// MARK: - Entry

private struct NotImportedCodeRepositoriesEntry: View {
    @StateObject private var viewModel: NotImportedCodeRepositoriesViewModel

    init(account: AccountModel) {
        _viewModel = StateObject(wrappedValue: NotImportedCodeRepositoriesViewModel(account: account))
    }

    var body: some View {
        NotImportedCodeRepositoriesView(viewModel: viewModel)
    }
}

// MARK: - View

/// Search, a row opens the repository's detail, the trailing "Import"
/// button (and the swipe / context menu) adds it to the account's list.
struct NotImportedCodeRepositoriesView<ViewModel: NotImportedCodeRepositoriesViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var homeCoordinator: HomeCoordinator

    private var state: NotImportedCodeRepositoriesUiState { viewModel.uiState }

    var body: some View {
        buildContent()
            .navigationTitle(NotImportedCodeRepositoriesCopy.title)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(
                text: $viewModel.uiState.searchQuery,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: String(localized: "Search repositories", comment: "Code host account: placeholder of the repository search.")
            )
            .stackSearchFieldBehavior()
            .trackSearch(query: state.searchQuery, resultCount: state.filteredRepositories.count, on: .notImportedCodeRepositories)
            .trackScreen(.notImportedCodeRepositories)
            .task { await viewModel.load() }
            .refreshable { await viewModel.load() }
            .toast(message: $viewModel.uiState.toastMessage)
    }

    // MARK: - Content

    @ViewBuilder
    private func buildContent() -> some View {
        if state.isLoading && !state.hasLoaded {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("notImportedCodeRepositories.loading")
        } else if let error = state.error, state.repositories.isEmpty {
            ContentUnavailableView {
                Label(String(localized: "Error"), systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                StackTrackedButton(String(localized: "Try Again"), button: .tryAgain, on: .notImportedCodeRepositories) {
                    Task { await viewModel.load() }
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("notImportedCodeRepositories.tryAgain")
            }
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
                Label(NotImportedCodeRepositoriesCopy.emptyTitle, systemImage: "checkmark.circle")
            } description: {
                Text(NotImportedCodeRepositoriesCopy.emptyMessage)
            }
            .accessibilityIdentifier("notImportedCodeRepositories.empty")
        }
    }

    private func buildList() -> some View {
        List {
            Section {
                ForEach(state.filteredRepositories) { repository in
                    buildRow(repository)
                }
            } footer: {
                Text(NotImportedCodeRepositoriesCopy.footer)
            }
        }
        .listStyle(.insetGrouped)
    }

    private func buildRow(_ repository: CodeRepository) -> some View {
        StackTrackedButton(.repository, on: .notImportedCodeRepositories) {
            homeCoordinator.navigateToCodeRepositoryDetail(repository: repository, account: state.account)
        } label: {
            CodeRepositoryRow(repository: repository, summary: nil) {
                buildInlineImportButton(repository)
            }
        }
        .foregroundStyle(.primary)
        .accessibilityIdentifier("notImportedCodeRepository.\(repository.fullPath)")
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            buildImportButton(repository)
        }
        .contextMenu {
            buildImportButton(repository)
        }
    }

    private func buildImportButton(_ repository: CodeRepository) -> some View {
        StackTrackedButton(.importRepository, on: .notImportedCodeRepositories) {
            Task { await viewModel.importRepository(repository) }
        } label: {
            Label(NotImportedCodeRepositoriesCopy.importTitle, systemImage: NotImportedCodeRepositoriesCopy.systemImage)
        }
        .tint(.blue)
    }

    /// The row's trailing "Import" (every platform: the screen's one action).
    @ViewBuilder
    private func buildInlineImportButton(_ repository: CodeRepository) -> some View {
        if state.importingIds.contains(repository.id) {
            ProgressView()
                .controlSize(.small)
        } else {
            StackTrackedButton(.importRepository, on: .notImportedCodeRepositories) {
                Task { await viewModel.importRepository(repository) }
            } label: {
                Text(NotImportedCodeRepositoriesCopy.importTitle)
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            .accessibilityIdentifier("notImportedCodeRepository.import.\(repository.fullPath)")
        }
    }
}
