import Foundation

/// How Today lays its sections out (plan `today.md` §10 phase 6): one column
/// in compact width; in regular width (iPad, a wide window) two columns, what
/// asks for action now on the leading side (Live, Needs attention) and what
/// to read on the trailing side (Numbers, Activity, New reviews). A side
/// left without sections gives its width back: one column again.
enum TodayLayout {

    struct Columns: Equatable {
        let leading: [TodayFeedSection]
        /// Empty in a single-column layout.
        let trailing: [TodayFeedSection]

        var isTwoColumns: Bool { !trailing.isEmpty }
    }

    /// The sections that go on the leading side in regular width.
    static let leadingSections: Set<TodaySection> = [.live, .attention]

    /// `sections` (already in Today's order) split into columns.
    static func columns(_ sections: [TodayFeedSection], isRegularWidth: Bool) -> Columns {
        guard isRegularWidth else { return Columns(leading: sections, trailing: []) }
        let leading = sections.filter { leadingSections.contains($0.section) }
        let trailing = sections.filter { !leadingSections.contains($0.section) }
        guard !leading.isEmpty, !trailing.isEmpty else { return Columns(leading: sections, trailing: []) }
        return Columns(leading: leading, trailing: trailing)
    }

    /// Columns of the numbers grid: one at accessibility text sizes on a
    /// narrow screen (the tiles grow instead of clipping), three across a
    /// wide single column, two otherwise.
    static func metricColumnCount(isRegularWidth: Bool, isTwoColumns: Bool, isAccessibilitySize: Bool) -> Int {
        if isAccessibilitySize { return isRegularWidth ? 2 : 1 }
        return isRegularWidth && !isTwoColumns ? 3 : 2
    }
}
