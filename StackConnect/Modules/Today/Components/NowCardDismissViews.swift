import SwiftUI

// MARK: - Context menu (Now's board)

/// Dismiss a Live or Needs attention card on Now's board (plan `now-tab.md`
/// §3.3) with the system context menu: press and hold, then "Dismiss". The
/// menu also offers "Edit Widgets" (as the Home Screen does), since a long
/// press on the card shows the menu instead of entering edit mode.
/// VoiceOver gets a "Dismiss" custom action. `isEnabled` false (edit mode,
/// previews) leaves the menu empty, so none shows, without changing the
/// card's identity.
private struct NowDismissContextMenu: ViewModifier {

    let isEnabled: Bool
    let onDismiss: (NowDismissMethod) -> Void
    @Environment(\.nowEnterEditMode) private var enterEditMode

    func body(content: Content) -> some View {
        content
            // The lifted preview keeps the card's rounded corners.
            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 16))
            .contextMenu {
                if isEnabled {
                    Button(role: .destructive) {
                        onDismiss(.contextMenu)
                    } label: {
                        Label(NowDismissCopy.dismiss, systemImage: NowDismissCopy.systemImage)
                    }
                    .accessibilityIdentifier("now.card.dismiss")
                    if let enterEditMode {
                        Button {
                            enterEditMode(.contextMenu)
                        } label: {
                            Label(NowEditCopy.editWidgets, systemImage: "square.grid.2x2")
                        }
                        .accessibilityIdentifier("now.card.editWidgets")
                    }
                }
            }
            .accessibilityActions {
                if isEnabled {
                    Button(NowDismissCopy.dismiss) { onDismiss(.voiceover) }
                }
            }
    }
}

// MARK: - Swipe actions (full lists)

/// Dismiss a Live or Needs attention row of a full list with the system
/// swipe actions: swipe left, then the red Dismiss button, or a full swipe.
/// VoiceOver lists the swipe action itself.
private struct NowDismissSwipeAction: ViewModifier {

    let isEnabled: Bool
    let onDismiss: (NowDismissMethod) -> Void

    func body(content: Content) -> some View {
        content
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                if isEnabled {
                    Button(role: .destructive) {
                        onDismiss(.swipe)
                    } label: {
                        Label(NowDismissCopy.dismiss, systemImage: NowDismissCopy.systemImage)
                    }
                    .accessibilityIdentifier("now.card.dismiss")
                }
            }
    }
}

extension View {
    /// Press and hold, "Dismiss" (Now's board: Live, Needs attention).
    func nowDismissContextMenu(isEnabled: Bool, onDismiss: @escaping (NowDismissMethod) -> Void) -> some View {
        modifier(NowDismissContextMenu(isEnabled: isEnabled, onDismiss: onDismiss))
    }

    /// Swipe left, "Dismiss" (a full list's `List` row).
    func nowDismissSwipeAction(isEnabled: Bool, onDismiss: @escaping (NowDismissMethod) -> Void) -> some View {
        modifier(NowDismissSwipeAction(isEnabled: isEnabled, onDismiss: onDismiss))
    }

    /// The Undo toast after a dismissal: about 4 s (longer with VoiceOver),
    /// Undo brings the card back.
    func nowUndoToast(_ undo: NowDismissUndo?, onUndo: @escaping () -> Void, onExpire: @escaping (NowDismissUndo) -> Void) -> some View {
        modifier(NowUndoToastModifier(undo: undo, onUndo: onUndo, onExpire: onExpire))
    }
}

// MARK: - Edit mode entry

extension NowWidgetKind {
    /// Live and Needs attention: their cards are dismissed from a context
    /// menu (press and hold), so a long press on them doesn't enter edit
    /// mode.
    var hasDismissibleCards: Bool { section?.isDismissible ?? false }
}

private struct NowEnterEditModeKey: EnvironmentKey {
    static let defaultValue: ((NowEditModeSource) -> Void)? = nil
}

extension EnvironmentValues {
    /// Enters Now's edit mode (the cards' context menu, the dismissable
    /// widgets' headers); `nil` where edit mode can't be entered (a full
    /// list, a preview, edit mode).
    var nowEnterEditMode: ((NowEditModeSource) -> Void)? {
        get { self[NowEnterEditModeKey.self] }
        set { self[NowEnterEditModeKey.self] = newValue }
    }
}

// MARK: - Card surface

private struct NowCardsArePlainKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The cards sit in a `List` (a full list): no card background, the
    /// list's row draws it.
    var nowCardsArePlain: Bool {
        get { self[NowCardsArePlainKey.self] }
        set { self[NowCardsArePlainKey.self] = newValue }
    }
}

/// A Today card's surface: the `stackSurface` card on Now, a plain row
/// inside a full list's `List`.
private struct NowCardSurfaceModifier: ViewModifier {

    let padding: CGFloat
    @Environment(\.nowCardsArePlain) private var isPlain

    func body(content: Content) -> some View {
        if isPlain {
            content
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        } else {
            content.stackSurface(padding: padding)
        }
    }
}

extension View {
    /// `stackSurface` on Now; a plain row in a full list.
    func nowCardSurface(padding: CGFloat = 14) -> some View {
        modifier(NowCardSurfaceModifier(padding: padding))
    }
}

// MARK: - Undo toast

private struct NowUndoToastModifier: ViewModifier {

    let undo: NowDismissUndo?
    let onUndo: () -> Void
    let onExpire: (NowDismissUndo) -> Void
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let undo {
                    StackUndoToast(message: NowDismissCopy.dismissed, undoTitle: NowDismissCopy.undo, onUndo: onUndo)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 16)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                        .task(id: undo.id) {
                            try? await Task.sleep(for: voiceOverEnabled ? NowDismissUndo.accessibleDuration : NowDismissUndo.duration)
                            guard !Task.isCancelled else { return }
                            onExpire(undo)
                        }
                        .onAppear {
                            AccessibilityNotification.Announcement(NowDismissCopy.dismissed).post()
                        }
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.3), value: undo)
    }
}

// MARK: - Copy

enum NowDismissCopy {

    /// The Dismiss item of a card's context menu / swipe actions, and the
    /// VoiceOver action.
    static var dismiss: String {
        String(localized: "now.card.dismiss", defaultValue: "Dismiss",
               comment: "Now: action on a Live or Needs Attention card (its press-and-hold menu, its swipe action in the full list, and its VoiceOver action). It hides the card from Now; nothing changes in the store or the code host.")
    }

    static let systemImage = "eye.slash"

    /// The toast after a dismissal.
    static var dismissed: String {
        String(localized: "now.card.dismissed", defaultValue: "Card dismissed",
               comment: "Now: toast shown for a few seconds after a card was dismissed, next to an Undo button.")
    }

    /// The toast's button that brings the card back.
    static var undo: String {
        String(localized: "now.card.undo", defaultValue: "Undo",
               comment: "Now: button of the toast after a card was dismissed; brings the card back.")
    }
}
