import Foundation
import StackProtocols

/// How a card was dismissed (`now_card_dismissed`'s `method`).
enum NowDismissMethod: String, Sendable {
    /// A full list's swipe action (swiped open then tapped, or swiped all
    /// the way).
    case swipe
    /// Now's board: press and hold, then Dismiss in the context menu.
    case contextMenu = "context_menu"
    /// The VoiceOver "Dismiss" custom action.
    case voiceover
}

/// The Undo toast after a dismissal (plan `now-tab.md` §3.3, Q3): about 4 s,
/// Undo shows the card again.
struct NowDismissUndo: Identifiable, Hashable, Sendable {
    /// One per dismissal, so a second dismissal restarts the toast's timer.
    let id: UUID
    let cardId: String

    init(id: UUID = UUID(), cardId: String) {
        self.id = id
        self.cardId = cardId
    }

    /// How long the toast stays.
    static let duration: Duration = .seconds(4)
    /// With VoiceOver the toast stays longer, so Undo can be reached.
    static let accessibleDuration: Duration = .seconds(10)
}

/// `now_widget_tap` (plan `now-tab.md` §5), fixed values only.
enum NowWidgetTap {

    static func event(widget: NowWidgetKind, element: NowWidgetElement, destination: TodayDestination,
                      on screen: AnalyticsScreen) -> AnalyticsEvent {
        .action(.nowWidgetTap, on: screen, parameters: [
            AnalyticsParameterKey.widget: .string(widget.analyticsValue),
            AnalyticsParameterKey.element: .string(element.rawValue),
            AnalyticsParameterKey.destination: .string(destination.analyticsRoute)
        ])
    }

    /// Where a widget's title leads: list widgets open their full list (New
    /// reviews keeps All reviews, like its See all, Q9); Numbers opens All
    /// apps until a per-app numbers screen exists (Q14).
    static func headerDestination(_ kind: NowWidgetKind, newSince: Date?) -> TodayDestination {
        switch kind {
        case .reviews: return .allReviews
        case .numbers: return .allApps
        default:       return .nowWidgetList(kind, newSince: newSince)
        }
    }
}

/// What Now and the full lists share to dismiss a card: the stored change
/// and the event. Dismissing only hides the card; it never touches the
/// store or the code host.
enum NowCardDismissal {

    /// `now_card_dismissed`, fixed values only.
    static func event(_ card: TodayCard, method: NowDismissMethod, on screen: AnalyticsScreen) -> AnalyticsEvent {
        .action(.nowCardDismissed, on: screen, parameters: [
            AnalyticsParameterKey.widget: .string(card.section.analyticsValue),
            AnalyticsParameterKey.kind: .string(card.content.analyticsKind),
            AnalyticsParameterKey.provider: .string(card.source.provider.rawValue),
            AnalyticsParameterKey.method: .string(method.rawValue)
        ])
    }

    /// Queues the change on the stored read state (read, change, save, after
    /// every write asked before it), so what the other screen saved
    /// meanwhile is kept and a dismissal and its Undo land in order.
    @MainActor
    @discardableResult
    static func save(_ cardId: String, dismissed: Bool, store: TodayReadStateStoring,
                     queue: TodayReadStateQueue) -> Task<Void, Never> {
        queue.update(store) { stored in
            if dismissed {
                stored.dismiss(cardId)
            } else {
                stored.undismiss(cardId)
            }
        }
    }
}
