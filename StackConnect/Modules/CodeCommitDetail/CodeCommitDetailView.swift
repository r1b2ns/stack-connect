import SwiftUI

// MARK: - Factory

@MainActor
struct CodeCommitDetailViewFactory {
    static func build(commit: CodeCommit, repository: CodeRepository, account: AccountModel, branch: String?) -> some View {
        CodeCommitDetailEntry(commit: commit, repository: repository, account: account, branch: branch)
    }
}

// MARK: - Entry

private struct CodeCommitDetailEntry: View {
    @StateObject private var viewModel: CodeCommitDetailViewModel

    init(commit: CodeCommit, repository: CodeRepository, account: AccountModel, branch: String?) {
        _viewModel = StateObject(wrappedValue: CodeCommitDetailViewModel(commit: commit, repository: repository,
                                                                         account: account, branch: branch))
    }

    var body: some View {
        CodeCommitDetailView(viewModel: viewModel)
    }
}

// MARK: - View

/// One commit (CommitDetail board): message, author, copy SHA, branch and
/// parent chips, the checks card, and the changed files, each opening its
/// diff. Pushed by `CodeCommitButton` (repository home, Commits) while
/// `codeBrowsing` is ON.
struct CodeCommitDetailView<ViewModel: CodeCommitDetailViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: HomeCoordinator
    @Environment(\.openURL) private var openURL

    private var state: CodeCommitDetailUiState { viewModel.uiState }
    private var repository: CodeRepository { state.repository }

    private var errorReportContext: ErrorReportContext {
        ErrorReportContext(screen: state.shortSHA, account: state.account, appName: repository.fullPath)
    }

    var body: some View {
        // The header (from the row tapped) shows while the detail loads; the
        // full-screen error only when the commit itself couldn't be read.
        StackLoadableContent(
            isLoading: false,
            hasContent: state.detail != nil || state.error == nil,
            error: state.error,
            errorReportContext: errorReportContext,
            onRetry: { Task { await viewModel.refresh() } }
        ) {
            buildList()
        }
        .navigationTitle(Text(verbatim: state.shortSHA))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { buildToolbar() }
        .trackScreen(.codeCommitDetail)
        .task { await viewModel.load() }
    }

    private func buildList() -> some View {
        List {
            buildHeaderSection()
            if let error = state.error, state.detail != nil {
                StackInlineErrorSection(message: error, reportContext: errorReportContext)
            }
            buildChecksSection()
            buildFilesSection()
        }
        .listStyle(.insetGrouped)
        .refreshable { await viewModel.refresh() }
    }

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if let url = state.webURL {
                StackTrackedButton(.openCommit, on: .codeCommitDetail) {
                    openURL(url)
                } label: {
                    Image(systemName: "arrow.up.right.square")
                }
                .accessibilityLabel(CodeBrowsingCopy.openOn(repository.host))
                .accessibilityIdentifier("codeCommitDetail.openOnHost")
            }
        }
    }

    // MARK: - Header

    private func buildHeaderSection() -> some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: state.title)
                    .font(.title3.bold())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let message = state.message {
                    Text(verbatim: message)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                buildAuthorRow()
                buildChips()
            }
            .padding(.vertical, 4)
        }
    }

    private func buildAuthorRow() -> some View {
        HStack(spacing: 10) {
            StackAvatar(initials: CodeCommitRow.initials(of: state.author), tint: CodeCommitRow.tint(of: state.author),
                        size: 30, placeholderSymbol: "person.fill")
            buildAuthorText()
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            StackCopyPillButton(value: state.shortSHA, copiedTitle: CodeBrowsingCopy.copied, isCopied: state.isSHACopied,
                                accessibilityLabel: CodeBrowsingCopy.copySHA) {
                viewModel.copySHA()
            }
            .accessibilityIdentifier("codeCommitDetail.copySHA")
        }
    }

    /// "**r1b2ns** · 30 min ago".
    private func buildAuthorText() -> Text {
        var text = Text(verbatim: state.author ?? "").bold().foregroundColor(.primary)
        if let date = state.date {
            let when = Self.formatted(date)
            text = state.author == nil ? Text(verbatim: when) : text + Text(verbatim: " · \(when)")
        }
        return text
    }

    @ViewBuilder
    private func buildChips() -> some View {
        if state.branch != nil || !state.parentShortSHAs.isEmpty {
            StackFlowLayout(spacing: 6, lineSpacing: 6) {
                if let branch = state.branch {
                    StackChip(title: branch, systemImage: "arrow.triangle.branch")
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(CodeBrowsingCopy.branch(branch))
                }
                ForEach(state.parentShortSHAs, id: \.self) { parent in
                    StackChip(title: CodeBrowsingCopy.parent(parent))
                }
            }
        }
    }

    // MARK: - Checks

    @ViewBuilder
    private func buildChecksSection() -> some View {
        if let checks = state.checks {
            Section {
                if let destination = state.checksDestination {
                    StackTrackedButton(.commitChecks, on: .codeCommitDetail) {
                        open(destination)
                    } label: {
                        buildChecksRow(checks, showsChevron: true)
                    }
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("codeCommitDetail.checks")
                } else {
                    buildChecksRow(checks, showsChevron: false)
                        .accessibilityIdentifier("codeCommitDetail.checks")
                }
            }
        }
    }

    private func buildChecksRow(_ checks: CodeCommitChecks, showsChevron: Bool) -> some View {
        HStack(spacing: 12) {
            StackPipelineStatusIcon(status: checks.status)
            VStack(alignment: .leading, spacing: 2) {
                Text(CodeBrowsingCopy.checks)
                    .font(.subheadline.weight(.semibold))
                Text(verbatim: Self.summary(of: checks))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            Spacer(minLength: 8)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// "Build & Test: Running · UI Tests: Failed", or the status alone.
    static func summary(of checks: CodeCommitChecks) -> String {
        guard !checks.runs.isEmpty else { return checks.status.title }
        return checks.runs
            .map { "\($0.name ?? PipelineRunDetailCopy.untitled): \($0.status.title)" }
            .joined(separator: " · ")
    }

    private func open(_ destination: CodeCommitChecksDestination) {
        switch destination {
        case .run(let run):
            coordinator.navigateToPipelineRunDetail(run: run, repository: repository, account: state.account)
        case .runs:
            coordinator.navigateToCodeRuns(repository: repository, account: state.account,
                                           scope: CodeRunsScope(branch: state.branch, commitSHA: state.sha))
        case .web(let url):
            openURL(url)
        }
    }

    // MARK: - Files

    @ViewBuilder
    private func buildFilesSection() -> some View {
        if let detail = state.detail {
            Section {
                if detail.files.isEmpty {
                    Text(CodeBrowsingCopy.noFiles)
                        .foregroundStyle(.secondary)
                }
                ForEach(detail.files) { file in
                    StackTrackedButton(.openFile, on: .codeCommitDetail) {
                        coordinator.navigateToCodeFileDiff(commit: detail, file: file, repository: repository, account: state.account)
                    } label: {
                        CodeFileChangeRow(file: file, showsLineCounts: state.showsLineCounts)
                    }
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("codeCommitDetail.file")
                }
            } header: {
                if !detail.files.isEmpty {
                    HStack(alignment: .firstTextBaseline) {
                        Text(CodeBrowsingCopy.filesChanged(detail.files.count))
                        Spacer(minLength: 8)
                        if state.showsLineCounts {
                            StackLineCounts(additions: detail.additions, deletions: detail.deletions, font: .footnote.weight(.semibold))
                                .textCase(nil)
                        }
                    }
                }
            } footer: {
                if detail.filesTruncated {
                    Text(CodeBrowsingCopy.filesTruncated(repository.host))
                }
            }
        } else if state.isLoading || !state.hasLoaded {
            Section {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: - Formatting

    /// Today: "30 min ago"; earlier: "Dec 6, 2026 at 18:42".
    private static func formatted(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) {
            return date.formatted(.relative(presentation: .named))
        }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}
