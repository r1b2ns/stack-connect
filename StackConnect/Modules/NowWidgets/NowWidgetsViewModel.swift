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
    /// What the Phase D widgets show (their previews), and the account
    /// types the user has connected.
    var widgetData: NowWidgetData { get }
    @discardableResult
    func addWidget(_ kind: NowWidgetKind, target: NowWidgetTarget?) -> Bool
    @discardableResult
    func removeWidget(id: UUID) -> Bool
    /// The gallery opened: every kind is read for its previews (Now reads
    /// only its layout's kinds otherwise), then the data is current.
    func galleryOpened() async
    /// The gallery closed: back to reading the layout's kinds.
    func galleryClosed()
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
    let preview: NowWidgetBody?
    /// No account of a type that feeds the kind is connected (Q5): the entry
    /// stays listed with a "Connect …" preview and button instead of Add.
    var connect: NowWidgetConnect? = nil
    /// A target-pinning kind: something it can pin isn't on Now yet, so the
    /// entry offers Add (one widget per target).
    var hasFreeTarget = false

    var id: NowWidgetKind { kind }

    /// What the entry's button does.
    var action: NowWidgetGalleryAction {
        if connect != nil, !isOnNow { return .connect }
        if kind.pinsTarget, hasFreeTarget { return .add }
        return isOnNow ? .remove : .add
    }
}

enum NowWidgetGalleryAction: Hashable {
    case add, remove, connect
}

/// After Add on a target-pinning kind: which Firebase project (or project)
/// the new widget pins. After Remove on a kind with several widgets: which
/// of them leaves Now.
struct NowWidgetTargetRequest: Identifiable, Hashable {
    enum Purpose: Hashable {
        case add
        case remove
    }

    struct Choice: Identifiable, Hashable {
        let option: NowWidgetTargetOption
        /// Already pinned by a widget of the kind: one widget per target.
        let isOnNow: Bool
        /// Removing: the widget that pins this target.
        var widgetId: UUID? = nil

        var id: NowWidgetTarget { option.target }
    }

    let kind: NowWidgetKind
    let choices: [Choice]
    var purpose: Purpose = .add

    var id: NowWidgetKind { kind }
}

/// What a gallery entry without a feeding account offers: the account
/// wizard, at the type step or at the one type that feeds the kind.
struct NowWidgetConnect: Hashable {
    let kind: NowWidgetKind

    /// `nil` when an account of a feeding type is connected (or any account
    /// feeds the kind).
    init?(kind: NowWidgetKind, connected: Set<ProviderType>) {
        guard !kind.accountTypes.isEmpty, kind.accountTypes.isDisjoint(with: connected) else { return nil }
        self.kind = kind
    }

    /// Where the account wizard starts.
    var wizardEntry: AccountWizardEntry {
        if kind.accountTypes.count == 1, let type = kind.accountTypes.first {
            return .kind(.provider(type))
        }
        return .chooseKind
    }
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
    /// The target picker after Add on a target-pinning kind.
    var targetRequest: NowWidgetTargetRequest?
}

// MARK: - Protocol

@MainActor
protocol NowWidgetsViewModelProtocol: ObservableObject {
    var uiState: NowWidgetsUiState { get }
    /// The sheet appeared: `now_widgets_opened` (once).
    func appeared()
    /// Reads every kind's preview data, then rebuilds the entries.
    func loadPreviews() async
    /// The sheet went away.
    func disappeared()
    /// Add: the widget goes to the end of Now (saved); the entry shows
    /// Remove. The sheet stays open.
    func add(_ kind: NowWidgetKind)
    /// The target picker's choice: the widget pinning it goes to the end of
    /// Now (saved); the picker closes.
    func add(_ kind: NowWidgetKind, target: NowWidgetTarget)
    /// The target picker was closed without a choice.
    func cancelTargetPicker()
    /// Remove: asks to confirm (the same alert as edit mode's "−"). A kind
    /// with several widgets (one per target) first asks which one.
    func askToRemove(_ kind: NowWidgetKind)
    /// A choice of the target picker: Add pins it, Remove asks to confirm
    /// removing its widget once the picker is gone.
    func pick(_ choice: NowWidgetTargetRequest.Choice, in request: NowWidgetTargetRequest)
    /// The target picker is gone: a removal picked in it asks to confirm.
    func targetPickerDismissed()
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
    /// A removal picked in the target picker, confirmed once the picker is
    /// gone (an alert can't show over a sheet that is closing).
    private var removalAfterPicker: NowWidgetRemoval?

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

    func loadPreviews() async {
        await editor?.galleryOpened()
        rebuild()
    }

    func disappeared() {
        editor?.galleryClosed()
    }

