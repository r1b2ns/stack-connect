import SwiftUI

// MARK: - Factory

@MainActor
struct CodePullRequestFilesViewFactory {
    /// `review` is the pull request detail's review state (shared with the
    /// diffs).
    static func build(review: CodePullRequestReviewViewModel) -> some View {
        CodePullRequestFilesEntry(review: review)
    }
}

// MARK: - Entry

/// Opens a file's diff with the same review state.
private struct CodePullRequestFilesEntry: View {
    let review: CodePullRequestReviewViewModel
    @EnvironmentObject private var coordinator: HomeCoordinator

    var body: some View {
        CodePullRequestFilesView(viewModel: review) { path in
            coordinator.navigateToCodePullRequestFileDiff(review: review, path: path)
        }
    }
}

// MARK: - View

/// A pull request's changed files (Files board), 100 at a time: kind, name,
/// comment threads and pending comments, +/−, the viewed mark (a swipe
/// toggles it) and "1 of 4 viewed". A file opens its diff; the bottom bar
/// counts the pending comments and opens the review sheet (open pull
/// requests).
struct CodePullRequestFilesView<ViewModel: CodePullRequestReviewViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    /// A file was tapped: its diff (by path).
    let onOpenFile: (String) -> Void

    /// This screen presents the review sheet it opened.
    @State private var presenterId = UUID()

    private var state: CodePullRequestReviewUiState { viewModel.uiState }

    private var errorReportContext: ErrorReportContext {
        ErrorReportContext(screen: state.repository.host.pullRequestReference(state.detail.number), account: state.account,
                           appName: state.repository.fullPath)
    }

    var body: some View {
        StackLoadableContent(
            isLoading: !state.hasLoadedFiles || (state.isLoadingFiles && state.files.isEmpty),
            hasContent: !state.files.isEmpty,
            error: state.filesError,
            errorReportContext: errorReportContext,
            onRetry: { Task { await viewModel.refresh() } }
        ) {
            buildList()
        }
        .navigationTitle(CodePullRequestCopy.filesChanged)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            CodeReviewPendingBar(pendingCount: state.pendingCount,
                                 onReview: state.canReview
                                     ? { viewModel.presentReview(from: presenterId, on: .codePullRequestFiles) }
                                     : nil)
        }
        .codeReviewSheet(review: viewModel, presenterId: presenterId) { comment in
            let path = comment.position.path
            Task {
                if await viewModel.prepareFile(path) { onOpenFile(path) }
            }
        }
        .trackScreen(.codePullRequestFiles)
        .task { await viewModel.load() }
    }

    private func buildList() -> some View {
        List {
            Section {
                if state.files.isEmpty {
                    Text(CodeReviewCopy.noFiles)
                        .foregroundStyle(.secondary)
                }
                ForEach(state.files) { file in
                    buildRow(file)
                }
                if state.hasMoreFiles {
                    buildMoreRow()
                }
            } header: {
                if !state.files.isEmpty {
                    Text(CodeReviewCopy.viewedCount(state.viewedCount, of: state.fileCount))
                        .accessibilityIdentifier("codePullRequestFiles.viewedCount")
                }
            }
            if let error = state.filesError, !state.files.isEmpty {
                StackInlineErrorSection(message: error, reportContext: errorReportContext)
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { await viewModel.refresh() }
        .accessibilityIdentifier("codePullRequestFiles.list")
    }

    private func buildRow(_ file: CodeFileChange) -> some View {
        let isViewed = state.isViewed(file.path)
        return StackTrackedButton(.openFile, on: .codePullRequestFiles) {
            onOpenFile(file.path)
        } label: {
            CodeFileChangeRow(file: file, showsLineCounts: state.showsLineCounts,
                              commentCount: state.threads(on: file.path).count,
                              pendingCount: state.pendingComments(on: file.path).count,
                              isViewed: isViewed)
        }
        .foregroundStyle(.primary)
        .swipeActions(edge: .leading) {
            Button {
                Task { await viewModel.setViewed(!isViewed, path: file.path, on: .codePullRequestFiles) }
            } label: {
                Label(isViewed ? CodeReviewCopy.markNotViewed : CodeReviewCopy.markViewed,
                      systemImage: isViewed ? "circle" : "checkmark.circle")
            }
            .tint(isViewed ? .gray : .green)
        }
        .accessibilityAction(named: isViewed ? CodeReviewCopy.markNotViewed : CodeReviewCopy.markViewed) {
            Task { await viewModel.setViewed(!isViewed, path: file.path, on: .codePullRequestFiles) }
        }
        .accessibilityIdentifier("codePullRequestFiles.file")
    }

    private func buildMoreRow() -> some View {
        HStack {
            Spacer()
            ProgressView()
            Spacer()
        }
        .task { await viewModel.loadMoreFiles() }
    }
}
