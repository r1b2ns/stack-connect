import Foundation
import StackProtocols

// MARK: - Editing seam

/// What the Widgets gallery needs from Now: its layout, its feed (the
/// previews are built from the user's own data) and the layout changes,
/// which Now saves. `TodayViewModel` is the one implementation.
@MainActor
protocol NowWidgetLayoutEditing: AnyObject {
    var widgetLayout: NowWidgetLayout { get }
    var widgetFeed: TodayFeed { get }
    @discardableResult
    func addWidget(_ kind: NowWidgetKind, target: NowWidgetTarget?) -> Bool
    @discardableResult
    func removeWidget(id: UUID) -> Bool
}

// MARK: - Groups

/// The gallery's sections (plan `now-tab.md` §4), in order.
enum NowWidgetGalleryGroup: String, CaseIterable, Hashable, Sendable {
    case essentials, stores, code, growth, projects

    /// Every kind of the group, in the gallery's order (Live first).
    var kinds: [NowWidgetKind] {
        switch self {
        case .essentials: return [.live, .attention, .numbers, .activity, .reviews]
        case .stores:     return [.releaseRadar, .ratings, .betaFeedback, .expirations]
        case .code:       return [.pipelinesHealth, .pullRequests]
        case .growth:     return [.realtime, .stability, .remoteConfig]
        case .projects:   return [.projectSpotlight]
        }
    }
}

// MARK: - UiState

/// One widget of the gallery.
struct NowWidgetGalleryEntry: Identifiable, Hashable {
    let kind: NowWidgetKind
    /// On Now: the entry shows Remove, else Add.
    let isOnNow: Bool
    /// The widget's content built from the user's data; nil when it has
    /// nothing to show yet.
    let preview: TodayFeedSection?

    var id: NowWidgetKind { kind }
}

struct NowWidgetGallerySection: Identifiable, Hashable {
    let group: NowWidgetGalleryGroup
    let entries: [NowWidgetGalleryEntry]

    var id: NowWidgetGalleryGroup { group }
}

struct NowWidgetsUiState {
    var sections: [NowWidgetGallerySection] = []
    /// The widget whose removal waits for the user's confirmation.
    var pendingRemoval: NowWidgetRemoval?
}

// MARK: - Protocol

@MainActor
protocol NowWidgetsViewModelProtocol: ObservableObject {
    var uiState: NowWidgetsUiState { get }
    /// The sheet appeared: `now_widgets_opened` (once).
    func appeared()
    /// Add: the widget goes to the end of Now (saved); the entry shows
    /// Remove. The sheet stays open.
    func add(_ kind: NowWidgetKind)
    /// Remove: asks to confirm (the same alert as edit mode's "−").
    func askToRemove(_ kind: NowWidgetKind)
    func confirmRemoval(_ removal: NowWidgetRemoval)
    func cancelRemoval(_ removal: NowWidgetRemoval)
    func clearPendingRemoval()
}

// MARK: - Implementation

/// The Widgets gallery of Now (plan `now-tab.md` §4, task C3): every kind
/// offered so far, grouped, with a live preview and Add / Remove.
@MainActor
final class NowWidgetsViewModel: NowWidgetsViewModelProtocol {

    @Published private(set) var uiState = NowWidgetsUiState()

    private let source: NowWidgetsSource
    private weak var editor: NowWidgetLayoutEditing?
    private let analytics: AnalyticsTracking
    private var hasTrackedOpening = false

    init(source: NowWidgetsSource, editor: NowWidgetLayoutEditing, analytics: AnalyticsTracking = AnalyticsService.shared) {
        self.source = source
        self.editor = editor
        self.analytics = analytics
        rebuild()
    }

    func appeared() {
        rebuild()
        guard !hasTrackedOpening else { return }
        hasTrackedOpening = true
        analytics.track(.action(.nowWidgetsOpened, on: .nowWidgets, parameters: [
            AnalyticsParameterKey.source: .string(source.rawValue)
        ]))
    }

    func add(_ kind: NowWidgetKind) {
        guard let editor, editor.addWidget(kind, target: nil) else { return }
        analytics.track(.action(.nowWidgetAdded, on: .nowWidgets, parameters: [
            AnalyticsParameterKey.kind: .string(kind.analyticsValue),
            AnalyticsParameterKey.source: .string(source.rawValue)
        ]))
        rebuild()
    }

    func askToRemove(_ kind: NowWidgetKind) {
        guard let widget = editor?.widgetLayout.widgets.first(where: { $0.kind == kind }) else { return }
        uiState.pendingRemoval = NowWidgetRemoval(id: widget.id, kind: widget.kind, source: .gallery)
    }

    func confirmRemoval(_ removal: NowWidgetRemoval) {
        if uiState.pendingRemoval?.id == removal.id { uiState.pendingRemoval = nil }
        guard let editor, editor.removeWidget(id: removal.id) else { return }
        analytics.track(removal.removedEvent(on: .nowWidgets))
        rebuild()
    }

    func cancelRemoval(_ removal: NowWidgetRemoval) {
        if uiState.pendingRemoval?.id == removal.id { uiState.pendingRemoval = nil }
        analytics.track(removal.cancelledEvent(on: .nowWidgets))
    }

    func clearPendingRemoval() {
        uiState.pendingRemoval = nil
    }

    // MARK: Building

    private func rebuild() {
        let layout = editor?.widgetLayout ?? NowWidgetLayout(widgets: [])
        let feed = editor?.widgetFeed ?? .empty
        uiState.sections = Self.sections(layout: layout, feed: feed)
    }

    /// The groups with at least one kind offered; each kind with its state
    /// and preview. Pure.
    static func sections(layout: NowWidgetLayout, feed: TodayFeed) -> [NowWidgetGallerySection] {
        NowWidgetGalleryGroup.allCases.compactMap { group in
            let entries = group.kinds.filter(\.isAvailable).map { kind in
                NowWidgetGalleryEntry(kind: kind, isOnNow: layout.contains(kind),
                                      preview: kind.section.flatMap { feed.section($0) })
            }
            return entries.isEmpty ? nil : NowWidgetGallerySection(group: group, entries: entries)
        }
    }
}
