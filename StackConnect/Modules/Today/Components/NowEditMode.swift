import SwiftUI

// MARK: - Editable widget

/// A widget of Now in edit mode (plan `now-tab.md` §4): it jiggles, shows a
/// red "−" (44 pt) that asks to remove it, and its content no longer reacts
/// to taps (nothing navigates, nothing is swiped). VoiceOver reads it as one
/// element named after the widget, with a "Remove" action. Outside edit mode
/// the widget is untouched.
struct NowEditableWidget: ViewModifier {

    let kind: NowWidgetKind
    let isEditing: Bool
    let isAlternatePhase: Bool
    let onRemove: () -> Void
    /// VoiceOver "Move up" / "Move down"; nil at the top / bottom.
    var onMoveUp: (() -> Void)?
    var onMoveDown: (() -> Void)?

    func body(content: Content) -> some View {
        ZStack(alignment: .topLeading) {
            content
                // Taps land here in edit mode, so no card, header or
                // "See all" under it opens anything.
                .overlay {
                    if isEditing {
                        Color.clear
                            .contentShape(Rectangle())
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityElement(children: isEditing ? .ignore : .contain)
                .modifier(EditAccessibility(isEditing: isEditing, kind: kind, onRemove: onRemove,
                                            onMoveUp: onMoveUp, onMoveDown: onMoveDown))
            if isEditing {
                buildRemoveButton()
                    .offset(x: -16, y: -16)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .nowJiggle(isActive: isEditing, isAlternatePhase: isAlternatePhase)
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

    /// In edit mode the widget is one element: its name, "Move up", "Move
    /// down" (drags are not available to VoiceOver) and "Remove".
    private struct EditAccessibility: ViewModifier {
        let isEditing: Bool
        let kind: NowWidgetKind
        let onRemove: () -> Void
        let onMoveUp: (() -> Void)?
        let onMoveDown: (() -> Void)?

        func body(content: Content) -> some View {
            if isEditing {
                content
                    .accessibilityLabel(NowWidgetCopy.title(kind))
                    .accessibilityHint(NowEditCopy.hint)
                    .accessibilityActions {
                        if let onMoveUp {
                            Button(NowEditCopy.moveUp, action: onMoveUp)
                        }
                        if let onMoveDown {
                            Button(NowEditCopy.moveDown, action: onMoveDown)
                        }
                        Button(NowEditCopy.remove, action: onRemove)
                    }
            } else {
                content
            }
        }
    }
}

extension View {
    func nowEditableWidget(kind: NowWidgetKind, isEditing: Bool, isAlternatePhase: Bool,
                           onMoveUp: (() -> Void)? = nil, onMoveDown: (() -> Void)? = nil,
                           onRemove: @escaping () -> Void) -> some View {
        modifier(NowEditableWidget(kind: kind, isEditing: isEditing, isAlternatePhase: isAlternatePhase,
                                   onRemove: onRemove, onMoveUp: onMoveUp, onMoveDown: onMoveDown))
    }
}

// MARK: - Reorder

/// Where a dragged widget would land: a bar above or below the widget it
/// hovers.
enum NowDropMarker: Hashable {
    case above
    case below
}

/// Drag to reorder in edit mode (plan `now-tab.md` §4, iOS 17
/// `.draggable` / `.dropDestination`): the widget is dragged by its id; a
/// drop on another widget makes it take that widget's place. `marker` is the
/// insertion bar to draw while a drag hovers this widget.
struct NowWidgetReorder: ViewModifier {

    let id: UUID
    let isEditing: Bool
    let marker: NowDropMarker?
    let onDragStart: () -> Void
    let onTargeted: (Bool) -> Void
    let onDrop: (UUID) -> Bool

    func body(content: Content) -> some View {
        if isEditing {
            content
                .overlay(alignment: marker == .below ? .bottom : .top) {
                    if marker != nil {
                        Capsule()
                            .fill(Color.accentColor)
                            .frame(height: 4)
                            .padding(.horizontal, 4)
                            .offset(y: marker == .below ? 12 : -12)
                            .accessibilityHidden(true)
                    }
                }
                .draggable(id.uuidString) {
                    content
                        .frame(width: 280)
                        .opacity(0.9)
                        .onAppear(perform: onDragStart)
                }
                .dropDestination(for: String.self) { items, _ in
                    guard let dragged = items.first.flatMap(UUID.init(uuidString:)) else { return false }
                    return onDrop(dragged)
                } isTargeted: { onTargeted($0) }
        } else {
            content
        }
    }
}

// MARK: - Hint

/// The line under the bar in edit mode.
struct NowEditHint: View {
    var body: some View {
        Text(NowEditCopy.hint)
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
