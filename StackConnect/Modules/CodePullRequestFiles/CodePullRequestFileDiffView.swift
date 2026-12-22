import SwiftUI

// MARK: - Factory

@MainActor
struct CodePullRequestFileDiffViewFactory {
    /// The diff of `path`, one of `review`'s files.
    static func build(review: CodePullRequestReviewViewModel, path: String) -> some View {
        CodePullRequestFileDiffEntry(review: review, path: path)
    }
}

// MARK: - Entry

private struct CodePullRequestFileDiffEntry: View {
    @StateObject private var diff: CodeFileDiffViewModel
    @ObservedObject private var review: CodePullRequestReviewViewModel

    init(review: CodePullRequestReviewViewModel, path: String) {
        let state = review.uiState
        _diff = StateObject(wrappedValue: CodeFileDiffViewModel(pullRequest: state.detail, files: state.files, path: path,
                                                                repository: state.repository, account: state.account))
        self.review = review
    }

    var body: some View {
        CodePullRequestFileDiffView(diff: diff, review: review)
    }
}

// MARK: - View

/// One file's diff of a pull request (Files board): the commit diff's
/// pieces (header, toggles, previous / next with "n of N", the rows) with
/// the review on top: Viewed, "Tap a line to comment.", every line a button
/// opening the composer, threads and pending comments under their line,
/// "Comments Outside the Diff" first, and the pending comments bar.
struct CodePullRequestFileDiffView<Diff: CodeFileDiffViewModelProtocol, Review: CodePullRequestReviewViewModelProtocol>: View {

    @ObservedObject var diff: Diff
    @ObservedObject var review: Review
    @Environment(\.openURL) private var openURL
    /// This screen presents the review sheet it opened.
    @State private var presenterId = UUID()

    private var state: CodeFileDiffUiState { diff.uiState }
    private var reviewState: CodePullRequestReviewUiState { review.uiState }

    private var errorReportContext: ErrorReportContext {
        ErrorReportContext(screen: state.file?.fileName ?? state.subjectName, account: state.account,
                           appName: state.repository.fullPath)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let file = state.file {
                buildHeader(file)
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
                                     onPrevious: { diff.showPreviousFile() }, onNext: { diff.showNextFile() })
            }
        }
        // Before the bar: the toast sits above it, not over it.
        .toast(message: Binding(
            get: { reviewState.toast },
            set: { if $0 == nil { review.dismissToast() } }
        ))
        .safeAreaInset(edge: .bottom) {
            CodeReviewPendingBar(pendingCount: reviewState.pendingCount,
                                 onReview: reviewState.canReview
                                     ? { review.presentReview(from: presenterId, on: .codePullRequestFileDiff) }
                                     : nil)
        }
        .codeReviewSheet(review: review, presenterId: presenterId) { comment in
            // Another file of the pull request: shown here, without pushing.
            let path = comment.position.path
            guard state.file?.path != path else { return }
            Task {
                if await review.prepareFile(path) {
                    diff.setFiles(review.uiState.files)
                    diff.showFile(path: path)
                }
            }
        }
        .sheet(item: Binding(
            get: { reviewState.composer },
            set: { if $0 == nil, reviewState.composer != nil { review.cancelComposer() } }
        )) { composer in
            // Large only: at medium the buttons sit under the keyboard.
            CodeReviewComposerSheet(viewModel: review, composer: composer)
                .presentationDetents([.large])
        }
        .trackScreen(.codePullRequestFileDiff)
        .task(id: state.file?.path) { await diff.load() }
        .task {
            await review.load()
            await review.loadAllFiles()
        }
        .onChange(of: reviewState.files) { _, files in
            diff.setFiles(files)
        }
    }

    // MARK: - Header

    private func buildHeader(_ file: CodeFileChange) -> some View {
        CodeFileDiffHeader(
            file: file, additions: state.additions, deletions: state.deletions,
            wrapsLines: Binding(get: { state.wrapsLines }, set: { diff.setWrapsLines($0) }),
            showsOnlyChanges: Binding(get: { state.showsOnlyChanges }, set: { diff.setShowsOnlyChanges($0) }),
            togglesEnabled: state.lineRows != nil
        ) {
            Spacer(minLength: 8)
            buildViewedToggle(file)
        } footer: {
            if state.lineRows != nil {
                Text(CodeReviewCopy.tapLineHint)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("codeReview.tapLineHint")
            }
        }
    }

    private func buildViewedToggle(_ file: CodeFileChange) -> some View {
        let isViewed = reviewState.isViewed(file.path)
        return Toggle(isOn: Binding(
            get: { isViewed },
            set: { viewed in Task { await review.setViewed(viewed, path: file.path, on: .codePullRequestFileDiff) } }
        )) {
            Label(CodeReviewCopy.viewed, systemImage: isViewed ? "checkmark.circle.fill" : "circle")
        }
        .toggleStyle(.button)
        .buttonStyle(.bordered)
        .tint(isViewed ? StackDiffPalette.addedText : nil)
        .controlSize(.small)
        .font(.subheadline.weight(.semibold))
        .fixedSize()
        .accessibilityIdentifier("codeReview.viewed")
    }

    // MARK: - Content

    @ViewBuilder
    private func buildContent() -> some View {
        if let error = state.error {
            StackErrorContentView(message: error, reportContext: errorReportContext,
                                  onRetry: { Task { await diff.retry() } })
        } else if let content = state.content, let file = state.file {
            switch content {
            case .lines(let rows):
                buildLines(rows, file: file)
            default:
                CodeFileDiffMessage(content: content, state: state, openButton: .openPullRequest, screen: .codePullRequestFileDiff) { url in
                    openURL(url)
                }
            }
        } else {
            ProgressView()
        }
    }

    private func buildLines(_ rows: CodeDiffRows, file: CodeFileChange) -> some View {
        let annotations = reviewState.annotations(for: file, rows: rows)
        let interaction = CodeDiffRowInteraction(
            onSelect: { review.startComment(on: $0, in: file) },
            accessibilityLabel: { _, label in CodeReviewCopy.lineButton(label) },
            selectedRowId: reviewState.composer?.rowId
        )
        return StackDiffLinesView(
            rows: annotations.visibleRows(of: rows, onlyChanges: state.showsOnlyChanges),
            metrics: CodeDiffMetrics(numberDigits: rows.numberDigits),
            widestColumns: rows.widestColumns,
            wrapsLines: state.wrapsLines,
            interaction: interaction
        ) { width in
            if !annotations.outside.isEmpty {
                buildOutside(annotations.outside)
                    .frame(width: width, alignment: .leading)
            }
        } annotation: { row, width in
            let items = annotations.annotations(under: row)
            if !items.isEmpty {
                buildAnnotations(items, row: row)
                    .frame(width: width, alignment: .leading)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }

    private func buildOutside(_ items: [CodeReviewAnnotation]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(CodeReviewCopy.outsideDiff)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .accessibilityAddTraits(.isHeader)
            buildAnnotations(items, row: nil, showsLocation: true)
            Divider()
        }
        .accessibilityIdentifier("codeReview.outsideDiff")
    }

    private func buildAnnotations(_ items: [CodeReviewAnnotation], row: CodeDiffRow?, showsLocation: Bool = false) -> some View {
        CodeReviewAnnotationsView(
            annotations: items,
            showsLocation: showsLocation,
            onReply: { review.startReply(to: $0, row: row) },
            onEdit: { review.startEditing($0, row: row) },
            onDelete: { comment in Task { await review.deletePending(comment, on: .codePullRequestFileDiff) } }
        )
    }
}
