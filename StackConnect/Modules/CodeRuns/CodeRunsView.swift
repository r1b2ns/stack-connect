import SwiftUI

// MARK: - Factory

@MainActor
struct CodeRunsViewFactory {
    /// `filter`: the chip it opens on (the Feed's "CI failed": Failed).
    static func build(repository: CodeRepository, account: AccountModel, scope: CodeRunsScope,
                      filter: CodeRunsFilter = .all) -> some View {
        CodeRunsEntry(repository: repository, account: account, scope: scope, filter: filter)
    }
}

// MARK: - Entry

private struct CodeRunsEntry: View {
    @StateObject private var viewModel: CodeRunsViewModel

    init(repository: CodeRepository, account: AccountModel, scope: CodeRunsScope, filter: CodeRunsFilter) {
        _viewModel = StateObject(wrappedValue: CodeRunsViewModel(repository: repository, account: account, scope: scope,
                                                                 initialFilter: filter))
    }

    var body: some View {
        CodeRunsView(viewModel: viewModel)
    }
}

// MARK: - View

/// A repository's CI runs (plan `code-navigation.md`, phase 4, Runs board):
/// filter chips All / Failed / Running / Mine, the branch and commit the
/// list is scoped to, the runs newest first (more pages as the end shows); a
/// run opens its detail. Titled with the host's word ("Runs" on GitHub,
/// "Pipelines" on GitLab and Azure DevOps).
///
/// With `codeHostCIWrites` (phase 5): a "Run" toolbar button opening the run
/// sheet (`CodeRunWorkflow`); a run started shows a toast and tops the list.
struct CodeRunsView<ViewModel: CodeRunsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: HomeCoordinator

    private var state: CodeRunsUiState { viewModel.uiState }
    private var title: String { state.repository.host.runsTitle }

    private var errorReportContext: ErrorReportContext {
        ErrorReportContext(screen: title, account: state.account, appName: state.repository.fullPath)
    }

    var body: some View {
        List {
            buildScopeSection()
            buildFilterSection()
            buildRunsContent()
            buildPagingSection()
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .trackScreen(.codeRuns)
        // Every appearance: back from a run detail, the statuses are read
        // again without a loading state.
        .task { await viewModel.appear() }
        .refreshable { await viewModel.refresh() }
        .toolbar { buildToolbar() }
        .sheet(isPresented: Binding(
            get: { state.isShowingRunSheet },
            set: { if !$0 { viewModel.closeRunSheet() } }
        ), onDismiss: { viewModel.runSheetDidDismiss() }) {
            buildRunSheet()
        }
        .codeCIActions(viewModel.ciActions)
    }

    // MARK: - Run

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        if viewModel.ciActions.state.isEnabled, state.runRef != nil {
            ToolbarItem(placement: .primaryAction) {
                StackTrackedButton(.runWorkflow, on: .codeRuns) {
                    viewModel.requestRunWorkflow()
                } label: {
                    Label(CodeRunWorkflowCopy.runButton, systemImage: "play.fill")
                        .labelStyle(.titleAndIcon)
                }
                .disabled(viewModel.ciActions.state.isPerforming)
                .accessibilityIdentifier("codeRuns.runWorkflow")
            }
        }
    }

    @ViewBuilder
    private func buildRunSheet() -> some View {
        if let ref = state.runRef {
            CodeRunWorkflowViewFactory.build(
                repository: state.repository,
                account: state.account,
                ref: ref,
                runner: viewModel.ciActions.runner,
                onFinish: { outcome, workflow in
                    Task { await viewModel.runSheetFinished(outcome, workflow: workflow) }
                },
                onCancel: { viewModel.closeRunSheet() }
            )
            .stackFormSheet()
        }
    }

    // MARK: - Scope and filters

    @ViewBuilder
    private func buildScopeSection() -> some View {
        if !state.scope.isEmpty {
            Section {
                HStack(spacing: 8) {
                    if let ref = state.scope.ref {
                        StackChip(title: ref.name, systemImage: ref.isTag ? "tag" : "arrow.triangle.branch")
                            .accessibilityLabel(ref.isTag ? CodeBrowsingCopy.tag(ref.name) : CodeBrowsingCopy.branchScope(ref.name))
                    }
                    if let sha = state.shortSHA {
                        StackChip(title: sha, systemImage: "number", isMonospaced: true)
                            .accessibilityLabel(CodeBrowsingCopy.commitScope(sha))
                    }
                    Spacer(minLength: 0)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("codeRuns.scope")
            }
        }
    }

    private func buildFilterSection() -> some View {
        Section {
            StackFilterChips(
                items: CodeRunsFilter.allCases,
                selection: state.filter,
                title: CodeBrowsingCopy.runsFilterTitle,
                onSelect: { filter in Task { await viewModel.setFilter(filter) } }
            )
            .accessibilityIdentifier("codeRuns.filters")
        }
    }

    // MARK: - Runs

    @ViewBuilder
    private func buildRunsContent() -> some View {
        if let error = state.error, state.runs.isEmpty {
            StackInlineErrorSection(message: error, reportContext: errorReportContext)
            Section {
                // `refresh()` tracks the reload.
                Button {
                    Task { await viewModel.refresh() }
                } label: {
                    Text(CodeBrowsingCopy.retry)
                }
                .accessibilityIdentifier("codeRuns.retry")
            }
        } else if state.runs.isEmpty, state.isLoading || !state.hasLoaded {
            Section {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        } else if state.runs.isEmpty {
            Section {
                Text(CodeBrowsingCopy.noRuns(filtered: state.filter != .all || !state.scope.isEmpty))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("codeRuns.empty")
            }
        } else {
            Section {
                ForEach(state.runs) { run in
                    StackTrackedButton(.codeRun, on: .codeRuns) {
                        coordinator.navigateToPipelineRunDetail(run: run, repository: state.repository, account: state.account)
                    } label: {
                        CodeRunRow(run: run, host: state.repository.host, showsBranch: state.scope.branch == nil)
                    }
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("codeRuns.run.\(run.id)")
                    .task { await viewModel.loadMoreIfNeeded(after: run) }
                }
            }
        }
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
                StackTrackedButton(.loadMore, on: .codeRuns) {
                    Task { await viewModel.loadMore() }
                } label: {
                    Text(CodeBrowsingCopy.retry)
                }
                .accessibilityIdentifier("codeRuns.retryMore")
            }
        } else if state.runs.isEmpty, state.hasMore, !state.isLoading {
            // A commit's runs are picked on device (Azure DevOps): none in
            // the pages read so far, older pages may still have some.
            Section {
                StackTrackedButton(.loadMore, on: .codeRuns) {
                    Task { await viewModel.loadMore() }
                } label: {
                    Text(CodeBrowsingCopy.loadMore)
                }
                .accessibilityIdentifier("codeRuns.loadMore")
            }
        }
    }
}
