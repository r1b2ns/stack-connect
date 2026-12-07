import SwiftUI

/// A retention (cohort) grid: one row per cohort with its label and size, one
/// cell per period with the share still active, shaded by that share. Cells of
/// periods that haven't happened yet are left blank. The period columns share
/// the available width; only when they can't fit at `minimumCellWidth` does
/// the grid scroll horizontally (with a visible indicator).
struct StackCohortGrid: View {

    struct Row: Identifiable, Equatable {
        let id: String
        let label: String
        let size: String
        /// Ratios 0…1, `nil` for a period not reached yet.
        let values: [Double?]
    }

    let columnTitles: [String]
    let rows: [Row]
    var tint: Color = .accentColor

    private let labelWidth: CGFloat = 64
    private let minimumCellWidth: CGFloat = 38
    private let scrollingCellWidth: CGFloat = 54
    private let cellHeight: CGFloat = 32

    var body: some View {
        ViewThatFits(in: .horizontal) {
            buildGrid(flexible: true)
            ScrollView(.horizontal) {
                buildGrid(flexible: false)
                    .padding(.bottom, 6)
            }
        }
    }

    private func buildGrid(flexible: Bool) -> some View {
        Grid(horizontalSpacing: 3, verticalSpacing: 3) {
            buildHeader(flexible: flexible)
            ForEach(rows) { row in
                buildRow(row, flexible: flexible)
            }
        }
    }

    private func buildHeader(flexible: Bool) -> some View {
        GridRow {
            Color.clear
                .frame(width: labelWidth, height: 1)
            ForEach(columnTitles.indices, id: \.self) { index in
                Text(columnTitles[index])
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .cohortCellWidth(flexible: flexible, minimum: minimumCellWidth, fixed: scrollingCellWidth)
            }
        }
    }

    private func buildRow(_ row: Row, flexible: Bool) -> some View {
        GridRow {
            VStack(alignment: .leading, spacing: 0) {
                Text(row.label)
                    .font(.caption)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(row.size)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(width: labelWidth, alignment: .leading)

            ForEach(columnTitles.indices, id: \.self) { index in
                buildCell(row.values.indices.contains(index) ? row.values[index] : nil)
                    .cohortCellWidth(flexible: flexible, minimum: minimumCellWidth, fixed: scrollingCellWidth)
                    .frame(height: cellHeight)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func buildCell(_ value: Double?) -> some View {
        if let value {
            Text(value.formatted(.percent.precision(.fractionLength(0...1))))
                .font(.caption2.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(value > 0.5 ? Color.white : Color.primary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(tint.opacity(0.08 + 0.85 * min(max(value, 0), 1)))
                .clipShape(RoundedRectangle(cornerRadius: 4))
        } else {
            Color.clear
        }
    }
}

private extension View {
    /// Flexible: share the row's width, never narrower than `minimum` (also
    /// the ideal width, so `ViewThatFits` measures the compact grid). Fixed:
    /// `fixed` points, for the scrolling fallback.
    @ViewBuilder
    func cohortCellWidth(flexible: Bool, minimum: CGFloat, fixed: CGFloat) -> some View {
        if flexible {
            frame(minWidth: minimum, idealWidth: minimum, maxWidth: .infinity)
        } else {
            frame(width: fixed)
        }
    }
}

#Preview {
    StackCohortGrid(
        columnTitles: ["Week 0", "Week 1", "Week 2"],
        rows: [
            .init(id: "a", label: "Oct 26", size: "1,204", values: [1, 0.32, 0.18]),
            .init(id: "b", label: "Nov 2", size: "1,310", values: [1, 0.29, nil]),
            .init(id: "c", label: "Nov 9", size: "1,102", values: [1, nil, nil])
        ],
        tint: .indigo
    )
    .padding()
}