    func add(_ kind: NowWidgetKind) {
        if kind.pinsTarget {
            guard let editor else { return }
            let pinned = Set(editor.widgetLayout.widgets.filter { $0.kind == kind }.compactMap(\.target))
            uiState.targetRequest = NowWidgetTargetRequest(kind: kind, choices: editor.widgetData.targets(for: kind).map {
                NowWidgetTargetRequest.Choice(option: $0, isOnNow: pinned.contains($0.target))
            })
            return
        }
        commitAdd(kind, target: nil)
    }

    func add(_ kind: NowWidgetKind, target: NowWidgetTarget) {
        uiState.targetRequest = nil
        commitAdd(kind, target: target)
    }

    func cancelTargetPicker() {
        uiState.targetRequest = nil
    }

    private func commitAdd(_ kind: NowWidgetKind, target: NowWidgetTarget?) {
        guard let editor, editor.addWidget(kind, target: target) else { return }
        analytics.track(.action(.nowWidgetAdded, on: .nowWidgets, parameters: [
            AnalyticsParameterKey.kind: .string(kind.analyticsValue),
            AnalyticsParameterKey.source: .string(source.rawValue)
        ]))
        rebuild()
    }

    func askToRemove(_ kind: NowWidgetKind) {
        guard let editor else { return }
        let widgets = editor.widgetLayout.widgets.filter { $0.kind == kind }
        guard let first = widgets.first else { return }
        guard widgets.count > 1 else {
            uiState.pendingRemoval = NowWidgetRemoval(id: first.id, kind: kind, source: .gallery)
            return
        }
        let options = editor.widgetData.targets(for: kind)
        let choices: [NowWidgetTargetRequest.Choice] = widgets.compactMap { widget in
            guard let target = widget.target else { return nil }
            let option = options.first { $0.target == target }
                ?? NowWidgetTargetOption(target: target, name: Self.fallbackName(target), detail: nil)
            return NowWidgetTargetRequest.Choice(option: option, isOnNow: true, widgetId: widget.id)
        }
        uiState.targetRequest = NowWidgetTargetRequest(kind: kind, choices: choices, purpose: .remove)
    }

    func pick(_ choice: NowWidgetTargetRequest.Choice, in request: NowWidgetTargetRequest) {
        switch request.purpose {
        case .add:
            add(request.kind, target: choice.option.target)
        case .remove:
            uiState.targetRequest = nil
            guard let widgetId = choice.widgetId else { return }
            removalAfterPicker = NowWidgetRemoval(id: widgetId, kind: request.kind, source: .gallery)
        }
    }

    func targetPickerDismissed() {
        guard let removal = removalAfterPicker else { return }
        removalAfterPicker = nil
        uiState.pendingRemoval = removal
    }

    /// A pinned target the data no longer lists (a project gone): its id.
    private static func fallbackName(_ target: NowWidgetTarget) -> String {
        switch target {
        case .firebaseProject(_, let projectId): return projectId
        case .project(let id):                   return id.uuidString
        }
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
        let data = editor?.widgetData ?? .empty
        uiState.sections = Self.sections(layout: layout, feed: feed, data: data)
    }

    /// The groups with at least one kind offered; each kind with its state
    /// and preview. Pure.
    static func sections(layout: NowWidgetLayout, feed: TodayFeed, data: NowWidgetData = .empty) -> [NowWidgetGallerySection] {
        NowWidgetGalleryGroup.allCases.compactMap { group in
            let entries = group.kinds.filter { isOffered($0, data: data) }.map { kind in
                NowWidgetGalleryEntry(kind: kind, isOnNow: layout.contains(kind),
                                      preview: preview(of: kind, feed: feed, data: data),
                                      connect: NowWidgetConnect(kind: kind, connected: data.connectedProviders),
                                      hasFreeTarget: hasFreeTarget(kind, layout: layout, data: data))
            }
            return entries.isEmpty ? nil : NowWidgetGallerySection(group: group, entries: entries)
        }
    }

    /// Built, and for Project spotlight the projects feature on with a
    /// project to pin.
    static func isOffered(_ kind: NowWidgetKind, data: NowWidgetData) -> Bool {
        guard kind.isAvailable else { return false }
        return kind != .projectSpotlight || data.offersProjectSpotlight
    }

    /// A target-pinning kind with a target no widget of it pins yet.
    private static func hasFreeTarget(_ kind: NowWidgetKind, layout: NowWidgetLayout, data: NowWidgetData) -> Bool {
        guard kind.pinsTarget else { return false }
        let pinned = Set(layout.widgets.filter { $0.kind == kind }.compactMap(\.target))
        return data.targets(for: kind).contains { !pinned.contains($0.target) }
    }

    /// The kind's widget built from the user's data; nil when it has
    /// nothing to show.
    private static func preview(of kind: NowWidgetKind, feed: TodayFeed, data: NowWidgetData) -> NowWidgetBody? {
        if let section = kind.section {
            return feed.section(section).map(NowWidgetBody.section)
        }
        guard let body = data.body(for: NowWidgetConfiguration(kind: kind)), !body.isEmpty else { return nil }
        return body
    }
}
