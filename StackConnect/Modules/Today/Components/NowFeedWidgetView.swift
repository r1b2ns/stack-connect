import SwiftUI

/// One of the five section widgets of Now, with its content (cards, metric
/// tiles or the review carousel) and its "See all" footer. Now and the
/// Widgets gallery render the same view; the gallery passes `isPreview`
/// (2 items, no context menu; the gallery also turns off interaction).
struct NowFeedWidgetView: View {

    let kind: NowWidgetKind
    let section: TodayFeedSection
    var isTwoColumns = false
    /// The gallery's preview: the first 2 items and the "See all" footer.
    var isPreview = false
    /// Dismiss (press and hold) on Live and Needs attention (off in edit
    /// mode and in previews).
    var isSwipeEnabled = true
    /// The accounts' names: items of two accounts or more show under one
    /// header per account. Empty (previews): never grouped.
    var accounts: NowAccountDirectory = .empty
    var onHeaderTap: (() -> Void)?
    var onOpen: (TodayFeedCard) -> Void = { _ in }
    var onDismiss: (TodayFeedCard, NowDismissMethod) -> Void = { _, _ in }
    var onSeeAll: () -> Void = {}

    /// Items a preview shows.
    static let previewItemCount = 2

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var cards: [TodayFeedCard] {
        isPreview ? Array(section.cards.prefix(Self.previewItemCount)) : section.cards
    }

    /// The shown cards by account (after the cap, so the widget shows the
    /// same cards grouped or not).
    private var accountSections: [NowAccountSection<TodayFeedCard>] {
        let directory = isPreview || !kind.groupsByAccount ? NowAccountDirectory.empty : accounts
        return directory.sections(cards) { $0.card.source.accountId }
    }

    var body: some View {
        NowWidgetView(kind: kind, onHeaderTap: onHeaderTap) {
            if cards.isEmpty {
                NowWidgetEmptyView(kind: kind)
            } else {
                buildContent()
            }
        } footer: {
            if section.canSeeAll {
                NowWidgetSeeAllButton(kind: kind, total: section.total) { onSeeAll() }
            }
        }
    }

    @ViewBuilder
    private func buildContent() -> some View {
        switch section.section {
        case .numbers:
            buildMetrics()
        case .reviews:
            NowAccountSectionsView(kind: kind, sections: accountSections) { items in
                buildReviewCarousel(items)
            }
        case .live, .attention, .activity:
            NowAccountSectionsView(kind: kind, sections: accountSections) { items in
                ForEach(items) { item in
                    TodayFeedCardView(item: item) { onOpen(item) }
                        .nowDismissContextMenu(isEnabled: isSwipeEnabled && !isPreview && item.card.section.isDismissible) { method in
                            onDismiss(item, method)
                        }
                }
            }
        }
    }

