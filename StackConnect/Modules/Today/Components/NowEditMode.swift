import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Editable widget

/// A widget of Now in edit mode (plan `now-tab.md` §4): it jiggles, shows a
/// red "−" (44 pt) that asks to remove it, and its content no longer reacts
/// to taps (nothing navigates, nothing is swiped). VoiceOver reads it as one
/// element named after the widget, with "Move up", "Move down" and "Remove".
/// Drag to reorder happens on the same layer.
///
/// The content keeps one view identity whether editing or not (no `if`
/// around it): only layers over it come and go, so its scroll positions
/// and swipe state survive edit mode.
struct NowEditableWidget: ViewModifier {

    let kind: NowWidgetKind
    let isEditing: Bool
    let isAlternatePhase: Bool
    let onRemove: () -> Void
    /// VoiceOver "Move up" / "Move down"; nil at the top / bottom.
    var onMoveUp: (() -> Void)?
    var onMoveDown: (() -> Void)?
    /// Drag to reorder; nil when the widget can't be dragged.
    var reorder: NowWidgetReorder?

    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

    func body(content: Content) -> some View {
        ZStack(alignment: .topLeading) {
            content
                // In edit mode the layer above is the widget's one element.
                .accessibilityHidden(isEditing)
                .overlay(alignment: reorder?.marker == .below ? .bottom : .top) {
                    if isEditing, reorder?.marker != nil {
                        buildDropMarker()
                    }
                }
                // Taps land here in edit mode, so no card, header or
                // "See all" under it opens anything.
                .overlay {
                    if isEditing {
                        buildEditLayer(content)
                    }
                }
            if isEditing {
                buildRemoveButton()
                    .offset(x: -16, y: -16)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .nowJiggle(isActive: isEditing, isAlternatePhase: isAlternatePhase)
    }

    @ViewBuilder
    private func buildEditLayer(_ content: Content) -> some View {
        let layer = Color.clear
            .contentShape(Rectangle())
            .accessibilityElement()
            .accessibilityLabel(NowWidgetCopy.title(kind))
            .accessibilityHint(NowEditCopy.widgetHint(voiceOver: voiceOverEnabled))
            .accessibilityActions {
                if let onMoveUp {
                    Button(NowEditCopy.moveUp, action: onMoveUp)
                }
                if let onMoveDown {
                    Button(NowEditCopy.moveDown, action: onMoveDown)
                }
                Button(NowEditCopy.remove, action: onRemove)
            }
        if let reorder {
            layer
                .draggable(NowWidgetDragItem(id: reorder.id)) {
                    content
                        .frame(width: 280)
                        .opacity(0.9)
                        .onAppear(perform: reorder.onDragStart)
                        // The preview goes when the drag ends, dropped or
                        // cancelled: the dragged widget is forgotten.
                        .onDisappear(perform: reorder.onDragEnd)
                }
                .dropDestination(for: NowWidgetDragItem.self) { items, _ in
                    guard let dragged = items.first else { return false }
                    return reorder.onDrop(dragged.id)
                } isTargeted: { reorder.onTargeted($0) }
        } else {
            layer
        }
    }

    private func buildDropMarker() -> some View {
        Capsule()
            .fill(Color.accentColor)
            .frame(height: 4)
            .padding(.horizontal, 4)
            .offset(y: reorder?.marker == .below ? 12 : -12)
            .accessibilityHidden(true)
    }

    private func buildRemoveButton() -> some View {
        Button(action: onRemove) {
            Image(systemName: "minus.circle.fill")
                .font(.title2)
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .red)
                .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(NowEditCopy.removeLabel(NowWidgetCopy.title(kind)))
        .accessibilityIdentifier("now.widget.\(kind.analyticsValue).remove")
    }
}

extension View {
    func nowEditableWidget(kind: NowWidgetKind, isEditing: Bool, isAlternatePhase: Bool,
                           onMoveUp: (() -> Void)? = nil, onMoveDown: (() -> Void)? = nil,
                           reorder: NowWidgetReorder? = nil,
                           onRemove: @escaping () -> Void) -> some View {
        modifier(NowEditableWidget(kind: kind, isEditing: isEditing, isAlternatePhase: isAlternatePhase,
                                   onRemove: onRemove, onMoveUp: onMoveUp, onMoveDown: onMoveDown, reorder: reorder))
    }
}

// MARK: - Reorder

/// Where a dragged widget would land: a bar above or below the widget it
/// hovers.
enum NowDropMarker: Hashable {
    case above
    case below
}

/// What a dragged widget carries: its id, in a type of the app's own, so
/// only Now's widgets can be dropped on Now (no text from elsewhere) and the
/// id is never offered to other apps as text.
struct NowWidgetDragItem: Codable, Hashable, Transferable {
    let id: UUID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .nowWidget)
    }
}

extension UTType {
    /// A Now widget being dragged (declared in the app's Info.plist).
    static let nowWidget = UTType(exportedAs: "zeroSixteen.stackconnect.now-widget")
}

/// Drag to reorder in edit mode (plan `now-tab.md` §4, iOS 17
/// `.draggable` / `.dropDestination`): a drop on another widget makes the
/// dragged one take that widget's place. `marker` is the insertion bar to
/// draw while a drag hovers this widget.
struct NowWidgetReorder {
    let id: UUID
    let marker: NowDropMarker?
    let onDragStart: () -> Void
    /// The drag ended, dropped or cancelled.
    let onDragEnd: () -> Void
    let onTargeted: (Bool) -> Void
    let onDrop: (UUID) -> Bool
}

// MARK: - Hint

/// The line under the bar in edit mode.
struct NowEditHint: View {
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

