import SwiftUI

/// A compact KPI tile: a one-line caption, a big tinted number and a small
/// footnote line, on a lightly tinted surface. The footnote line is always
/// reserved, so tiles with and without one have the same height; put several
/// in a `StackKPIRow` to keep a row aligned.
///
/// ```swift
/// StackKPITile(title: String(localized: "New users"), value: 1_204.formatted(), tint: .blue)
/// ```
///
/// For a wide, icon-led tile use `StackMetricTile`.
struct StackKPITile: View {

    let title: String
    let value: String
    var footnote: String?
    var tint: Color = .accentColor

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Text(value)
                .font(.title2)
                .fontWeight(.bold)
                .monospacedDigit()
                .foregroundStyle(tint)
                .minimumScaleFactor(0.6)
                .lineLimit(1)

            Text(footnote ?? " ")
                .font(.caption2)
                .fontWeight(.medium)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityHidden(footnote == nil)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(14)
        .background(tint.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(tint.opacity(0.18), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
    }
}

/// A row of `StackKPITile`s sharing the width equally and the height of the
/// tallest one.
struct StackKPIRow<Content: View>: View {

    var spacing: CGFloat = 12
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(alignment: .top, spacing: spacing) {
            content()
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

#Preview {
    StackKPIRow {
        StackKPITile(title: "Today", value: "1,204", footnote: "DAU", tint: .blue)
        StackKPITile(title: "Avg. engagement time", value: "2m 14s", footnote: "per active user", tint: .purple)
        StackKPITile(title: "Total revenue", value: "$1,020.00", tint: .green)
    }
    .padding()
}
