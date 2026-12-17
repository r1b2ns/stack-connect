import SwiftUI

/// One of the five section widgets of Now, with its content (cards, metric
/// tiles or the review carousel) and its "See all" footer. Now and the
/// Widgets gallery render the same view; the gallery passes `isPreview`
/// (2 items, no swipe; the gallery also turns off interaction).
struct NowFeedWidgetView: View {

    let kind: NowWidgetKind
    let section: TodayFeedSection
    var isTwoColumns = false
    /// The gallery's preview: the first 2 items and the "See all" footer.
    var isPreview = false
    /// Swipe to dismiss on Live and Needs attention (off in edit mode and in
    /// previews).
    var isSwipeEnabled = true
    var onHeaderTap: (() -> Void)?
    var onOpen: (TodayFeedCard) -> Void = { _ in }
    var onDismiss: (TodayFeedCard, NowDismissMethod) -> Void = { _, _ in }
    var onSeeAll: () -> Void = {}

    /// Items a preview shows.
    static let previewItemCount = 2

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.nowSwipeTracker) private var swipeTracker

    private var cards: [TodayFeedCard] {
        isPreview ? Array(section.cards.prefix(Self.previewItemCount)) : section.cards
    }

    var body: some View {
        NowWidgetView(kind: kind, onHeaderTap: onHeaderTap.map { tap in { perform(tap) } }) {
            if cards.isEmpty {
                NowWidgetEmptyView(kind: kind)
            } else {
                buildContent()
            }
        } footer: {
            if section.canSeeAll {
                NowWidgetSeeAllButton(kind: kind, total: section.total) {
                    perform(onSeeAll)
                }
            }
        }
    }

    @ViewBuilder
    private func buildContent() -> some View {
        switch section.section {
        case .numbers:
            buildMetrics()
        case .reviews:
            buildReviewCarousel()
        case .live, .attention, .activity:
            ForEach(cards) { item in
                TodayFeedCardView(item: item) { onOpen(item) }
                    .nowSwipeToDismiss(isEnabled: isSwipeEnabled && !isPreview && item.card.section.isDismissible) { method in
                        onDismiss(item, method)
                    }
            }
        }
    }

    /// While a swipe of the screen is open, a tap closes it instead.
    private func perform(_ action: () -> Void) {
        if let swipeTracker {
            swipeTracker.perform(action)
        } else {
            action()
        }
    }

    private func buildMetrics() -> some View {
        let count = TodayLayout.metricColumnCount(isRegularWidth: horizontalSizeClass == .regular, isTwoColumns: isTwoColumns,
                                                  isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: count), spacing: 12) {
            ForEach(cards) { item in
                if case .metric(let metric) = item.card.content {
                    TodayMetricTileView(metric: metric) { perform { onOpen(item) } }
                }
            }
        }
    }

    private func buildReviewCarousel() -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(cards) { item in
                    if case .review(let review) = item.card.content {
                        TodayReviewCardView(item: item, review: review) { perform { onOpen(item) } }
                    }
                }
            }
            .padding(.vertical, 2)
        }
        // Bleeds past the margins in one column; clipped to its own column
        // beside another one (it would scroll over the leading column), and
        // in a preview.
        .scrollClipDisabled(!isTwoColumns && !isPreview)
    }
}
