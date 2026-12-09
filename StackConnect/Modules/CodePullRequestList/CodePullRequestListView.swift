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

/// A repository's open pull / merge requests, each opening on its host, and
/// the host's own list.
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
            Section {
                if state.pullRequests.isEmpty {
                    Text(CodeBrowsingCopy.nothingOpen)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(state.pullRequests) { pull in
                        CodePullRequestRow(pull: pull, screen: .codePullRequests)
                    }
                }
            }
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
}
