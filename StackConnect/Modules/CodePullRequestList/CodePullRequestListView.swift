import SwiftUI

// MARK: - Factory

@MainActor
struct CodePullRequestListViewFactory {
    static func build(repository: CodeRepository, account: AccountModel) -> some View {
        CodePullRequestListEntry(repository: repository, account: account)
    }
}

// MARK: - Entry

private struct CodePullRequestListEntry: View {
    @StateObject private var viewModel: CodePullRequestListViewModel

    init(repository: CodeRepository, account: AccountModel) {
        _viewModel = StateObject(wrappedValue: CodePullRequestListViewModel(repository: repository, account: account))
    }

    var body: some View {
        CodePullRequestListView(viewModel: viewModel)
    }
}

// MARK: - View

/// A repository's open pull / merge requests and the host's own list. With
/// pull request reviews (`codeBrowsing` ON) each row opens the pull request
/// detail and the list has the All / To Review / Mine filters, the review
/// state and the head commit's CI per row (PR list board); else each row
/// opens on its host.
struct CodePullRequestListView<ViewModel: CodePullRequestListViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel

    private var state: CodePullRequestListUiState { viewModel.uiState }
    private var repository: CodeRepository { state.repository }

    private var errorReportContext: ErrorReportContext {
        ErrorReportContext(screen: repository.host.pullRequestsTitle, account: state.account, appName: repository.fullPath)
    }

    var body: some View {
        StackLoadableContent(
            isLoading: state.isLoading,
            hasContent: !state.pullRequests.isEmpty,
            error: state.error,
            errorReportContext: errorReportContext,
            onRetry: { Task { await viewModel.refresh() } }
        ) {
            buildList()
        }
        .navigationTitle(repository.host.pullRequestsTitle)
        .navigationBarTitleDisplayMode(.inline)
        .trackScreen(.codePullRequests)
        .task { await viewModel.load() }
    }

    private func buildList() -> some View {
        List {
            if let error = state.error {
                StackInlineErrorSection(message: error, reportContext: errorReportContext)
            }
            buildFilterSection()
            buildPullRequestsSection()
            if let url = repository.pullRequestsWebURL {
                Section {
                    StackExternalLink(
                        title: CodeBrowsingCopy.openOn(repository.host),
                        systemImage: "safari",
                        destination: url,
                        button: .openRepository,
                        screen: .codePullRequests
                    )
                }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { await viewModel.refresh() }
    }

    // MARK: - Filters

    @ViewBuilder
    private func buildFilterSection() -> some View {
        let filters = state.availableFilters
        if filters.count > 1 {
            Section {
                StackFilterChips(
                    items: filters,
                    selection: state.filter,
                    title: { CodePullRequestCopy.filterTitle($0, count: state.count(of: $0)) },
                    onSelect: { viewModel.setFilter($0) }
                )
                .accessibilityIdentifier("codePullRequests.filters")
            }
        }
    }

    // MARK: - Pull requests

    private func buildPullRequestsSection() -> some View {
        let pulls = state.visiblePullRequests
        return Section {
            if pulls.isEmpty {
                Text(CodePullRequestCopy.empty(state.filter))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("codePullRequests.empty")
            } else {
                ForEach(pulls) { pull in
                    CodePullRequestButton(pull: pull, repository: repository, account: state.account,
                                          review: state.reviewState(of: pull), ci: state.ci(of: pull),
                                          screen: .codePullRequests)
                }
            }
        } footer: {
            if state.filter == .toReview {
                Text(CodePullRequestCopy.toReviewFooter)
            }
        }
    }
}
