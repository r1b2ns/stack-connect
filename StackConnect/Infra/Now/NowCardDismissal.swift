import Foundation
import StackProtocols

/// How a card was dismissed (`now_card_dismissed`'s `method`).
enum NowDismissMethod: String, Sendable {
    /// Swiped all the way.
    case fullSwipe = "full_swipe"
    /// Swiped open, then the red Dismiss button.
    case button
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

    /// Writes the change to the stored read state (read, change, save), so
    /// what the other screen saved meanwhile is kept.
    static func save(_ cardId: String, dismissed: Bool, store: TodayReadStateStoring) async {
        var stored = await store.load()
        if dismissed {
            stored.dismiss(cardId)
        } else {
            stored.undismiss(cardId)
        }
        await store.save(stored)
    }
}
