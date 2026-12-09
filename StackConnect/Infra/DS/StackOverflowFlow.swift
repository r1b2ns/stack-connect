import SwiftUI

// MARK: - Fitting

/// The pure measurement behind `StackOverflowFlowLayout`: how many items of a
/// left-to-right, wrapping flow fit in `maxLines` lines, with a "+N" chip for
/// the rest. Items are never compressed: each takes its ideal width.
enum StackOverflowFlowFit {

    /// The number of leading items to show.
    ///
    /// All items when they fit in `maxLines`; otherwise the most leading items
    /// that still leave room for the overflow chip of the items they hide (the
    /// "+N" chip itself must fit, so it can push one more item out). An item
    /// wider than the container never fits: it goes behind the overflow chip
    /// rather than being cut. The overflow chip is shown even when it alone
    /// doesn't fit (count `0`), the last resort.
    ///
    /// - Parameters:
    ///   - itemWidths: each item's ideal width, in order.
    ///   - overflowWidth: the overflow chip's ideal width for a hidden count.
    ///   - containerWidth: the available width (`.infinity`: one line).
    ///   - spacing: the horizontal gap between two items of a line.
    ///   - maxLines: the most lines the flow may use.
    static func visibleCount(
        itemWidths: [CGFloat],
        overflowWidth: (Int) -> CGFloat,
        containerWidth: CGFloat,
        spacing: CGFloat,
        maxLines: Int
    ) -> Int {
        let total = itemWidths.count
        guard total > 0, maxLines > 0 else { return 0 }
        if fits(itemWidths, containerWidth: containerWidth, spacing: spacing, maxLines: maxLines) {
            return total
        }
        for shown in stride(from: total - 1, through: 1, by: -1) {
            let widths = Array(itemWidths.prefix(shown)) + [overflowWidth(total - shown)]
            if fits(widths, containerWidth: containerWidth, spacing: spacing, maxLines: maxLines) {
                return shown
            }
        }
        return 0
    }

    /// The line of each width when they flow greedily left to right, wrapping
    /// when the next one doesn't fit; `nil` when one is wider than the container.
    static func lineIndices(of widths: [CGFloat], containerWidth: CGFloat, spacing: CGFloat) -> [Int]? {
        // Half a point of slack: measured widths are fractional.
        let limit = containerWidth + 0.5
        var lines: [Int] = []
        var line = 0
        var used: CGFloat = 0
        for (index, width) in widths.enumerated() {
            guard width <= limit else { return nil }
            if index > 0, used + spacing + width > limit {
                line += 1
                used = width
            } else {
                used = index == 0 ? width : used + spacing + width
            }
            lines.append(line)
        }
        return lines
    }

    private static func fits(_ widths: [CGFloat], containerWidth: CGFloat, spacing: CGFloat, maxLines: Int) -> Bool {
        guard let lines = lineIndices(of: widths, containerWidth: containerWidth, spacing: spacing) else { return false }
        return (lines.last ?? 0) < maxLines
    }
}

// MARK: - Layout

/// A wrapping flow limited to `maxLines` lines. Its subviews are the
/// `itemCount` items, then one overflow chip per hidden count (`1...itemCount`,
/// in that order). It shows the items that fit (`StackOverflowFlowFit`) and
/// the overflow chip for the rest; every other subview gets a zero size.
/// Use it through `StackOverflowFlow`, which builds the subviews.
struct StackOverflowFlowLayout: Layout {

