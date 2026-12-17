import Foundation

/// One widget on screen: its configuration and the section it shows.
struct NowFeedWidget: Identifiable, Hashable {
    let configuration: NowWidgetConfiguration
    let section: TodayFeedSection

    var id: UUID { configuration.id }
    var kind: NowWidgetKind { configuration.kind }
    /// Nothing to show: the widget shows its empty text (edit mode only).
    var isEmpty: Bool { section.cards.isEmpty }
}

/// What Now shows: the layout's widgets, in its order, each with its built
/// section (plan `now-tab.md` §2, task A4). Pure.
enum NowWidgetBoard {

    /// A widget whose kind isn't built yet is skipped. A kind removed from the
    /// layout is never shown, whatever the feed has.
    ///
    /// - Parameter includesEmpty: edit mode passes `true`: every widget of
    ///   the layout shows, a widget without cards with its empty text, so the
    ///   user can still move or remove it. Browsing, a widget whose section
    ///   has no card is not shown (`today.md` §9 rule 4).
    static func widgets(layout: NowWidgetLayout, feed: TodayFeed, includesEmpty: Bool = false) -> [NowFeedWidget] {
        layout.widgets.compactMap { configuration in
            guard configuration.kind.isAvailable, let kind = configuration.kind.section else { return nil }
            if let section = feed.section(kind) {
                return NowFeedWidget(configuration: configuration, section: section)
            }
            guard includesEmpty else { return nil }
            return NowFeedWidget(configuration: configuration, section: TodayFeedSection(section: kind, cards: [], allCards: []))
        }
    }
}
