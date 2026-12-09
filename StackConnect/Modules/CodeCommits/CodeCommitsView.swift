import SwiftUI

// MARK: - Factory

@MainActor
struct CodeCommitsViewFactory {
    static func build(repository: CodeRepository, account: AccountModel, ref: CodeRef) -> some View {
        CodeCommitsEntry(repository: repository, account: account, ref: ref)
    }
}

// MARK: - Entry

private struct CodeCommitsEntry: View {
    @StateObject private var viewModel: CodeCommitsViewModel

    init(repository: CodeRepository, account: AccountModel, ref: CodeRef) {
        _viewModel = StateObject(wrappedValue: CodeCommitsViewModel(repository: repository, account: account, ref: ref))
    }

    var body: some View {
        CodeCommitsView(viewModel: viewModel)
    }
}

// MARK: - View

/// The commits of a branch or tag (Commits board): grouped by day, each with
/// its author, short SHA, time and CI; more pages load as the end of the list
/// shows. Pushed from the repository home ("See All", Commits), from Branches
/// and from Tags ("View Commits").
struct CodeCommitsView<ViewModel: CodeCommitsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: HomeCoordinator

    private var state: CodeCommitsUiState { viewModel.uiState }

    private var errorReportContext: ErrorReportContext {
        ErrorReportContext(screen: CodeBrowsingCopy.commits, account: state.account, appName: state.repository.fullPath)
    }

    var body: some View {
        StackLoadableContent(
            isLoading: state.isLoading,
            hasContent: !state.commits.isEmpty,
            error: state.error,
            errorReportContext: errorReportContext,
            onRetry: { Task { await viewModel.refresh() } }
        ) {
            buildList()
        }
        .navigationTitle(CodeBrowsingCopy.commits)
        .navigationBarTitleDisplayMode(.inline)
        .trackScreen(.codeCommits)
        .task { await viewModel.load() }
    }

    private func buildList() -> some View {
        List {
            buildBranchSection()
            if let error = state.error {
                StackInlineErrorSection(message: error, reportContext: errorReportContext)
            }
            if state.commits.isEmpty, state.hasLoaded {
                Section {
                    Text(CodeBrowsingCopy.noCommits)
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(state.days) { day in
                Section {
                    ForEach(day.commits) { commit in
                        CodeCommitButton(commit: commit, repository: state.repository, account: state.account, branch: state.ref.branchName,
                                         ci: state.ci(of: commit), time: time(of: commit), screen: .codeCommits)
                            .task { await viewModel.loadMoreIfNeeded(after: commit) }
                    }
                } header: {
                    if let date = day.day {
                        Text(StackDayTitle.title(date, calendar: state.calendar))
                    }
                }
            }
            buildPagingSection()
        }
        .listStyle(.insetGrouped)
        .refreshable { await viewModel.refresh() }
    }

    /// The branch or tag these commits are of, and its CI runs in a card of
    /// their own.
    @ViewBuilder
    private func buildBranchSection() -> some View {
        Section {
            Label {
                Text(verbatim: state.ref.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .accessibilityLabel(state.ref.isTag ? CodeBrowsingCopy.tag(state.ref.name) : state.ref.name)
            } icon: {
                Image(systemName: state.ref.isTag ? "tag" : "arrow.triangle.branch")
                    .foregroundStyle(.secondary)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
            .accessibilityIdentifier("codeCommits.branch")
        }
        .listSectionSpacing(.compact)
        Section {
            StackTrackedButton(.branchRuns, on: .codeCommits) {
                coordinator.navigateToCodeRuns(repository: state.repository, account: state.account,
                                               scope: CodeRunsScope(ref: state.ref))
            } label: {
                StackListRow(icon: "play.circle", iconColor: .blue, title: state.repository.host.refRunsTitle(state.ref.kind))
                    .contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("codeCommits.branchRuns")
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
                StackTrackedButton(.loadMore, on: .codeCommits) {
                    Task { await viewModel.loadMore() }
                } label: {
                    Text(CodeBrowsingCopy.retry)
                }
                .accessibilityIdentifier("codeCommits.retryMore")
            }
        }
    }

    /// Today: "30 min ago"; other days (under their header): "18:42".
    private func time(of commit: CodeCommit) -> String? {
        guard let date = commit.date else { return nil }
        if state.calendar.isDateInToday(date) {
            return date.formatted(.relative(presentation: .named).locale(.app))
        }
        return date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: .app))
    }
}
