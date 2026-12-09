import SwiftUI

// MARK: - Factory

@MainActor
struct CodeBranchesViewFactory {
    static func build(repository: CodeRepository, account: AccountModel, selection: CodeBranchSelection) -> some View {
        CodeBranchesEntry(repository: repository, account: account, selection: selection)
    }
}

// MARK: - Entry

private struct CodeBranchesEntry: View {
    @StateObject private var viewModel: CodeBranchesViewModel

    init(repository: CodeRepository, account: AccountModel, selection: CodeBranchSelection) {
        _viewModel = StateObject(wrappedValue: CodeBranchesViewModel(repository: repository, account: account, selection: selection))
    }

    var body: some View {
        CodeBranchesView(viewModel: viewModel)
    }
}

// MARK: - View

/// A repository's branches (Branches board), pushed from the repository
/// home's branch row: a tap picks the branch and goes back; "View Commits"
/// (swipe or context menu) opens its commits.
struct CodeBranchesView<ViewModel: CodeBranchesViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: HomeCoordinator
    @Environment(\.dismiss) private var dismiss

    private var state: CodeBranchesUiState { viewModel.uiState }

    var body: some View {
        StackLoadableContent(
            isLoading: state.isLoading,
            hasContent: !state.branches.isEmpty,
            error: state.error,
            errorReportContext: ErrorReportContext(screen: CodeBrowsingCopy.branches, account: state.account,
                                                   appName: state.repository.fullPath),
            onRetry: { Task { await viewModel.refresh() } }
        ) {
            buildList()
        }
        .navigationTitle(CodeBrowsingCopy.branches)
        .navigationBarTitleDisplayMode(.inline)
        .stackSearchable(text: $viewModel.uiState.query, prompt: CodeBrowsingCopy.searchBranches,
                         resultCount: state.visibleBranches.count, on: .codeBranches)
        .trackScreen(.codeBranches)
        .task { await viewModel.load() }
    }

    private func buildList() -> some View {
        List {
            if let error = state.error {
                StackInlineErrorSection(message: error,
                                        reportContext: ErrorReportContext(screen: CodeBrowsingCopy.branches, account: state.account,
                                                                          appName: state.repository.fullPath))
            }
            if !StackSearch.isActive(state.query) {
                buildFilterSection()
            }
            buildBranchesSection()
        }
        .listStyle(.insetGrouped)
        .refreshable { await viewModel.refresh() }
    }

    // MARK: - Segments

    private func buildFilterSection() -> some View {
        Section {
            Picker(selection: Binding(get: { state.filter }, set: { viewModel.setFilter($0) })) {
                ForEach(CodeBranchFilter.allCases, id: \.self) { filter in
                    Text(CodeBrowsingCopy.filterTitle(filter)).tag(filter)
                }
            } label: {
                EmptyView()
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
            .accessibilityIdentifier("codeBranches.filter")
        }
    }

    // MARK: - Branches

    @ViewBuilder
    private func buildBranchesSection() -> some View {
        let branches = state.visibleBranches
        if branches.isEmpty {
            if StackSearch.isActive(state.query) {
                ContentUnavailableView.search(text: state.query)
                    .listRowBackground(Color.clear)
            } else if state.hasLoaded {
                Section {
                    Text(CodeBrowsingCopy.noBranches)
                        .foregroundStyle(.secondary)
                }
            }
        } else {
            Section {
                ForEach(branches) { branch in
                    buildRow(branch)
                }
            }
        }
    }

    private func buildRow(_ branch: CodeBranch) -> some View {
        StackTrackedButton(.codeBranch, on: .codeBranches) {
            viewModel.select(branch)
            dismiss()
        } label: {
            CodeBranchRow(branch: branch, ci: state.ci(of: branch), isSelected: branch.name == state.selectedBranch)
        }
        .foregroundStyle(.primary)
        .swipeActions(edge: .trailing) {
            buildViewCommitsButton(branch)
                .tint(.indigo)
        }
        .contextMenu {
            buildViewCommitsButton(branch)
        }
        .accessibilityIdentifier("codeBranches.branch.\(branch.name)")
    }

    private func buildViewCommitsButton(_ branch: CodeBranch) -> some View {
        StackTrackedButton(.branchCommits, on: .codeBranches) {
            coordinator.navigateToCodeCommits(repository: state.repository, account: state.account, branch: branch.name)
        } label: {
            Label(CodeBrowsingCopy.viewCommits, systemImage: "clock.arrow.circlepath")
        }
    }
}
