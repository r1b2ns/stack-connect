import SwiftUI

// MARK: - Factory

@MainActor
struct CodeTagsViewFactory {
    static func build(repository: CodeRepository, account: AccountModel, selection: CodeRefSelection) -> some View {
        CodeTagsEntry(repository: repository, account: account, selection: selection)
    }
}

// MARK: - Entry

private struct CodeTagsEntry: View {
    @StateObject private var viewModel: CodeTagsViewModel

    init(repository: CodeRepository, account: AccountModel, selection: CodeRefSelection) {
        _viewModel = StateObject(wrappedValue: CodeTagsViewModel(repository: repository, account: account, selection: selection))
    }

    var body: some View {
        CodeTagsView(viewModel: viewModel)
    }
}

// MARK: - View

/// A repository's tags, pushed from the repository home's Tags row: a tap
/// picks the tag and goes back (the home then shows the tag's run and
/// commits); "View Commits" (swipe or context menu) opens its commits.
struct CodeTagsView<ViewModel: CodeTagsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: HomeCoordinator
    @Environment(\.dismiss) private var dismiss

    private var state: CodeTagsUiState { viewModel.uiState }

    private var errorReportContext: ErrorReportContext {
        ErrorReportContext(screen: CodeBrowsingCopy.tags, account: state.account, appName: state.repository.fullPath)
    }

    var body: some View {
        StackLoadableContent(
            isLoading: state.isLoading,
            hasContent: !state.tags.isEmpty,
            error: state.error,
            errorReportContext: errorReportContext,
            onRetry: { Task { await viewModel.refresh() } }
        ) {
            buildList()
        }
        .navigationTitle(CodeBrowsingCopy.tags)
        .navigationBarTitleDisplayMode(.inline)
        .stackSearchable(text: $viewModel.uiState.query, prompt: CodeBrowsingCopy.searchTags,
                         resultCount: state.visibleTags.count, on: .codeTags)
        .trackScreen(.codeTags)
        .task { await viewModel.load() }
    }

    private func buildList() -> some View {
        List {
            if let error = state.error {
                StackInlineErrorSection(message: error, reportContext: errorReportContext)
            }
            buildTagsSection()
        }
        .listStyle(.insetGrouped)
        .refreshable { await viewModel.refresh() }
    }

    // MARK: - Tags

    @ViewBuilder
    private func buildTagsSection() -> some View {
        let tags = state.visibleTags
        if tags.isEmpty {
            if StackSearch.isActive(state.query) {
                ContentUnavailableView.search(text: state.query)
                    .listRowBackground(Color.clear)
            } else if state.hasLoaded, state.error == nil {
                Section {
                    Text(CodeBrowsingCopy.noTags)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("codeTags.empty")
                }
            }
        } else {
            Section {
                ForEach(tags) { tag in
                    buildRow(tag)
                }
            }
        }
    }

    private func buildRow(_ tag: CodeTag) -> some View {
        StackTrackedButton(.codeTag, on: .codeTags) {
            viewModel.select(tag)
            dismiss()
        } label: {
            CodeTagRow(tag: tag, ci: state.ci(of: tag), isSelected: tag.name == state.selectedTag)
        }
        .foregroundStyle(.primary)
        .swipeActions(edge: .trailing) {
            buildViewCommitsButton(tag)
                .tint(.indigo)
        }
        .contextMenu {
            buildViewCommitsButton(tag)
        }
        .accessibilityIdentifier("codeTag.row")
    }

    private func buildViewCommitsButton(_ tag: CodeTag) -> some View {
        StackTrackedButton(.tagCommits, on: .codeTags) {
            coordinator.navigateToCodeCommits(repository: state.repository, account: state.account, ref: .tag(tag.name))
        } label: {
            Label(CodeBrowsingCopy.viewCommits, systemImage: "clock.arrow.circlepath")
        }
    }
}
