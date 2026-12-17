import Foundation

/// One widget on screen: its configuration and the section it shows.
struct NowFeedWidget: Identifiable, Hashable {
    let configuration: NowWidgetConfiguration
    let section: TodayFeedSection

    var id: UUID { configuration.id }
    var kind: NowWidgetKind { configuration.kind }
}

/// What Now shows: the layout's widgets, in its order, each with its built
/// section (plan `now-tab.md` §2, task A4). Pure.
enum NowWidgetBoard {

    /// A widget whose kind isn't built yet, or whose section has no card
    /// (an empty section is not shown, `today.md` §9 rule 4), is skipped.
    /// A kind removed from the layout is never shown, whatever the feed has.
    static func widgets(layout: NowWidgetLayout, feed: TodayFeed) -> [NowFeedWidget] {
        layout.widgets.compactMap { configuration in
            guard configuration.kind.isAvailable,
                  let kind = configuration.kind.section,
                  let section = feed.section(kind) else { return nil }
            return NowFeedWidget(configuration: configuration, section: section)
        }
    }
}