    var body: some View {
        Text(NowEditCopy.widgetHint(voiceOver: voiceOverEnabled))
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("now.edit.hint")
    }
}

// MARK: - Empty layout

/// Every widget was removed: a dashed card with "Add Widgets" (the Widgets
/// gallery).
struct NowEmptyLayoutCard: View {

    let onAddWidgets: () -> Void

    var body: some View {
        StackDashedCard(
            systemImage: "square.stack",
            title: NowEditCopy.emptyTitle,
            message: NowEditCopy.emptyMessage,
            actionTitle: NowEditCopy.addWidgets,
            action: onAddWidgets
        )
        .accessibilityIdentifier("now.emptyLayout")
    }
}

// MARK: - Removal alert

extension View {
    /// The confirmation before a widget leaves Now, shared by edit mode's
    /// "−" and the gallery's Remove: Remove (destructive) or Cancel. The
    /// widget is removed only by `onConfirm`.
    func nowWidgetRemovalAlert(
        _ removal: NowWidgetRemoval?,
        onConfirm: @escaping (NowWidgetRemoval) -> Void,
        onCancel: @escaping (NowWidgetRemoval) -> Void,
        onClose: @escaping () -> Void
    ) -> some View {
        alert(
            removal.map { NowEditCopy.removeTitle(NowWidgetCopy.title($0.kind)) } ?? "",
            isPresented: Binding(get: { removal != nil }, set: { if !$0 { onClose() } }),
            presenting: removal
        ) { removal in
            Button(NowEditCopy.remove, role: .destructive) { onConfirm(removal) }
                .accessibilityIdentifier("now.removeWidget.confirm")
            Button(String(localized: "Cancel"), role: .cancel) { onCancel(removal) }
        } message: { _ in
            Text(NowEditCopy.removeMessage)
        }
    }
}

// MARK: - Copy

enum NowEditCopy {

    static var title: String {
        String(localized: "now.edit.title", defaultValue: "Edit Now",
               comment: "Now: navigation title while the widgets are edited (long press). \"Now\" is the product name of the tab, never translated.")
    }

    static var done: String {
        String(localized: "now.edit.done", defaultValue: "OK",
               comment: "Now: button that leaves edit mode (the changes are already saved).")
    }

    static var addWidget: String {
        String(localized: "now.edit.addWidget", defaultValue: "Add Widget",
               comment: "Now: VoiceOver label of the + button in edit mode; opens the Widgets gallery.")
    }

    static var hint: String {
        String(localized: "now.edit.hint", defaultValue: "Drag to reorder · tap − to remove",
               comment: "Now: one line of help under the bar in edit mode. The − is the red minus button of each widget.")
    }

    /// The edit hint: drags are not available to VoiceOver, so with it on
    /// the hint names the Move Up / Move Down actions instead.
    static func widgetHint(voiceOver: Bool) -> String {
        voiceOver ? voiceOverHint : hint
    }

    static var voiceOverHint: String {
        String(localized: "now.edit.hint.voiceOver", defaultValue: "Use the Move Up and Move Down actions to reorder · Remove to take a widget off",
               comment: "Now: help in edit mode while VoiceOver is on (it can't drag). Move Up, Move Down and Remove are the VoiceOver actions of each widget.")
    }

    /// The VoiceOver action on Now and the gallery's button that enter edit
    /// mode (a long press does it otherwise).
    static var editWidgets: String {
        String(localized: "now.edit.enter", defaultValue: "Edit Widgets",
               comment: "Now: VoiceOver action on the Now screen, item of the press-and-hold menu of a Live or Needs Attention card, and button of the Widgets gallery; all enter edit mode, where widgets are moved and removed.")
    }

    static var moveUp: String {
        String(localized: "now.widget.moveUp", defaultValue: "Move Up",
               comment: "Now: VoiceOver action of a widget in edit mode; moves it one place up.")
    }

    static var moveDown: String {
        String(localized: "now.widget.moveDown", defaultValue: "Move Down",
               comment: "Now: VoiceOver action of a widget in edit mode; moves it one place down.")
    }

    static var remove: String {
        String(localized: "now.widget.remove", defaultValue: "Remove",
               comment: "Now: button that removes a widget from Now (confirmation alert, Widgets gallery, VoiceOver action).")
    }

    static func removeLabel(_ widget: String) -> String {
        String(localized: "now.widget.remove.label", defaultValue: "Remove \(widget)",
               comment: "Now: VoiceOver label of the red minus button of a widget in edit mode. The argument is the widget's name.")
    }

    static func removeTitle(_ widget: String) -> String {
        String(localized: "now.widget.remove.title", defaultValue: "Remove “\(widget)”?",
               comment: "Now: title of the alert that confirms removing a widget from Now. The argument is the widget's name.")
    }

    static var removeMessage: String {
        String(localized: "now.widget.remove.message", defaultValue: "It leaves your Now. You can add it again from Widgets.",
               comment: "Now: message of the alert that confirms removing a widget. \"Now\" is the product name of the tab, never translated; Widgets is the gallery of widgets.")
    }

    static var emptyTitle: String {
        String(localized: "now.empty.title", defaultValue: "Your Now is empty",
               comment: "Now: title shown when the user removed every widget. \"Now\" is the product name of the tab, never translated.")
    }

    static var emptyMessage: String {
        String(localized: "now.empty.message", defaultValue: "Add widgets to see numbers, reviews, pipelines and releases here.",
               comment: "Now: message shown when the user removed every widget.")
    }

    static var addWidgets: String {
        String(localized: "now.empty.addWidgets", defaultValue: "Add Widgets",
               comment: "Now: button shown when the user removed every widget; opens the Widgets gallery.")
    }
}
