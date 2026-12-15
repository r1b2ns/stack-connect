import SwiftUI

// MARK: - Factory

@MainActor
struct CodeIssuesViewFactory {
    static func build(repository: CodeRepository, account: AccountModel) -> some View {
        CodeIssuesEntry(repository: repository, account: account)
    }
}

// MARK: - Entry

private struct CodeIssuesEntry: View {
    @StateObject private var viewModel: CodeIssuesViewModel

    init(repository: CodeRepository, account: AccountModel) {
        _viewModel = StateObject(wrappedValue: CodeIssuesViewModel(repository: repository, account: account))
    }

    var body: some View {
        CodeIssuesView(viewModel: viewModel)
    }
}

// MARK: - View

/// A repository's issues / work items (Issues board), pushed from the
/// repository home's Issues row with `codeIssues` ON: the Open, Assigned to
/// me, Mine and Closed chips with counts, the rows, "+" for a new one.
struct CodeIssuesView<ViewModel: CodeIssuesViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: HomeCoordinator
    @State private var isShowingNewIssue = false
    /// "Open Issue" on the New Issue sheet: pushed once the sheet is gone.
    @State private var createdToOpen: CodeIssue?

    private var state: CodeIssuesUiState { viewModel.uiState }
    private var repository: CodeRepository { state.repository }

    private var errorReportContext: ErrorReportContext {
        ErrorReportContext(screen: CodeIssuesCopy.title(repository.host), account: state.account, appName: repository.fullPath)
    }

    var body: some View {
        StackLoadableContent(
            isLoading: !state.hasLoaded,
            hasContent: state.hasLoaded,
            error: nil,
            errorReportContext: errorReportContext,
            onRetry: { Task { await viewModel.refresh() } }
        ) {
            buildList()
        }
        .navigationTitle(CodeIssuesCopy.title(repository.host))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { buildToolbar() }
        .trackScreen(.codeIssues)
        .task { await viewModel.load() }
        .sheet(isPresented: $isShowingNewIssue, onDismiss: openCreated) {
            CodeNewIssueViewFactory.build(repository: repository, account: state.account) { created in
                createdToOpen = created
                isShowingNewIssue = false
            }
        }
    }

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            StackTrackedButton(.newIssue, on: .codeIssues) {
                isShowingNewIssue = true
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel(CodeIssuesCopy.newTitle(repository.host))
            .accessibilityIdentifier("codeIssues.new")
        }
    }

    private func openCreated() {
        guard let issue = createdToOpen else { return }
        createdToOpen = nil
        coordinator.navigateToCodeIssueDetail(issue: issue, repository: repository, account: state.account)
    }

    private func buildList() -> some View {
        List {
            buildFilterSection()
            if let error = state.error {
                StackInlineErrorSection(message: error, reportContext: errorReportContext)
            }
            buildIssuesSection()
            buildPagingSection()
        }
        .listStyle(.insetGrouped)
        .refreshable { await viewModel.refresh() }
    }

    // MARK: - Filters

    private func buildFilterSection() -> some View {
        Section {
            StackFilterChips(
                items: state.filters,
                selection: state.filter,
                title: { CodeIssuesCopy.filterTitle($0, count: state.count(of: $0)) },
                onSelect: { viewModel.setFilter($0) },
                identifier: { "codeIssues.filter.\($0.rawValue)" }
            )
            .accessibilityIdentifier("codeIssues.filters")
        }
    }

    // MARK: - Issues

    @ViewBuilder
    private func buildIssuesSection() -> some View {
        if state.issues.isEmpty {
            if state.page.hasLoaded, state.error == nil {
                Section {
                    Text(CodeIssuesCopy.empty(repository.host))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("codeIssues.empty")
                }
            }
        } else {
            Section {
                ForEach(state.issues) { issue in
                    buildRow(issue)
                        .task { await viewModel.loadMoreIfNeeded(after: issue) }
                }
            }
        }
    }

    private func buildRow(_ issue: CodeIssue) -> some View {
        StackTrackedButton(.codeIssue, on: .codeIssues) {
            coordinator.navigateToCodeIssueDetail(issue: issue, repository: repository, account: state.account)
        } label: {
            CodeIssueRow(issue: issue, host: repository.host)
        }
        .foregroundStyle(.primary)
        .accessibilityIdentifier("codeIssues.issue.\(issue.number)")
    }

    @ViewBuilder
    private func buildPagingSection() -> some View {
        if state.isLoadingMore {
            Section {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        } else if let error = state.loadMoreError {
            Section {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
                StackTrackedButton(.loadMore, on: .codeIssues) {
                    Task { await viewModel.loadMore() }
                } label: {
                    Text(CodeBrowsingCopy.retry)
                }
                .accessibilityIdentifier("codeIssues.retryMore")
            }
        }
    }
}