    let itemCount: Int
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6
    var maxLines = 2

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let placements = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = placements.map(\.frame.maxY).max() ?? 0
        let usedWidth = placements.map(\.frame.maxX).max() ?? 0
        guard let width = proposal.width, width.isFinite else {
            return CGSize(width: usedWidth, height: height)
        }
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let placements = arrange(width: bounds.width, subviews: subviews)
        var placed = Set<Int>()
        for placement in placements {
            placed.insert(placement.index)
            subviews[placement.index].place(
                at: CGPoint(x: bounds.minX + placement.frame.minX, y: bounds.minY + placement.frame.minY),
                proposal: ProposedViewSize(placement.frame.size)
            )
        }
        // The hidden items and the unused overflow chips collapse to nothing.
        for index in subviews.indices where !placed.contains(index) {
            subviews[index].place(at: CGPoint(x: bounds.minX, y: bounds.minY), proposal: .zero)
        }
    }

    private struct Placement {
        let index: Int
        let frame: CGRect
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Placement] {
        let items = min(itemCount, subviews.count)
        guard items > 0 else { return [] }
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let overflowWidth: (Int) -> CGFloat = { hidden in
            let index = items + hidden - 1
            return sizes.indices.contains(index) ? sizes[index].width : 0
        }
        let shown = StackOverflowFlowFit.visibleCount(
            itemWidths: Array(sizes.prefix(items).map(\.width)),
            overflowWidth: overflowWidth,
            containerWidth: width,
            spacing: spacing,
            maxLines: maxLines
        )
        var indices = Array(0..<shown)
        let overflowIndex = items + (items - shown) - 1
        if shown < items, subviews.indices.contains(overflowIndex) {
            indices.append(overflowIndex)
        }

        // Greedy rows (an item wider than the line, only the lone overflow
        // chip, gets a row of its own).
        var rows: [[Int]] = []
        var used: CGFloat = 0
        for index in indices {
            let itemWidth = sizes[index].width
            if let last = rows.indices.last, used + spacing + itemWidth <= width + 0.5 {
                rows[last].append(index)
                used += spacing + itemWidth
            } else {
                rows.append([index])
                used = itemWidth
            }
        }

        var placements: [Placement] = []
        var y: CGFloat = 0
        for row in rows {
            let rowHeight = row.map { sizes[$0].height }.max() ?? 0
            var x: CGFloat = 0
            for index in row {
                let size = sizes[index]
                // Vertically centred in the row.
                placements.append(Placement(index: index, frame: CGRect(x: x, y: y + (rowHeight - size.height) / 2,
                                                                        width: size.width, height: size.height)))
                x += size.width + spacing
            }
            y += rowHeight + lineSpacing
        }
        return placements
    }
}

// MARK: - View

/// Chips that wrap onto at most `maxLines` lines, each at its ideal size
/// (never truncated); the ones that don't fit are replaced by an overflow chip
/// built for their count ("+3").
///
/// Hidden chips collapse to a zero size, so give the group an accessibility
/// label that lists every item (VoiceOver users get all of them, whatever the
/// width).
struct StackOverflowFlow<Data: RandomAccessCollection, ID: Hashable, Chip: View, Overflow: View>: View {

    let data: Data
    let id: KeyPath<Data.Element, ID>
    var maxLines = 2
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6
    @ViewBuilder let chip: (Data.Element) -> Chip
    /// The overflow chip for a hidden count.
    @ViewBuilder let overflow: (Int) -> Overflow

    var body: some View {
        StackOverflowFlowLayout(itemCount: data.count, spacing: spacing, lineSpacing: lineSpacing, maxLines: maxLines) {
            ForEach(data, id: id) { element in
                chip(element)
                    .modifier(CollapsibleChip())
            }
            ForEach(Array(1..<(data.count + 1)), id: \.self) { hidden in
                overflow(hidden)
                    .modifier(CollapsibleChip())
            }
        }
    }
}

/// Its ideal size when measured or placed at it; nothing at all when placed
/// with a zero size (hidden by `StackOverflowFlowLayout`).
private struct CollapsibleChip: ViewModifier {
    func body(content: Content) -> some View {
        content
            .fixedSize()
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .clipped()
    }
}

// MARK: - Overflow chip

/// The neutral "+N" chip of a `StackOverflowFlow`.
struct StackOverflowCountChip: View {

    let hiddenCount: Int

    var body: some View {
        Text(verbatim: "+\(hiddenCount)")
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.secondary.opacity(0.12), in: Capsule())
    }
}

#Preview {
    VStack(alignment: .leading, spacing: 24) {
        ForEach([360, 200, 120] as [CGFloat], id: \.self) { width in
            StackOverflowFlow(data: Array(1...8), id: \.self) { number in
                Text(verbatim: "Chip \(number)")
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.blue.opacity(0.12), in: Capsule())
            } overflow: { hidden in
                StackOverflowCountChip(hiddenCount: hidden)
            }
            .frame(width: width, alignment: .leading)
            .border(.red)
        }
    }
    .padding()
}
