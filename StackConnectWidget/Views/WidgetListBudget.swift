import SwiftUI
import UIKit
import StackCore

// How many rows of a widget list fit the widget's height. Rows don't all have
// the same height (a phased release adds a bar and a "Day x of 7" line), so a
// fixed count per family clipped the list: header pushed off the top, last
// line cut at the bottom. The heights below mirror the layouts in
// `WidgetComponents.swift` / `WidgetListViews.swift`; keep them in sync.

// MARK: - Text Metrics

/// Line heights of the text styles the widget rows use, at one Dynamic Type
/// size (rounded up so a row is never under-estimated).
struct WidgetTextMetrics: Equatable {
    /// Section header (`.footnote`).
    var footnote: CGFloat
    /// Row title (`.caption`).
    var caption: CGFloat
    /// Status line, "Day x of 7", "+N more", footer, review text (`.caption2`).
    var caption2: CGFloat

    /// The system fonts' line heights at `size`.
    static func system(_ size: DynamicTypeSize = .large) -> WidgetTextMetrics {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
        func line(_ style: UIFont.TextStyle) -> CGFloat {
            ceil(UIFont.preferredFont(forTextStyle: style, compatibleWith: traits).lineHeight)
        }
        return WidgetTextMetrics(footnote: line(.footnote), caption: line(.caption1), caption2: line(.caption2))
    }
}

// MARK: - Row Heights

/// Heights of the widget pieces, built from `WidgetTextMetrics` and the fixed
/// sizes in the views (icons, spacings, the 4 pt progress bar).
struct WidgetRowHeights {
    let text: WidgetTextMetrics

    var header: CGFloat { text.footnote }
    var moreRow: CGFloat { text.caption2 }
    var footer: CGFloat { text.caption2 }

    /// `WidgetAppRow`: title, status line, then the progress (bar, plus
    /// "Day x of 7" for a phased release), next to an icon of `iconSize`.
    func appRow(_ row: WidgetDashboardRow, iconSize: CGFloat) -> CGFloat {
        var column = text.caption + 2 + text.caption2
        if let progress = row.progress {
            // VStack spacing 2 + top padding 2 + bar 4.
            column += 2 + 2 + 4
            if case .phased = progress {
                // WidgetProgress spacing 2 + "Day x of 7".
                column += 2 + text.caption2
            }
        }
        return max(iconSize, column)
    }

    /// `WidgetReviewRow`: app name and stars, then one line of text.
    func reviewRow(_ review: WidgetDashboardReview) -> CGFloat {
        let hasText = (review.title.flatMap { $0.isEmpty ? nil : $0 } ?? review.body) != nil
        let column = text.caption + (hasText ? 2 + text.caption2 : 0)
        return max(24, column)
    }
}

// MARK: - Fit

/// How a widget list is cut: `shown` whole rows, then "+`remaining` more".
struct WidgetListFit: Equatable {
    let shown: Int
    let remaining: Int
}

enum WidgetListBudget {

    /// The most leading rows that fit `availableHeight` in a VStack of
    /// `spacing`: header, rows, "+N more" (only when rows are left out, and
    /// it must fit too), then an optional footer one `spacing` below
    /// (`WidgetListFooterLayout`).
    ///
    /// - Parameters:
    ///   - rowHeights: heights of the rows on hand, in order.
    ///   - totalCount: size of the whole list (can exceed `rowHeights.count`:
    ///     the snapshot keeps only the first rows).
    ///   - maxRows: optional design cap on the rows shown.
    static func fit(
        rowHeights: [CGFloat],
        totalCount: Int,
        availableHeight: CGFloat,
        header: CGFloat,
        spacing: CGFloat,
        moreRow: CGFloat,
        footer: CGFloat?,
        maxRows: Int? = nil
    ) -> WidgetListFit {
        let total = max(totalCount, rowHeights.count)
        let candidates = min(rowHeights.count, maxRows ?? .max)

        for shown in stride(from: candidates, through: 0, by: -1) {
            let remaining = total - shown
            var children: [CGFloat] = [header]
            children += rowHeights.prefix(shown)
            if remaining > 0 { children.append(moreRow) }
            var height = children.reduce(0, +) + spacing * CGFloat(children.count - 1)
            if let footer { height += spacing + footer }
            if height <= availableHeight {
                return WidgetListFit(shown: shown, remaining: remaining)
            }
        }
        return WidgetListFit(shown: 0, remaining: total)
    }
}
