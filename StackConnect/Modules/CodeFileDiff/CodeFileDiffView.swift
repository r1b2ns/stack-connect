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

/// One file's diff (Diff board): kind, directory and +/−, previous / next
/// file with "n of N", the "Wrap Lines" and "Only Changes" toggles, and
/// the hunks with old / new line numbers. Binary, too large and unchanged
/// files say so (the first two with "Open on …").
struct CodeFileDiffView<ViewModel: CodeFileDiffViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @Environment(\.openURL) private var openURL

    private var state: CodeFileDiffUiState { viewModel.uiState }

    private var errorReportContext: ErrorReportContext {
        ErrorReportContext(screen: state.file?.fileName ?? CodeCommitRow.shortSHA(state.commit.sha), account: state.account,
                           appName: state.repository.fullPath)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            buildHeader()
            buildContent()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(Text(verbatim: state.file?.fileName ?? ""))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { buildToolbar() }
        .trackScreen(.codeFileDiff)
        .task(id: state.file?.path) { await viewModel.load() }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if state.canSwitchFiles {
                Button {
                    viewModel.showPreviousFile()
                } label: {
                    Image(systemName: "chevron.up")
                }
                .accessibilityLabel(CodeBrowsingCopy.previousFile)
                .accessibilityIdentifier("codeFileDiff.previous")

                Text(verbatim: CodeBrowsingCopy.position(state.position, of: state.files.count))
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .accessibilityIdentifier("codeFileDiff.position")

                Button {
                    viewModel.showNextFile()
                } label: {
                    Image(systemName: "chevron.down")
                }
                .accessibilityLabel(CodeBrowsingCopy.nextFile)
                .accessibilityIdentifier("codeFileDiff.next")
            }
        }
    }

    // MARK: - Header

    @ViewBuilder
    private func buildHeader() -> some View {
        if let file = state.file {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    StackFileChangeBadge(kind: file.kind)
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
                    if let additions = state.additions, let deletions = state.deletions {
                        StackLineCounts(additions: additions, deletions: deletions, font: .footnote.weight(.semibold))
                    }
                    if !file.directory.isEmpty {
                        Text(verbatim: file.directory)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                }
                if file.kind == .renamed, let previousPath = file.previousPath {
                    Text(CodeBrowsingCopy.renamedFrom(previousPath))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                buildToggles()
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 10)
        }
    }

    private func buildToggles() -> some View {
        HStack(spacing: 8) {
            Toggle(CodeBrowsingCopy.wrapLines, isOn: Binding(
                get: { state.wrapsLines },
                set: { viewModel.setWrapsLines($0) }
            ))
            .accessibilityIdentifier("codeFileDiff.wrapLines")
            Toggle(CodeBrowsingCopy.onlyChanges, isOn: Binding(
                get: { state.showsOnlyChanges },
                set: { viewModel.setShowsOnlyChanges($0) }
            ))
            .accessibilityIdentifier("codeFileDiff.onlyChanges")
        }
        .toggleStyle(.button)
        .buttonStyle(.bordered)
        .controlSize(.small)
        .font(.subheadline.weight(.semibold))
        .disabled(state.lineRows == nil)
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
                CodeDiffLinesView(rows: state.rows, metrics: CodeDiffMetrics(numberDigits: rows.numberDigits),
                                  widestColumns: rows.widestColumns, wrapsLines: state.wrapsLines)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
            case .binary:
                buildMessage(CodeBrowsingCopy.binary, systemImage: "doc.richtext", opensHost: true)
            case .tooLarge:
                buildMessage(CodeBrowsingCopy.tooLarge, systemImage: "doc.text.magnifyingglass", opensHost: true)
            case .noChanges:
                buildMessage(state.file?.kind == .renamed ? CodeBrowsingCopy.contentUnchanged : CodeBrowsingCopy.noChanges,
                             systemImage: "equal.circle", opensHost: false)
            }
        } else {
            ProgressView()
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
                StackTrackedButton(.openCommit, on: .codeFileDiff) {
                    openURL(url)
                } label: {
                    Text(CodeBrowsingCopy.openOn(state.repository.host))
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("codeFileDiff.openOnHost")
            }
        }
    }
}

// MARK: - Lines

