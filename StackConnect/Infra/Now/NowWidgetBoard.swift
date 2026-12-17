import Foundation

/// One widget on screen: its configuration and what it shows.
struct NowFeedWidget: Identifiable, Hashable {
    let configuration: NowWidgetConfiguration
    let body: NowWidgetBody

    var id: UUID { configuration.id }
    var kind: NowWidgetKind { configuration.kind }
    /// The Today section, for the five current kinds.
    var section: TodayFeedSection? { body.section }
    /// The pinned target's name, after the title.
    var subtitle: String? { body.targetName }
    /// Nothing to show: the widget shows its empty text (edit mode only).
    var isEmpty: Bool { body.isEmpty }
}

/// What Now shows: the layout's widgets, in its order, each with its built
/// section or rows (plan `now-tab.md` §2, task A4). Pure.
enum NowWidgetBoard {

    /// A widget whose kind isn't built yet is skipped. A kind removed from the
    /// layout is never shown, whatever the feed has.
    ///
    /// - Parameter includesEmpty: edit mode passes `true`: every widget of
    ///   the layout shows, a widget with nothing to show with its empty
    ///   text, so the user can still move or remove it. Browsing, an empty
    ///   widget is not shown (`today.md` §9 rule 4).
    ///   A widget that can't show anything now (`NowWidgetBody.unavailable`,
    ///   e.g. Project spotlight with the projects feature off) shows only
    ///   in edit mode.
    static func widgets(layout: NowWidgetLayout, feed: TodayFeed, data: NowWidgetData = .empty,
                        includesEmpty: Bool = false) -> [NowFeedWidget] {
        layout.widgets.compactMap { configuration in
            guard configuration.kind.isAvailable else { return nil }
            let body = body(for: configuration, feed: feed, data: data) ?? .unavailable
            guard includesEmpty || !body.isEmpty else { return nil }
            return NowFeedWidget(configuration: configuration, body: body)
        }
    }

    /// The layout's widgets that can show something some day (not
    /// `.unavailable`): Now is empty without any, quiet when none has
    /// anything to show right now.
    static func displayableCount(layout: NowWidgetLayout, feed: TodayFeed, data: NowWidgetData) -> Int {
        layout.widgets.filter { configuration in
            configuration.kind.isAvailable && body(for: configuration, feed: feed, data: data) != nil
        }.count
    }

    /// The widget's content: its Today section (an empty one when the feed
    /// has none) or its rows.
    static func body(for configuration: NowWidgetConfiguration, feed: TodayFeed, data: NowWidgetData) -> NowWidgetBody? {
        if let kind = configuration.kind.section {
            return .section(feed.section(kind) ?? TodayFeedSection(section: kind, cards: [], allCards: []))
        }
        return data.body(for: configuration)
    }
}
