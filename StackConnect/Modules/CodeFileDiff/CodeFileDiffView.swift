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
                CodeDiffLinesView(rows: state.rows, metrics: CodeDiffMetrics(numberDigits: rows.numberDigits),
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

/// What makes the rows of a diff interactive (a pull request's diff): a tap
/// on a code line, the line's VoiceOver label as a button, and the row
/// outlined while its comment is written.
struct CodeDiffRowInteraction {
    /// A code line was tapped (never a hunk header).
    let onSelect: (CodeDiffRow) -> Void
    /// The row's VoiceOver label, from its default one ("Added, line 43:
    /// …").
    let accessibilityLabel: (CodeDiffRow, String) -> String
    var selectedRowId: Int?
}

/// The rows of a diff in a lazy stack: scrolling both ways (every row as
/// wide as the longest) or, wrapping, only vertically. A pull request's
/// diff adds a `header` (comments outside the diff), an `annotation` under
/// rows (threads, pending comments) and a tap on each line; both are as wide
/// as the screen, never as the longest line. A commit's diff has none.
struct CodeDiffLinesView<Header: View, Annotation: View>: View {

    let rows: [CodeDiffRow]
    let metrics: CodeDiffMetrics
    let widestColumns: Int
    let wrapsLines: Bool
    var interaction: CodeDiffRowInteraction?
    /// Above the first row; given the screen's width.
    @ViewBuilder var header: (CGFloat) -> Header
    /// Under a row; given the screen's width.
    @ViewBuilder var annotation: (CodeDiffRow, CGFloat) -> Annotation

    var body: some View {
        GeometryReader { proxy in
            ScrollView(wrapsLines ? .vertical : [.horizontal, .vertical]) {
                let width = wrapsLines ? proxy.size.width : max(proxy.size.width, metrics.rowWidth(columns: widestColumns))
                LazyVStack(alignment: .leading, spacing: 0) {
                    header(proxy.size.width)
                    ForEach(rows) { row in
                        buildRow(row)
                            .frame(width: width, alignment: .leading)
                        annotation(row, proxy.size.width)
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

    @ViewBuilder
    private func buildRow(_ row: CodeDiffRow) -> some View {
        if let interaction, row.kind != .hunk {
            Button {
                interaction.onSelect(row)
            } label: {
                CodeDiffLineRow(row: row, metrics: metrics, wrapsLines: wrapsLines,
                                accessibilityLabel: { interaction.accessibilityLabel(row, $0) })
                    .contentShape(Rectangle())
            }
            .buttonStyle(CodeDiffRowButtonStyle(isSelected: interaction.selectedRowId == row.id))
            .accessibilityIdentifier("codeFileDiff.line.\(row.id)")
        } else {
            CodeDiffLineRow(row: row, metrics: metrics, wrapsLines: wrapsLines)
        }
    }
}

extension CodeDiffLinesView where Header == EmptyView, Annotation == EmptyView {

    /// A commit's diff: the rows alone.
    init(rows: [CodeDiffRow], metrics: CodeDiffMetrics, widestColumns: Int, wrapsLines: Bool) {
        self.init(rows: rows, metrics: metrics, widestColumns: widestColumns, wrapsLines: wrapsLines, interaction: nil,
                  header: { _ in EmptyView() }, annotation: { _, _ in EmptyView() })
    }
}

/// A tappable code line: dimmed while pressed, outlined while selected.
private struct CodeDiffRowButtonStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay {
                if configuration.isPressed {
                    Color.accentColor.opacity(0.12)
                }
            }
            .overlay {
                if isSelected {
                    Rectangle()
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                }
            }
    }
}

/// One row: a hunk header, or `{old} {new} {±} {code}` on the line's colour.
private struct CodeDiffLineRow: View {

    let row: CodeDiffRow
    let metrics: CodeDiffMetrics
    let wrapsLines: Bool
    /// Rewrites the default VoiceOver label (a pull request's "… Comment").
    var accessibilityLabel: ((String) -> String)?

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
        .accessibilityLabel(accessibilityLabel?(accessibilityText) ?? accessibilityText)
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

    private var background: Color { row.background }

    private var accessibilityText: String {
        CodeDiffRow.accessibilityText(of: row)
    }
}

extension CodeDiffRow {

    /// What VoiceOver reads for `row`: "Changes from line 36", "Added, line
    /// 43: …".
    static func accessibilityText(of row: CodeDiffRow) -> String {
        let text = row.text.trimmingCharacters(in: .whitespaces).isEmpty ? CodeBrowsingCopy.blankLine : row.text
        switch row.kind {
        case .hunk:    return CodeBrowsingCopy.hunk(from: row.number)
        case .added:   return CodeBrowsingCopy.line(.added, number: row.number, text: text)
        case .removed: return CodeBrowsingCopy.line(.removed, number: row.number, text: text)
        case .context: return CodeBrowsingCopy.line(.context, number: row.number, text: text)
        }
    }

    /// The row's diff background (the composer shows the line on it).
    var background: Color {
        switch kind {
        case .hunk:    return StackDiffPalette.hunkBackground
        case .added:   return StackDiffPalette.addedBackground
        case .removed: return StackDiffPalette.removedBackground
        case .context: return .clear
        }
    }
}