    private func buildMetrics() -> some View {
        let count = TodayLayout.metricColumnCount(isRegularWidth: horizontalSizeClass == .regular, isTwoColumns: isTwoColumns,
                                                  isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: count), spacing: 12) {
            ForEach(cards) { item in
                if case .metric(let metric) = item.card.content {
                    TodayMetricTileView(metric: metric) { onOpen(item) }
                }
            }
        }
    }

    private func buildReviewCarousel(_ items: [TodayFeedCard]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(items) { item in
                    if case .review(let review) = item.card.content {
                        TodayReviewCardView(item: item, review: review) { onOpen(item) }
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

// MARK: - Any widget

/// A widget of Now whatever its kind: one of the five section widgets, or a
/// Phase D widget (rows…). Now and the Widgets gallery render it; the
/// gallery passes `isPreview` (2 items, no context menu, no interaction).
struct NowBoardWidgetView: View {

    let kind: NowWidgetKind
    let content: NowWidgetBody
    /// The pinned target's name, after the title.
    var subtitle: String?
    var isTwoColumns = false
    var isPreview = false
    var isSwipeEnabled = true
    /// The accounts' names, to group a widget's items by account.
    var accounts: NowAccountDirectory = .empty
    var onHeaderTap: (() -> Void)?
    var onOpen: (TodayFeedCard) -> Void = { _ in }
    var onOpenRow: (NowWidgetRow) -> Void = { _ in }
    var onOpenSummary: (NowWidgetElement) -> Void = { _ in }
    var onDismiss: (TodayFeedCard, NowDismissMethod) -> Void = { _, _ in }
    var onSeeAll: () -> Void = {}

    init(kind: NowWidgetKind, content: NowWidgetBody, subtitle: String? = nil, isTwoColumns: Bool = false,
         isPreview: Bool = false, isSwipeEnabled: Bool = true, accounts: NowAccountDirectory = .empty,
         onHeaderTap: (() -> Void)? = nil,
         onOpen: @escaping (TodayFeedCard) -> Void = { _ in }, onOpenRow: @escaping (NowWidgetRow) -> Void = { _ in },
         onOpenSummary: @escaping (NowWidgetElement) -> Void = { _ in },
         onDismiss: @escaping (TodayFeedCard, NowDismissMethod) -> Void = { _, _ in }, onSeeAll: @escaping () -> Void = {}) {
        self.kind = kind
        self.content = content
        self.subtitle = subtitle
        self.isTwoColumns = isTwoColumns
        self.isPreview = isPreview
        self.isSwipeEnabled = isSwipeEnabled
        self.accounts = accounts
        self.onHeaderTap = onHeaderTap
        self.onOpen = onOpen
        self.onOpenRow = onOpenRow
        self.onOpenSummary = onOpenSummary
        self.onDismiss = onDismiss
        self.onSeeAll = onSeeAll
    }

    var body: some View {
        switch content {
        case .section(let section):
            NowFeedWidgetView(kind: kind, section: section, isTwoColumns: isTwoColumns, isPreview: isPreview,
                              isSwipeEnabled: isSwipeEnabled, accounts: accounts, onHeaderTap: onHeaderTap, onOpen: onOpen,
                              onDismiss: onDismiss, onSeeAll: onSeeAll)
        case .rows(let rows):
            NowRowsWidgetView(kind: kind, rows: rows, subtitle: subtitle, isPreview: isPreview, accounts: accounts,
                              onHeaderTap: onHeaderTap, onOpen: onOpenRow, onSeeAll: onSeeAll)
        case .realtime(let project):
            NowSummaryWidgetFrame(kind: kind, subtitle: subtitle ?? project.name, isEmpty: content.isEmpty,
                                  onHeaderTap: onHeaderTap) {
                NowRealtimeView(project: project) { onOpenSummary(.heroValue) }
            }
        case .stability(let project):
            NowSummaryWidgetFrame(kind: kind, subtitle: subtitle ?? project.name, isEmpty: content.isEmpty,
                                  onHeaderTap: onHeaderTap) {
                NowStabilityView(project: project, rowLimit: isPreview ? 2 : NowFirebaseProject.stabilityRowLimit,
                                 onValue: { onOpenSummary(.heroValue) }, onRow: { onOpenSummary(.heroRow) })
            }
        case .remoteConfig(let project):
            NowSummaryWidgetFrame(kind: kind, subtitle: subtitle ?? project.name, isEmpty: content.isEmpty,
                                  onHeaderTap: onHeaderTap) {
                if let summary = project.remoteConfig {
                    NowRemoteConfigView(summary: summary) { onOpenSummary(.row) }
                }
            }
        case .ratings(let summary):
            NowSummaryWidgetFrame(kind: kind, subtitle: subtitle, isEmpty: content.isEmpty, onHeaderTap: onHeaderTap) {
                NowRatingsView(summary: summary, rowLimit: isPreview ? 3 : 5,
                               onValue: { onOpenSummary(.heroValue) }, onRow: { onOpenSummary(.heroRow) })
            }
        case .project(let spotlight):
            NowSummaryWidgetFrame(kind: kind, subtitle: subtitle ?? content.targetName, isEmpty: content.isEmpty,
                                  onHeaderTap: onHeaderTap) {
                NowWidgetRowsView(rows: spotlight.rows) { onOpenRow($0) }
            }
        case .unavailable:
            NowSummaryWidgetFrame(kind: kind, subtitle: subtitle, isEmpty: true, onHeaderTap: nil) {
                EmptyView()
            }
        }
    }
}

// MARK: - Rows widget

/// A Phase D list widget: at most `NowWidgetLayout.listItemLimit` rows (2 in
/// a preview), then "See all · N".
struct NowRowsWidgetView: View {

    let kind: NowWidgetKind
    let rows: [NowWidgetRow]
    var subtitle: String?
    var isPreview = false
    /// The accounts' names: rows of two accounts or more show under one
    /// header per account. Empty (previews): never grouped.
    var accounts: NowAccountDirectory = .empty
    var onHeaderTap: (() -> Void)?
    var onOpen: (NowWidgetRow) -> Void = { _ in }
    var onSeeAll: () -> Void = {}


    /// The shown rows by account (after the cap).
    private var accountSections: [NowAccountSection<NowWidgetRow>] {
        let directory = isPreview || !kind.groupsByAccount ? NowAccountDirectory.empty : accounts
        return directory.sections(shown, accountId: \.accountId)
    }

    private var shown: [NowWidgetRow] {
        Array(rows.prefix(isPreview ? NowFeedWidgetView.previewItemCount : NowWidgetLayout.listItemLimit))
    }

    var body: some View {
        NowWidgetView(kind: kind, subtitle: subtitle, onHeaderTap: onHeaderTap) {
            if shown.isEmpty {
                NowWidgetEmptyView(kind: kind)
            } else {
                NowAccountSectionsView(kind: kind, sections: accountSections) { rows in
                    NowWidgetRowsView(rows: rows, onOpen: onOpen)
                }
            }
        } footer: {
            if kind.isList, !rows.isEmpty {
                NowWidgetSeeAllButton(kind: kind, total: rows.count) { onSeeAll() }
            }
        }
    }
}

// MARK: - Summary widget

/// A summary widget of Phase D (Realtime, Stability…): its header, its
/// content or its empty text, no "See all".
struct NowSummaryWidgetFrame<Content: View>: View {

    let kind: NowWidgetKind
    var subtitle: String?
    let isEmpty: Bool
    var onHeaderTap: (() -> Void)?
    @ViewBuilder let content: () -> Content


    var body: some View {
        NowWidgetView(kind: kind, subtitle: subtitle, onHeaderTap: onHeaderTap) {
            if isEmpty {
                NowWidgetEmptyView(kind: kind)
            } else {
                content()
            }
        }
    }
}
