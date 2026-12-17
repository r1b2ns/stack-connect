import Foundation
import StackProtocols

// MARK: - Mode

/// Now browses, or edits its widgets (plan `now-tab.md` §4): a long press
/// enters edit mode, OK leaves it.
enum NowMode: Hashable, Sendable {
    case browsing
    case editing
}

/// How edit mode was entered (`source` of `now_edit_mode_entered`, fixed
/// values).
enum NowEditModeSource: String, Sendable {
    case longPress = "long_press"
    /// The "Edit Widgets" VoiceOver action of Now.
    case voiceOver = "voiceover"
    /// "Edit Widgets" in the Widgets gallery.
    case gallery
    /// "Edit Widgets" in a Live or Needs attention card's context menu
    /// (press and hold on those cards shows the menu).
    case contextMenu = "context_menu"
}

// MARK: - Removal

/// Where a widget's removal was asked (`source` of `now_widget_removed` /
/// `now_widget_remove_cancelled`, fixed values).
enum NowWidgetRemovalSource: String, Sendable {
    /// The red "−" of edit mode.
    case editMode = "edit_mode"
    /// Remove in the Widgets gallery.
    case gallery
}

/// A widget waiting for the user to confirm its removal: the alert shows
/// while it is set, and the widget leaves Now only after Remove.
struct NowWidgetRemoval: Identifiable, Hashable, Sendable {
    /// The widget (`NowWidgetConfiguration.id`).
    let id: UUID
    let kind: NowWidgetKind
    let source: NowWidgetRemovalSource
}

extension NowWidgetRemoval {

    /// `now_widget_removed` (sent after the user confirmed).
    func removedEvent(on screen: AnalyticsScreen) -> AnalyticsEvent {
        .action(.nowWidgetRemoved, on: screen, parameters: parameters)
    }

    /// `now_widget_remove_cancelled`.
    func cancelledEvent(on screen: AnalyticsScreen) -> AnalyticsEvent {
        .action(.nowWidgetRemoveCancelled, on: screen, parameters: parameters)
    }

    private var parameters: [String: AnalyticsValue] {
        [
            AnalyticsParameterKey.kind: .string(kind.analyticsValue),
            AnalyticsParameterKey.source: .string(source.rawValue)
        ]
    }
}

// MARK: - Widgets gallery

/// Where the Widgets gallery was opened (`source` of `now_widgets_opened`
/// and `now_widget_added`, fixed values).
enum NowWidgetsSource: String, Sendable {
    /// The top-right button of Now.
    case toolbar
    /// The + of edit mode.
    case editMode = "edit_mode"
    /// "Add Widgets" after every widget was removed.
    case emptyState = "empty_state"
}

/// One presentation of the Widgets gallery.
struct NowWidgetsRequest: Identifiable, Hashable, Sendable {
    let id: UUID
    let source: NowWidgetsSource

    init(id: UUID = UUID(), source: NowWidgetsSource) {
        self.id = id
        self.source = source
    }
}
