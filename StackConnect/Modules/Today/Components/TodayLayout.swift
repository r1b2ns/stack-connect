import Foundation

/// How Now lays its widgets out (plan `now-tab.md` §2): one column in compact
/// width; in regular width (iPad, a wide window) two columns that split the
/// widget list in the user's order, the first half on the leading side and
/// the rest on the trailing side. Nothing is pinned: Live goes where the
/// user put it. A single widget takes the whole width.
enum TodayLayout {

    struct Columns<Item> {
        let leading: [Item]
        /// Empty in a single-column layout.
        let trailing: [Item]

        var isTwoColumns: Bool { !trailing.isEmpty }
    }

    /// `items` (already in Now's order) split into columns. VoiceOver reads
    /// the leading column to its end, then the trailing one, so the reading
    /// order stays the layout's order.
    static func columns<Item>(_ items: [Item], isRegularWidth: Bool) -> Columns<Item> {
        guard isRegularWidth, items.count > 1 else { return Columns(leading: items, trailing: []) }
        let split = (items.count + 1) / 2
        return Columns(leading: Array(items[..<split]), trailing: Array(items[split...]))
    }

    /// Columns of the numbers grid: one at accessibility text sizes on a
    /// narrow screen (the tiles grow instead of clipping), three across a
    /// wide single column, two otherwise.
    static func metricColumnCount(isRegularWidth: Bool, isTwoColumns: Bool, isAccessibilitySize: Bool) -> Int {
        if isAccessibilitySize { return isRegularWidth ? 2 : 1 }
        return isRegularWidth && !isTwoColumns ? 3 : 2
    }
}

extension TodayLayout.Columns: Equatable where Item: Equatable {}
