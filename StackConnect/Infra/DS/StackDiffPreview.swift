import SwiftUI

/// The first changed lines of a diff inside a card: `{±} {line}`, cut to the
/// width. The whole diff is one tap away (`StackDiffLinesView`).
struct StackDiffPreview: View {

    static let maxLines = 6

    /// Changed lines only.
    let rows: [CodeDiffRow]

    init(_ diff: CodeDiff) {
        var changed: [CodeDiffLine] = []
        for hunk in diff.hunks where changed.count < Self.maxLines {
            changed += hunk.lines.filter { $0.kind != .context }
        }
        rows = changed.prefix(Self.maxLines).enumerated().map { index, line in
            CodeDiffRow(id: index, kind: line.kind == .added ? .added : .removed, oldNumber: line.oldNumber, newNumber: line.newNumber,
                        text: CodeDiffRows.displayText(line.text))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(rows) { row in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: row.kind == .added ? "+" : "\u{2212}")
                    Text(verbatim: row.text)
                        .lineLimit(1)
                }
                .font(.caption.monospaced())
                .foregroundStyle(row.kind == .added ? StackDiffPalette.addedText : StackDiffPalette.removedText)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(row.background)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(CodeDiffRow.accessibilityText(of: row))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
