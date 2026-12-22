import SwiftUI

// MARK: - Factory

@MainActor
struct CodeFileDiffViewFactory {
    static func build(commit: CodeCommitDetail, path: String, repository: CodeRepository, account: AccountModel) -> some View {
        CodeFileDiffEntry(commit: commit, path: path, repository: repository, account: account)
    }
}

// MARK: - Entry

private struct CodeFileDiffEntry: View {
    @StateObject private var viewModel: CodeFileDiffViewModel

    init(commit: CodeCommitDetail, path: String, repository: CodeRepository, account: AccountModel) {
        _viewModel = StateObject(wrappedValue: CodeFileDiffViewModel(commit: commit, path: path, repository: repository, account: account))
    }

    var body: some View {
        CodeFileDiffView(viewModel: viewModel)
    }
}

// MARK: - View

/// One file's diff of a commit (Diff board): kind, directory and +/−,
/// previous / next file with "n of N", the "Wrap Lines" and "Only Changes"
/// toggles, and the hunks with old / new line numbers. Binary, too large and
/// unchanged files say so (the first two with "Open on …"). A pull
/// request's diff (`CodePullRequestFileDiffView`) is built from the same
/// pieces, with line comments on top.
struct CodeFileDiffView<ViewModel: CodeFileDiffViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @Environment(\.openURL) private var openURL

    private var state: CodeFileDiffUiState { viewModel.uiState }

    private var errorReportContext: ErrorReportContext {
        ErrorReportContext(screen: state.file?.fileName ?? state.subjectName, account: state.account,
                           appName: state.repository.fullPath)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let file = state.file {
                CodeFileDiffHeader(file: file, additions: state.additions, deletions: state.deletions,
                                   wrapsLines: Binding(get: { state.wrapsLines }, set: { viewModel.setWrapsLines($0) }),
                                   showsOnlyChanges: Binding(get: { state.showsOnlyChanges }, set: { viewModel.setShowsOnlyChanges($0) }),
                                   togglesEnabled: state.lineRows != nil)
            }
            buildContent()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(Text(verbatim: state.file?.fileName ?? ""))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if state.canSwitchFiles {
                CodeFileDiffSwitcher(position: state.position, total: state.files.count,
                                     onPrevious: { viewModel.showPreviousFile() }, onNext: { viewModel.showNextFile() })
            }
        }
        .trackScreen(.codeFileDiff)
        .task(id: state.file?.path) { await viewModel.load() }
    }

    // MARK: - Content

    @ViewBuilder
    private func buildContent() -> some View {
        if let error = state.error {
            StackErrorContentView(message: error, reportContext: errorReportContext,
                                  onRetry: { Task { await viewModel.retry() } })
        } else if let content = state.content {
            switch content {
            case .lines(let rows):
                StackDiffLinesView(rows: state.rows, metrics: CodeDiffMetrics(numberDigits: rows.numberDigits),
                                  widestColumns: rows.widestColumns, wrapsLines: state.wrapsLines)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
            default:
                CodeFileDiffMessage(content: content, state: state, openButton: .openCommit, screen: .codeFileDiff) { url in
                    openURL(url)
                }
            }
        } else {
            ProgressView()
        }
    }
}

// MARK: - Header

/// The diff's header: kind badge, +/− and directory (an `accessory` at the
/// end of that line: the pull request diff's Viewed toggle), "Renamed from
/// …", the "Wrap Lines" / "Only Changes" toggles and an optional `footer`
/// (the pull request diff's "Tap a line to comment.").
struct CodeFileDiffHeader<Accessory: View, Footer: View>: View {

