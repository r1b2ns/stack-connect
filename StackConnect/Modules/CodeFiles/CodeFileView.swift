import SwiftUI

// MARK: - Factory

@MainActor
struct CodeFileViewFactory {
    static func build(repository: CodeRepository, account: AccountModel, ref: CodeRef, path: String) -> some View {
        CodeFileEntry(repository: repository, account: account, ref: ref, path: path)
    }
}

// MARK: - Entry

private struct CodeFileEntry: View {
    @StateObject private var viewModel: CodeFileViewModel

    init(repository: CodeRepository, account: AccountModel, ref: CodeRef, path: String) {
        _viewModel = StateObject(wrappedValue: CodeFileViewModel(repository: repository, account: account, ref: ref, path: path))
    }

    var body: some View {
        CodeFileView(viewModel: viewModel)
    }
}

// MARK: - View

/// One file of the code browser: its text, monospaced with line numbers and
/// scrolling sideways for long lines; a binary or too large file says so
/// and links to the host.
struct CodeFileView<ViewModel: CodeFileViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel

    private var state: CodeFileUiState { viewModel.uiState }

    private var errorReportContext: ErrorReportContext {
        ErrorReportContext(screen: CodeFilesCopy.code, account: state.account, appName: state.repository.fullPath)
    }

    var body: some View {
        StackLoadableContent(
            isLoading: state.isLoading,
            hasContent: state.content != nil,
            error: state.error,
            errorReportContext: errorReportContext,
            onRetry: { Task { await viewModel.refresh() } }
        ) {
            buildContent()
        }
        .navigationTitle(state.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { buildToolbar() }
        .trackScreen(.codeFile)
        .task { await viewModel.load() }
    }

    @ViewBuilder
    private func buildContent() -> some View {
        switch state.content?.body {
        case .text(let text)?:
            if state.isMarkdown {
                buildMarkdown(text)
            } else {
                buildText(state.lines)
            }
        case .binary?:
            buildUnavailable(title: CodeFilesCopy.binaryTitle, systemImage: "doc.questionmark")
        case .tooLarge?:
            buildUnavailable(title: CodeFilesCopy.tooLargeTitle, systemImage: "doc.badge.ellipsis")
        case nil:
            // Before the first load: a real view, so `.task` runs.
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Text

    /// Line numbers in a gutter, then the lines, unwrapped: two text
    /// blocks of the same monospaced font side by side, so every number
    /// stays level with its line however long it is. Both axes scroll; the
    /// text starts at the top leading corner.
    private func buildText(_ lines: [String]) -> some View {
        let gutterDigits = max(String(lines.count).count, 2)
        let numbers = (1...max(lines.count, 1)).map { String($0).leftPadded(to: gutterDigits) }.joined(separator: "\n")
        return GeometryReader { geometry in
            ScrollView([.vertical, .horizontal]) {
                HStack(alignment: .top, spacing: 12) {
                    Text(verbatim: numbers)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.trailing)
                        .accessibilityHidden(true)
                    Text(verbatim: lines.joined(separator: "\n"))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("codeFile.lines")
                }
                .font(.footnote.monospaced())
                .lineSpacing(2)
                .fixedSize()
                .padding(12)
                .frame(minWidth: geometry.size.width, minHeight: geometry.size.height, alignment: .topLeading)
            }
        }
        .background(Color(.secondarySystemBackground))
        .accessibilityIdentifier("codeFile.text")
    }

    // MARK: Markdown

    /// A Markdown file rendered like the README (relative images at this
    /// file's ref).
    private func buildMarkdown(_ text: String) -> some View {
        ScrollView {
            CodeRepositoryMarkdown(markdown: text, repository: state.repository, documentPath: state.path, ref: state.ref,
                                   account: state.account, font: .body, scale: .document)
                .textSelection(.enabled)
                .padding()
                .accessibilityIdentifier("codeFile.markdown")
        }
        .background(Color(.systemBackground))
    }

    // MARK: Unavailable

    private func buildUnavailable(title: String, systemImage: String) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(CodeFilesCopy.previewMessage(state.repository.host))
        } actions: {
            if let url = state.webURL {
                Link(destination: url) {
                    Text(CodeBrowsingCopy.openOn(state.repository.host))
                }
                .buttonStyle(.borderedProminent)
                .trackOpenURL(.openFileOnHost, on: .codeFile)
                .accessibilityIdentifier("codeFile.openOnHost")
            }
        }
        .accessibilityIdentifier("codeFile.unavailable")
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        if state.content?.text != nil, let url = state.webURL {
            ToolbarItem(placement: .topBarTrailing) {
                Link(destination: url) {
                    Image(systemName: "safari")
                }
                .trackOpenURL(.openFileOnHost, on: .codeFile)
                .accessibilityLabel(CodeBrowsingCopy.openOn(state.repository.host))
                .accessibilityIdentifier("codeFile.openOnHostToolbar")
            }
        }
    }
}

private extension String {
    /// "7" → " 7" for a two-digit gutter.
    func leftPadded(to width: Int) -> String {
        count >= width ? self : String(repeating: " ", count: width - count) + self
    }
}