/// The sizes of the diff's monospaced columns, from the font's character
/// width, so long files are laid out without measuring every line.
struct CodeDiffMetrics {
    /// Code stays at one size (the toggles and header follow Dynamic Type).
    static let fontSize: CGFloat = 12
    static let characterWidth: CGFloat = {
        let font = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        return ("0" as NSString).size(withAttributes: [.font: font]).width
    }()

    let numberWidth: CGFloat
    let signWidth: CGFloat
    let horizontalPadding: CGFloat = 8

    init(numberDigits: Int) {
        numberWidth = CGFloat(numberDigits) * Self.characterWidth + 8
        signWidth = Self.characterWidth + 8
    }

    /// Both line numbers and the sign.
    var gutterWidth: CGFloat { numberWidth * 2 + signWidth }

    /// The width of a row whose code is `columns` characters long.
    func rowWidth(columns: Int) -> CGFloat {
        gutterWidth + CGFloat(columns) * Self.characterWidth + horizontalPadding * 2
    }
}

/// The rows of a diff in a lazy stack: scrolling both ways (every row as
/// wide as the longest) or, wrapping, only vertically.
private struct CodeDiffLinesView: View {

    let rows: [CodeDiffRow]
    let metrics: CodeDiffMetrics
    let widestColumns: Int
    let wrapsLines: Bool

    var body: some View {
        GeometryReader { proxy in
            ScrollView(wrapsLines ? .vertical : [.horizontal, .vertical]) {
                let width = wrapsLines ? proxy.size.width : max(proxy.size.width, metrics.rowWidth(columns: widestColumns))
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        CodeDiffLineRow(row: row, metrics: metrics, wrapsLines: wrapsLines)
                            .frame(width: width, alignment: .leading)
                    }
                }
                .padding(.vertical, 4)
                // A short diff starts at the top, not centred.
                .frame(minHeight: proxy.size.height, alignment: .top)
            }
        }
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityIdentifier("codeFileDiff.lines")
    }
}

/// One row: a hunk header, or `{old} {new} {±} {code}` on the line's colour.
private struct CodeDiffLineRow: View {

    let row: CodeDiffRow
    let metrics: CodeDiffMetrics
    let wrapsLines: Bool

    var body: some View {
        Group {
            if row.kind == .hunk {
                buildCode(row.text)
                    .foregroundStyle(StackDiffPalette.hunkText)
                    .padding(.horizontal, metrics.horizontalPadding)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    buildNumber(row.oldNumber)
                    buildNumber(row.newNumber)
                    Text(verbatim: sign)
                        .foregroundStyle(signColor)
                        .frame(width: metrics.signWidth, alignment: .center)
                    buildCode(row.text)
                        .foregroundStyle(.primary)
                        .padding(.trailing, metrics.horizontalPadding)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 1)
            }
        }
        .font(.system(size: CodeDiffMetrics.fontSize, design: .monospaced))
        .background(background)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    @ViewBuilder
    private func buildCode(_ text: String) -> some View {
        if wrapsLines {
            Text(verbatim: text)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(verbatim: text)
                .lineLimit(1)
                .fixedSize()
        }
    }

    private func buildNumber(_ number: Int?) -> some View {
        Text(verbatim: number.map(String.init) ?? "")
            .foregroundStyle(.secondary)
            .frame(width: metrics.numberWidth - 4, alignment: .trailing)
            .padding(.trailing, 4)
    }

    private var sign: String {
        switch row.kind {
        case .added:   return "+"
        case .removed: return "\u{2212}"
        case .context, .hunk: return ""
        }
    }

    private var signColor: Color {
        row.kind == .added ? StackDiffPalette.addedText : StackDiffPalette.removedText
    }

    private var background: Color {
        switch row.kind {
        case .hunk:    return StackDiffPalette.hunkBackground
        case .added:   return StackDiffPalette.addedBackground
        case .removed: return StackDiffPalette.removedBackground
        case .context: return .clear
        }
    }

    private var accessibilityText: String {
        let text = row.text.trimmingCharacters(in: .whitespaces).isEmpty ? CodeBrowsingCopy.blankLine : row.text
        switch row.kind {
        case .hunk:    return CodeBrowsingCopy.hunk(from: row.number)
        case .added:   return CodeBrowsingCopy.line(.added, number: row.number, text: text)
        case .removed: return CodeBrowsingCopy.line(.removed, number: row.number, text: text)
        case .context: return CodeBrowsingCopy.line(.context, number: row.number, text: text)
        }
    }
}