    let file: CodeFileChange
    let additions: Int?
    let deletions: Int?
    @Binding var wrapsLines: Bool
    @Binding var showsOnlyChanges: Bool
    /// The toggles only work on lines (not on a binary file, an error…).
    let togglesEnabled: Bool
    @ViewBuilder var accessory: () -> Accessory
    @ViewBuilder var footer: () -> Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                StackFileChangeBadge(kind: file.kind)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
                if let additions, let deletions {
                    StackLineCounts(additions: additions, deletions: deletions, font: .footnote.weight(.semibold))
                }
                if !file.directory.isEmpty {
                    Text(verbatim: file.directory)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                accessory()
            }
            if file.kind == .renamed, let previousPath = file.previousPath {
                Text(CodeBrowsingCopy.renamedFrom(previousPath))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            buildToggles()
            footer()
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private func buildToggles() -> some View {
        HStack(spacing: 8) {
            Toggle(CodeBrowsingCopy.wrapLines, isOn: $wrapsLines)
                .accessibilityIdentifier("codeFileDiff.wrapLines")
            Toggle(CodeBrowsingCopy.onlyChanges, isOn: $showsOnlyChanges)
                .accessibilityIdentifier("codeFileDiff.onlyChanges")
        }
        .toggleStyle(.button)
        .buttonStyle(.bordered)
        .controlSize(.small)
        .font(.subheadline.weight(.semibold))
        .disabled(!togglesEnabled)
    }
}

extension CodeFileDiffHeader where Accessory == EmptyView, Footer == EmptyView {

    /// A commit's header: nothing after the directory, nothing under the
    /// toggles.
    init(file: CodeFileChange, additions: Int?, deletions: Int?, wrapsLines: Binding<Bool>, showsOnlyChanges: Binding<Bool>,
         togglesEnabled: Bool) {
        self.init(file: file, additions: additions, deletions: deletions, wrapsLines: wrapsLines, showsOnlyChanges: showsOnlyChanges,
                  togglesEnabled: togglesEnabled, accessory: { EmptyView() }, footer: { EmptyView() })
    }
}

// MARK: - File switcher

/// Previous / "n of N" / next in the toolbar.
struct CodeFileDiffSwitcher: ToolbarContent {

    let position: Int
    let total: Int
    let onPrevious: () -> Void
    let onNext: () -> Void

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button(action: onPrevious) {
                Image(systemName: "chevron.up")
            }
            .accessibilityLabel(CodeBrowsingCopy.previousFile)
            .accessibilityIdentifier("codeFileDiff.previous")

            Text(verbatim: CodeBrowsingCopy.position(position, of: total))
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .fixedSize()
                .accessibilityIdentifier("codeFileDiff.position")

            Button(action: onNext) {
                Image(systemName: "chevron.down")
            }
            .accessibilityLabel(CodeBrowsingCopy.nextFile)
            .accessibilityIdentifier("codeFileDiff.next")
        }
    }
}

// MARK: - Messages

/// A file without lines to show: binary and too large ones with "Open on
/// …" (`openButton`, tracked on `screen`), unchanged ones without.
struct CodeFileDiffMessage: View {

    let content: CodeFileDiffContent
    let state: CodeFileDiffUiState
    let openButton: AnalyticsButton
    let screen: AnalyticsScreen
    let open: (URL) -> Void

    var body: some View {
        switch content {
        case .binary:
            buildMessage(CodeBrowsingCopy.binary, systemImage: "doc.richtext", opensHost: true)
        case .tooLarge:
            buildMessage(CodeBrowsingCopy.tooLarge, systemImage: "doc.text.magnifyingglass", opensHost: true)
        case .noChanges, .lines:
            buildMessage(state.file?.kind == .renamed ? CodeBrowsingCopy.contentUnchanged : CodeBrowsingCopy.noChanges,
                         systemImage: "equal.circle", opensHost: false)
        }
    }

    private func buildMessage(_ message: String, systemImage: String, opensHost: Bool) -> some View {
        ContentUnavailableView {
            Label {
                Text(verbatim: state.file?.fileName ?? "")
            } icon: {
                Image(systemName: systemImage)
            }
        } description: {
            Text(message)
        } actions: {
            if opensHost, let url = state.webURL {
                StackTrackedButton(openButton, on: screen) {
                    open(url)
                } label: {
                    Text(CodeBrowsingCopy.openOn(state.repository.host))
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("codeFileDiff.openOnHost")
            }
        }
    }
}
