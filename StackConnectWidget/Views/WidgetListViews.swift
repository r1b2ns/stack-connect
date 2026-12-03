import WidgetKit
import SwiftUI
import StackCore

// The three widgets' layouts, given the family as a value so they can also be
// rendered outside WidgetKit (validation renders, see WidgetRenderingTests).

// MARK: - Layout per family

/// Stack spacing of the widget lists.
func listSpacing(for family: WidgetFamily) -> CGFloat {
    family == .systemLarge ? 12 : 8
}

/// App icon size in the In Review / Awaiting Release rows.
func appIconSize(for family: WidgetFamily) -> CGFloat {
    family == .systemLarge ? 36 : 28
}

/// Medium puts "+N more" in the header (next to the count) instead of a row
/// of its own, so two phased releases fit even the smallest medium widget.
func showsMoreInHeader(for family: WidgetFamily) -> Bool {
    family == .systemMedium
}

/// Review rows: a design cap (two lines each); fewer show when they don't fit.
func reviewRowLimit(for family: WidgetFamily) -> Int {
    switch family {
    case .systemMedium: return 2
    default:            return 5
    }
}

/// Header colors of prototype screen 20 (darker than the system tints so the
/// title reads on white).
enum WidgetTint {
    static let inReview = Color(red: 0.56, green: 0.30, blue: 0.0)
    static let awaiting = Color(red: 0.0, green: 0.35, blue: 0.72)
    static let reviews = Color(red: 0.42, green: 0.33, blue: 0.0)
}

// MARK: - App list (In Review, Awaiting Release)

