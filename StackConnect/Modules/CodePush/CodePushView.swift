import SwiftUI

// MARK: - Factory

@MainActor
struct CodePushViewFactory {
    static func build(reference: CodePushReference, repository: CodeRepository, account: AccountModel) -> some View {
        CodePushEntry(reference: reference, repository: repository, account: account)
    }
}

// MARK: - Entry

private struct CodePushEntry: View {
    @StateObject private var viewModel: CodePushViewModel

    init(reference: CodePushReference, repository: CodeRepository, account: AccountModel) {
        _viewModel = StateObject(wrappedValue: CodePushViewModel(reference: reference, repository: repository, account: account))
    }

    var body: some View {
        CodePushView(viewModel: viewModel)
    }
}

// MARK: - View

/// The commits of one push (Push board): the repository, "**who** pushed n
/// commits to **branch**", when and the range; the newest commit's CI with
/// "View Run"; the commits (a tap opens the commit detail); Compare on the
/// host with the line counts and the files changed.
struct CodePushView<ViewModel: CodePushViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: HomeCoordinator
    @Environment(\.openURL) private var openURL

    private var state: CodePushUiState { viewModel.uiState }
    private var repository: CodeRepository { state.repository }

    private var errorReportContext: ErrorReportContext {
        ErrorReportContext(screen: CodeFeedCopy.pushTitle, account: state.account, appName: repository.fullPath)
    }

    var body: some View {
        StackLoadableContent(
            isLoading: false,
            hasContent: state.detail != nil || state.error == nil,
            error: state.error,
            errorReportContext: errorReportContext,
            onRetry: { Task { await viewModel.refresh() } }
        ) {
            buildList()
        }
        .navigationTitle(CodeFeedCopy.pushTitle)
        .navigationBarTitleDisplayMode(.inline)
        .trackScreen(.codePush)
        .task { await viewModel.load() }
    }

    private func buildList() -> some View {
        List {
            buildHeaderSection()
            if state.detail == nil {
                Section {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                }
            } else {
                buildChecksSection()
                buildCommitsSection()
                buildCompareSection()
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { await viewModel.refresh() }
    }

    // MARK: - Header

    private func buildHeaderSection() -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: repository.fullPath)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text(state.headline)
                    .font(.title3)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("codePush.headline")
                if !state.subtitle.isEmpty {
                    Text(verbatim: state.subtitle)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: - CI

    @ViewBuilder
    private func buildChecksSection() -> some View {
        Section {
            if let checks = state.checks {
                StackChecksRow(status: checks.status, title: CodeFeedCopy.headCommitCI, summary: checks.summary, showsChevron: false)
                    .accessibilityIdentifier("codePush.checks")
                if let destination = state.checksDestination {
                    Button(destination == .runs ? CodeFeedCopy.viewRuns : CodeFeedCopy.viewRun) {
                        open(destination)
                    }
                    .accessibilityIdentifier("codePush.viewRun")
                }
            } else if state.hasLoadedChecks {
                Text(CodeFeedCopy.noCI)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("codePush.noChecks")
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private func open(_ destination: CodeCommitChecksDestination) {
        switch destination {
        case .run(let run):
            coordinator.navigateToPipelineRunDetail(run: run, repository: repository, account: state.account)
        case .runs:
            coordinator.navigateToCodeRuns(repository: repository, account: state.account, scope: state.runsScope)
        case .web(let url):
            openURL(url)
        }
    }

    // MARK: - Commits

    private func buildCommitsSection() -> some View {
        Section {
            ForEach(state.commits) { commit in
                CodeCommitButton(
                    commit: commit, repository: repository, account: state.account, branch: state.reference.branch,
                    ci: state.ci(of: commit),
                    time: commit.date?.formatted(.relative(presentation: .named).locale(.app)),
                    screen: .codePush
                )
                .accessibilityIdentifier("codePush.commit.\(commit.sha)")
            }
        } header: {
            Text(verbatim: "\(CodeFeedCopy.commits) · \(state.commitCount ?? state.commits.count)")
        } footer: {
            Text(CodeFeedCopy.commitsFooter)
        }
    }

    // MARK: - Compare

    @ViewBuilder
    private func buildCompareSection() -> some View {
        if let url = state.compareURL, let range = state.range {
            Section {
                StackTrackedButton(.pushCompare, on: .codePush) {
                    openURL(url)
                } label: {
                    HStack(spacing: 12) {
                        Text(verbatim: CodeFeedCopy.compare(range))
                            .font(.body.monospacedDigit())
                        Spacer(minLength: 8)
                        if let additions = state.detail?.additions, let deletions = state.detail?.deletions {
                            StackLineCounts(additions: additions, deletions: deletions, font: .subheadline)
                        }
                        Image(systemName: "arrow.up.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .foregroundStyle(.primary)
                .accessibilityIdentifier("codePush.compare")
            } footer: {
                if let files = state.detail?.changedFiles {
                    Text(CodeFeedCopy.filesChanged(files))
                }
            }
        }
    }
}
