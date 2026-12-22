import SwiftUI

// MARK: - Metrics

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
/// Shared with the Remote Config history (a long value's diff).
struct StackDiffLinesView<Header: View, Annotation: View>: View {

    let rows: [CodeDiffRow]
    let metrics: CodeDiffMetrics
    let widestColumns: Int
    let wrapsLines: Bool
    /// Accessibility identifier of the lines (UI tests).
    var identifier = "codeFileDiff.lines"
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
        .accessibilityIdentifier(identifier)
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

extension StackDiffLinesView where Header == EmptyView, Annotation == EmptyView {

    /// A commit's diff: the rows alone.
    init(rows: [CodeDiffRow], metrics: CodeDiffMetrics, widestColumns: Int, wrapsLines: Bool, identifier: String = "codeFileDiff.lines") {
        self.init(rows: rows, metrics: metrics, widestColumns: widestColumns, wrapsLines: wrapsLines, identifier: identifier, interaction: nil,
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