struct WidgetAppListView: View {
    let family: WidgetFamily
    let title: String
    let tint: Color
    let rows: [WidgetDashboardRow]
    let totalCount: Int
    let emptyText: String
    let snapshot: WidgetSnapshot
    /// Opened by "+N more" (the full list in the app).
    var moreURL: URL?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // The widget's real content height decides how many rows show.
        GeometryReader { proxy in
            WidgetAppListContent(
                family: family, title: title, tint: tint, rows: rows, totalCount: totalCount,
                emptyText: emptyText, snapshot: snapshot, moreURL: moreURL,
                fit: Self.fit(family: family, rows: rows, totalCount: totalCount, snapshot: snapshot,
                              availableHeight: proxy.size.height, text: .system(dynamicTypeSize))
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    /// Whole rows that fit `availableHeight`, reserving "+N more" when some
    /// are left out.
    static func fit(
        family: WidgetFamily, rows: [WidgetDashboardRow], totalCount: Int, snapshot: WidgetSnapshot,
        availableHeight: CGFloat, text: WidgetTextMetrics
    ) -> WidgetListFit {
        let heights = WidgetRowHeights(text: text)
        let iconSize = appIconSize(for: family)
        return WidgetListBudget.fit(
            rowHeights: rows.map { heights.appRow($0, iconSize: iconSize) },
            totalCount: totalCount,
            availableHeight: availableHeight,
            header: heights.header,
            spacing: listSpacing(for: family),
            moreRow: showsMoreInHeader(for: family) ? nil : heights.moreRow,
            footer: showsFooter(family: family, snapshot: snapshot) ? heights.footer : nil
        )
    }

    static func showsFooter(family: WidgetFamily, snapshot: WidgetSnapshot) -> Bool {
        family == .systemLarge && snapshot.dashboard.generatedAt > .distantPast
    }
}

/// The list itself, cut at `fit` (measurable on its own in the tests).
struct WidgetAppListContent: View {
    let family: WidgetFamily
    let title: String
    let tint: Color
    let rows: [WidgetDashboardRow]
    let totalCount: Int
    let emptyText: String
    let snapshot: WidgetSnapshot
    var moreURL: URL?
    let fit: WidgetListFit

    var body: some View {
        WidgetListFooterLayout(family: family, snapshot: snapshot) {
            let moreInHeader = showsMoreInHeader(for: family)
            WidgetSectionHeader(title: title, tint: tint, count: totalCount,
                                remaining: moreInHeader ? fit.remaining : 0, moreURL: moreURL)

            if rows.isEmpty {
                WidgetEmptyRow(icon: "checkmark.circle", text: emptyText)
            } else {
                ForEach(rows.prefix(fit.shown)) { row in
                    WidgetRowLink(url: row.deepLink) {
                        WidgetAppRow(row: row, iconData: snapshot.iconData(for: row.iconUrl),
                                     iconSize: appIconSize(for: family))
                    }
                }
                if fit.remaining > 0 && !moreInHeader {
                    WidgetMoreRow(remaining: fit.remaining, url: moreURL)
                }
            }
        }
    }
}

// MARK: - Recent Reviews

struct RecentReviewsWidgetView: View {
    let family: WidgetFamily
    let snapshot: WidgetSnapshot

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        GeometryReader { proxy in
            RecentReviewsWidgetContent(
                family: family, snapshot: snapshot,
                shown: Self.fit(family: family, snapshot: snapshot, availableHeight: proxy.size.height,
                                text: .system(dynamicTypeSize)).shown
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    /// Whole review rows that fit (at most `reviewRowLimit`). No "+N more":
    /// the whole widget already opens the reviews list.
    static func fit(
        family: WidgetFamily, snapshot: WidgetSnapshot, availableHeight: CGFloat, text: WidgetTextMetrics
    ) -> WidgetListFit {
        let heights = WidgetRowHeights(text: text)
        let reviews = Array(snapshot.dashboard.recentReviews.prefix(reviewRowLimit(for: family)))
        return WidgetListBudget.fit(
            rowHeights: reviews.map(heights.reviewRow),
            totalCount: reviews.count,
            availableHeight: availableHeight,
            header: heights.header,
            spacing: listSpacing(for: family),
            moreRow: nil,
            footer: WidgetAppListView.showsFooter(family: family, snapshot: snapshot) ? heights.footer : nil
        )
    }
}

/// The reviews list, cut at `shown` rows (measurable on its own in the tests).
struct RecentReviewsWidgetContent: View {
    let family: WidgetFamily
    let snapshot: WidgetSnapshot
    let shown: Int

    var body: some View {
        let dashboard = snapshot.dashboard
        WidgetListFooterLayout(family: family, snapshot: snapshot) {
            WidgetSectionHeader(title: String(localized: "Recent Reviews"), tint: WidgetTint.reviews) {
                HStack(spacing: 4) {
                    ForEach(dashboard.reviewPlatforms, id: \.self) { WidgetPlatformGlyph(platform: $0) }
                }
            }

            if dashboard.recentReviews.isEmpty {
                WidgetEmptyRow(
                    icon: "clock.arrow.circlepath",
                    text: String(localized: "Reviews will appear after the next sync")
                )
            } else {
                ForEach(dashboard.recentReviews.prefix(shown)) { review in
                    WidgetRowLink(url: review.deepLink) {
                        WidgetReviewRow(review: review, iconData: snapshot.iconData(for: review.iconUrl))
                    }
                }
            }
        }
    }
}

// MARK: - Footer Layout

/// The list stacked at `listSpacing`, then (large only, once synced) the
/// "Updated" footer pinned to the bottom at least one spacing below it. No
/// trailing Spacer without a footer: it would cost one more spacing, and the
/// caller's frame already aligns the list to the top.
/// `WidgetListBudget.fit` counts exactly these heights.
private struct WidgetListFooterLayout<Content: View>: View {
    let family: WidgetFamily
    let snapshot: WidgetSnapshot
    @ViewBuilder var content: Content

    var body: some View {
        let list = VStack(alignment: .leading, spacing: listSpacing(for: family)) { content }
        if WidgetAppListView.showsFooter(family: family, snapshot: snapshot) {
            VStack(alignment: .leading, spacing: 0) {
                list
                Spacer(minLength: listSpacing(for: family))
                WidgetUpdatedFooter(date: snapshot.dashboard.generatedAt)
            }
        } else {
            list
        }
    }
}
