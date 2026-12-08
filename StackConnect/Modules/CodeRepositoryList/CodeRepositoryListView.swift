import SwiftUI

// MARK: - Factory

@MainActor
struct CodeRepositoryListViewFactory {
    /// The repositories of a GitHub, GitLab or Azure DevOps account.
    static func build(account: AccountModel) -> some View {
        CodeRepositoryListEntry(account: account)
    }
}

// MARK: - Entry

private struct CodeRepositoryListEntry: View {
    @StateObject private var viewModel: CodeRepositoryListViewModel
    @StateObject private var reconnectCoordinator = AccountReconnectCoordinator()

    init(account: AccountModel) {
        _viewModel = StateObject(wrappedValue: CodeRepositoryListViewModel(account: account))
    }

    var body: some View {
        CodeRepositoryListView(viewModel: viewModel)
            .environmentObject(reconnectCoordinator)
            .accountReconnectWizard(reconnectCoordinator) { await viewModel.reconnectDidFinish() }
    }
}

// MARK: - View

/// Read-only: search, default branch, last CI run on it and open pull /
/// merge requests per repository. A row opens the repository's detail.
struct CodeRepositoryListView<ViewModel: CodeRepositoryListViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var reconnectCoordinator: AccountReconnectCoordinator
    @EnvironmentObject private var homeCoordinator: HomeCoordinator

    private var state: CodeRepositoryListUiState { viewModel.uiState }

    var body: some View {
        buildContent()
            .searchable(
                text: $viewModel.uiState.searchQuery,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: String(localized: "Search repositories", comment: "Code host account: placeholder of the repository search.")
            )
            .stackSearchFieldBehavior()
            .trackSearch(query: state.searchQuery, resultCount: state.filteredRepositories.count, on: .codeRepositoryList)
            .navigationTitle(state.account.name)
            .trackScreen(.codeRepositoryList)
            .task { await viewModel.load() }
            .refreshable { await viewModel.refresh() }
            .toast(
                isPresented: $viewModel.uiState.showSyncToast,
                message: String(localized: "Syncing repositories…", comment: "Code host account: toast while the repository list refreshes.")
            )
    }

    // MARK: - Content

    @ViewBuilder
    private func buildContent() -> some View {
        if state.isLoading && state.repositories.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if state.filteredRepositories.isEmpty {
            buildEmptyState()
                .stackAccountStatusInset(state.accountStatus, action: reconnectAction)
        } else {
            buildList()
        }
    }

    /// "Update Token" (a token gone from the Keychain, or no longer
    /// accepted); `nil` when there is nothing to fix here.
    private var reconnectAction: StackAccountStatusAction? {
        let account = state.account
        return StackAccountStatusAction(reconnect: state.reconnectMethod, on: .codeRepositoryList) {
            reconnectCoordinator.presentReconnect(account)
        }
    }

    @ViewBuilder
    private func buildEmptyState() -> some View {
        if !state.searchQuery.isEmpty {
            ContentUnavailableView.search(text: state.searchQuery)
        } else if let error = state.error {
            ContentUnavailableView {
                Label(String(localized: "Error"), systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                if let method = state.reconnectMethod {
                    Button(method.reconnectTitle) {
                        reconnectCoordinator.presentReconnect(state.account)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("codeRepositoryList.updateToken")
                }
                StackTrackedButton(String(localized: "Retry"), button: .tryAgain, on: .codeRepositoryList) {
                    Task { await viewModel.load() }
                }
            }
        } else {
            ContentUnavailableView {
                Label(String(localized: "No Repositories", comment: "Code host account: the token reaches no repository."),
                      systemImage: "folder")
            } description: {
                Text("This token doesn't reach any repository yet.", comment: "Code host account: empty repository list.")
            }
        }
    }

    private func buildList() -> some View {
        List {
            StackAccountStatusSection(status: state.accountStatus, action: reconnectAction)

            if let error = state.error {
                buildErrorSection(error)
            }

            Section {
                ForEach(state.filteredRepositories) { repository in
                    StackTrackedButton(.repository, on: .codeRepositoryList) {
                        homeCoordinator.navigateToCodeRepositoryDetail(repository: repository, account: state.account)
                    } label: {
                        CodeRepositoryRow(
                            repository: repository,
                            summary: state.summaries[repository.id],
                            isLoadingSummary: state.loadingSummaryIds.contains(repository.id)
                        )
                    }
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("codeRepository.\(repository.fullPath)")
                    .task { await viewModel.loadSummaryIfNeeded(for: repository) }
                }
            } header: {
                Text(AccountWizardCopy.shortTitle(of: .items, kind: .repositories))
            } footer: {
                if let location = state.locationLabel {
                    Text(verbatim: location)
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    /// A failed sync above a cached list (an expired token, a rate limit).
    private func buildErrorSection(_ error: String) -> some View {
        Section {
            Label(error, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.subheadline)
            if let method = state.reconnectMethod, state.accountStatus == nil {
                Button(method.reconnectTitle) {
                    reconnectCoordinator.presentReconnect(state.account)
                }
                .accessibilityIdentifier("codeRepositoryList.updateToken")
            }
        }
    }
}

// MARK: - Row

/// `{host tile} {name / namespace · branch} ——— {CI pill} {PR count} {chevron}`.
struct CodeRepositoryRow: View {

    let repository: CodeRepository
    let summary: CodeRepositorySummary?
    var isLoadingSummary = false

    var body: some View {
        HStack(spacing: 12) {
            StackIconTile(systemName: repository.host.providerType.iconName, color: repository.host.providerType.color, size: 36)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(repository.name)
                        .font(.body)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    if repository.visibility != .public {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel(Text("Private", comment: "Code host: a private repository."))
                    }
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            buildExtras()

            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }

    /// "northwind-labs · main".
    private var subtitle: String {
        [repository.namespace, repository.defaultBranch]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    @ViewBuilder
    private func buildExtras() -> some View {
        if let summary {
            VStack(alignment: .trailing, spacing: 4) {
                if let run = summary.latestRun {
                    StackPipelineStatusPill(status: run.status)
                }
                if let count = summary.openPullRequestCount, count > 0, let text = summary.openPullRequestCountText {
                    Label {
                        Text(verbatim: text)
                    } icon: {
                        Image(systemName: "arrow.triangle.pull")
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(summary.openPullRequestCountIsLowerBound == true
                        ? Text("\(count)+ open", comment: "VoiceOver: open pull / merge requests of a repository, at least this many (only the first page was read). The placeholder is the count, e.g. 100.")
                        : Text("\(count) open", comment: "VoiceOver: open pull / merge requests of a repository. The placeholder is the count."))
                }
            }
        } else if isLoadingSummary {
            ProgressView()
                .controlSize(.small)
        }
    }
}
