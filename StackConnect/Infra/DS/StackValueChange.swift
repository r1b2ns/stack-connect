import SwiftUI

/// Values before and after a change, one under the other: `{label} {value}`
/// on the diff colors. The labels say which is which, so color is never the
/// only signal. At the accessibility text sizes each value goes under its
/// label.
struct StackValueChange: View {

    enum Side {
        case before
        case after
        /// A value shown for itself, not as a change.
        case neutral
    }

    struct Row: Hashable {
        let label: String
        let value: String
        let side: Side
        /// Shown as code; `false` for prose ("No group", a description).
        var isCode = true
    }

    let rows: [Row]
    /// What VoiceOver reads for all the rows, as one sentence.
    let accessibilityLabel: String

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: 0) {
            ForEach(rows, id: \.self) { row in
                buildRow(row)
                    .font(.footnote)
                    .foregroundStyle(row.side.foreground)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(row.side.background)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }

    @ViewBuilder
    private func buildRow(_ row: Row) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.label).fontWeight(.semibold)
                buildValue(row)
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                // As wide as the widest label, so the values line up.
                ZStack(alignment: .leading) {
                    ForEach(rows, id: \.self) { Text($0.label).hidden() }
                    Text(row.label)
                }
                .fontWeight(.semibold)
                buildValue(row)
            }
        }
    }

    private func buildValue(_ row: Row) -> some View {
        Text(verbatim: row.value)
            .fontDesign(row.isCode ? .monospaced : .default)
            .lineLimit(6)
            .multilineTextAlignment(.leading)
    }
}

private extension StackValueChange.Side {

    var foreground: Color {
        switch self {
        case .before: return StackDiffPalette.removedText
        case .after: return StackDiffPalette.addedText
        case .neutral: return .primary
        }
    }

    var background: Color {
        switch self {
        case .before: return StackDiffPalette.removedBackground
        case .after: return StackDiffPalette.addedBackground
        case .neutral: return Color(.tertiarySystemFill)
        }
    }
}

#Preview {
    List {
        StackValueChange(rows: [.init(label: "Before", value: "4.0.0", side: .before), .init(label: "After", value: "4.2.0", side: .after)],
                         accessibilityLabel: "min_supported_version, default value, from 4.0.0 to 4.2.0")
        StackValueChange(rows: [.init(label: "Default", value: "false", side: .neutral)], accessibilityLabel: "Default: false")
    }
}
