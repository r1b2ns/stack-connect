import Combine
import SwiftUI

// MARK: - Tap gate

/// Tells a card's button whether a tap may navigate: not while its swipe is
/// open or being dragged, nor right after a drag ends (the touch that ended
/// a swipe is not a tap). Set by `NowSwipeToDismiss`; read at tap time.
@MainActor
final class NowSwipeTapGate {

    /// How long after a drag ends a tap is still ignored.
    static let settleInterval: TimeInterval = 0.35

    fileprivate(set) var isOpen = false
    private(set) var isDragging = false
    /// The drag under way is horizontal (decided on its first change), so
    /// it swipes; a vertical one belongs to the scroll view. `nil` without
    /// a drag.
    private(set) var isHorizontal: Bool?
    private(set) var lastDragEndedAt: Date?
    private let now: () -> Date

    init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    var allowsTap: Bool {
        guard !isOpen, !isDragging else { return false }
        guard let lastDragEndedAt else { return true }
        return now().timeIntervalSince(lastDragEndedAt) > Self.settleInterval
    }

    /// A drag moved by `translation`: whether it swipes the card.
    func dragChanged(_ translation: CGSize) -> Bool {
        if isHorizontal == nil {
            isHorizontal = abs(translation.width) > abs(translation.height)
        }
        guard isHorizontal == true else { return false }
        isDragging = true
        return true
    }

    /// The drag ended (`onEnded`): whether it was a swipe. The drag state is
    /// cleared either way.
    func dragEnded() -> Bool {
        let wasSwipe = isHorizontal == true
        isHorizontal = nil
        isDragging = false
        if wasSwipe { lastDragEndedAt = now() }
        return wasSwipe
    }

    /// The drag stopped without `onEnded` (the system cancelled it): its
    /// state is cleared so taps work again. `true` when a drag was under
    /// way (the card must go back to where it rests).
    func dragInterrupted() -> Bool {
        guard isHorizontal != nil || isDragging else { return false }
        isHorizontal = nil
        isDragging = false
        lastDragEndedAt = now()
        return true
    }

    /// The card settled (closed, open or dismissed).
    func settled() {
        lastDragEndedAt = now()
    }

    /// Off or gone: no drag, closed.
    func reset() {
        isHorizontal = nil
        isDragging = false
        isOpen = false
    }
}

// MARK: - Tracker

/// The swipes open on one screen (Now, a full list): while one is open,
/// nothing navigates, and a tap anywhere else closes it (plan `now-tab.md`
/// §4.2).
@MainActor
final class NowSwipeTracker: ObservableObject {

    private var openSwipes = Set<UUID>()
    /// Bumped to ask every open swipe to close.
    @Published private(set) var closeRequest = 0

    var isAnyOpen: Bool { !openSwipes.isEmpty }

    fileprivate func setOpen(_ isOpen: Bool, id: UUID) {
        if isOpen {
            openSwipes.insert(id)
        } else {
            openSwipes.remove(id)
        }
    }

    /// Runs `action` when no swipe is open; otherwise closes them instead.
    func perform(_ action: () -> Void) {
        guard isAnyOpen else { return action() }
        closeRequest += 1
    }
}

extension Optional where Wrapped == NowSwipeTracker {
    /// The screen's tracker or none: while a swipe of the screen is open, a
    /// tap closes it instead of running `action`; without a tracker (a
    /// screen without swipes) `action` runs.
    @MainActor
    func perform(_ action: () -> Void) {
        if let tracker = self {
            tracker.perform(action)
        } else {
            action()
        }
    }
}

private struct NowSwipeTrackerKey: EnvironmentKey {
    static let defaultValue: NowSwipeTracker? = nil
}

private struct NowSwipeTapGateKey: EnvironmentKey {
    static let defaultValue: NowSwipeTapGate? = nil
}

extension EnvironmentValues {
    /// The gate of the swipe the view sits in; `nil` outside one.
    var nowSwipeTapGate: NowSwipeTapGate? {
        get { self[NowSwipeTapGateKey.self] }
        set { self[NowSwipeTapGateKey.self] = newValue }
    }

    /// The screen's swipes; `nil` on a screen without any.
    var nowSwipeTracker: NowSwipeTracker? {
        get { self[NowSwipeTrackerKey.self] }
        set { self[NowSwipeTrackerKey.self] = newValue }
    }
}

extension Optional where Wrapped == NowSwipeTapGate {
    /// Runs `action` unless the card's own swipe holds the tap, or another
    /// swipe of the screen is open (which then closes).
    @MainActor
    func perform(_ action: () -> Void, tracker: NowSwipeTracker?) {
        guard self?.allowsTap ?? true else { return }
        if let tracker {
            tracker.perform(action)
        } else {
            action()
        }
    }
}

// MARK: - Modifier

/// Swipe to dismiss a Live or Needs attention card (plan `now-tab.md` §3.3):
/// swiping left reveals a red Dismiss button, a full swipe dismisses
/// directly, VoiceOver gets a "Dismiss" custom action. `isEnabled` turns it
/// all off (edit mode, Phase C) without changing the card's view identity:
/// only the gesture and the action go, and an open swipe closes.
struct NowSwipeToDismiss: ViewModifier {

    let isEnabled: Bool
    let onDismiss: (NowDismissMethod) -> Void

    /// Width of the revealed button.
    static let buttonWidth: CGFloat = 96
    /// Past this share of the card's width, letting go dismisses.
    static let fullSwipeRatio: CGFloat = 0.55
    private static let cornerRadius: CGFloat = 16

    @State private var offset: CGFloat = 0
    @State private var width: CGFloat = 0
    @State private var gate = NowSwipeTapGate()
    @State private var id = UUID()
    /// True while a drag is under way; SwiftUI resets it when the drag ends
    /// *or is cancelled* (`onEnded` only runs for the former).
    @GestureState private var isDragActive = false
    @Environment(\.nowSwipeTracker) private var tracker
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        // One view tree whether enabled or not (an `if` would give the card
        // a new identity, losing its state when edit mode toggles).
        ZStack(alignment: .trailing) {
            if offset < 0 {
                buildDismissButton()
            }
            content
                .environment(\.nowSwipeTapGate, gate)
                .offset(x: offset)
                // While open, a tap on the card closes it instead of opening
                // the card.
                .overlay {
                    if offset < 0 {
                        Color.clear
                            .contentShape(Rectangle())
                            .offset(x: offset)
                            .onTapGesture { close() }
                            .accessibilityHidden(true)
                    }
                }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        // Off: the drag no longer starts; the content's own gestures stay.
        .simultaneousGesture(dragGesture, including: isEnabled ? .all : .subviews)
        .onReceive(tracker?.$closeRequest.dropFirst().eraseToAnyPublisher() ?? Empty().eraseToAnyPublisher()) { _ in
            if gate.isOpen { close() }
        }
        // A drag the system cancelled (a sheet, an alert, a call…) never
        // reaches `onEnded`: put the card back where it rests.
        .onChange(of: isDragActive) { _, active in
            if !active { settleInterruptedDrag() }
        }
        // Edit mode: an open swipe closes, so it can't reappear open later.
        .onChange(of: isEnabled) { _, enabled in
            if !enabled { reset() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { settleInterruptedDrag() }
        }
        .onDisappear { reset() }
        .accessibilityActions {
            if isEnabled {
                Button(NowSwipeCopy.dismiss) { onDismiss(.voiceover) }
            }
        }
    }

    private func buildDismissButton() -> some View {
        Button {
            dismiss(.button)
        } label: {
            Text(NowSwipeCopy.dismiss)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 8)
                .frame(width: max(Self.buttonWidth, -offset))
                .frame(maxHeight: .infinity)
                .background(Color.red, in: RoundedRectangle(cornerRadius: Self.cornerRadius))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // VoiceOver uses the custom action on the card instead.
        .accessibilityHidden(true)
        .accessibilityIdentifier("now.card.dismiss")
    }

    // MARK: Gesture

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 20, coordinateSpace: .local)
            .updating($isDragActive) { _, active, _ in active = true }
            .onChanged { value in
                guard gate.dragChanged(value.translation) else { return }
                let start: CGFloat = gate.isOpen ? -Self.buttonWidth : 0
                offset = min(0, start + value.translation.width)
            }
            .onEnded { value in
                guard gate.dragEnded() else { return }
                let start: CGFloat = gate.isOpen ? -Self.buttonWidth : 0
                let travelled = -(start + value.translation.width)
                let predicted = -(start + value.predictedEndTranslation.width)
                if width > 0, max(travelled, predicted * 0.8) > width * Self.fullSwipeRatio {
                    dismiss(.fullSwipe)
                } else if travelled > Self.buttonWidth / 2 {
                    animate { offset = -Self.buttonWidth }
                    setOpen(true)
                } else {
                    close()
                }
            }
    }

    // MARK: Actions

    private func dismiss(_ method: NowDismissMethod) {
        animate { offset = -max(width, Self.buttonWidth) }
        setOpen(false)
        gate.settled()
        onDismiss(method)
    }

    private func close() {
        animate { offset = 0 }
        setOpen(false)
        gate.settled()
    }

    /// After a drag that ended without `onEnded` (cancelled): the drag
    /// state is cleared, so taps work again, and the card goes back to open
    /// or closed. Nothing to do after a normal end (`onEnded` cleared it).
    private func settleInterruptedDrag() {
        guard gate.dragInterrupted() else { return }
        if gate.isOpen {
            animate { offset = -Self.buttonWidth }
        } else {
            close()
        }
    }

    /// Closed, no drag under way (off, or gone from screen).
    private func reset() {
        gate.reset()
        offset = 0
        tracker?.setOpen(false, id: id)
    }

    private func setOpen(_ isOpen: Bool) {
        gate.isOpen = isOpen
        tracker?.setOpen(isOpen, id: id)
    }

    private func animate(_ change: () -> Void) {
        if reduceMotion {
            change()
        } else {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.9), change)
        }
    }
}

extension View {
    /// Swipe to dismiss (Live, Needs attention). `isEnabled` false turns the
    /// swipe and its VoiceOver action off and closes an open swipe (edit
    /// mode), keeping the card's identity.
    func nowSwipeToDismiss(isEnabled: Bool, onDismiss: @escaping (NowDismissMethod) -> Void) -> some View {
        modifier(NowSwipeToDismiss(isEnabled: isEnabled, onDismiss: onDismiss))
    }

    /// The Undo toast after a dismissal: about 4 s (longer with VoiceOver),
    /// Undo brings the card back.
    func nowUndoToast(_ undo: NowDismissUndo?, onUndo: @escaping () -> Void, onExpire: @escaping (NowDismissUndo) -> Void) -> some View {
        modifier(NowUndoToastModifier(undo: undo, onUndo: onUndo, onExpire: onExpire))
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
                    StackUndoToast(message: NowSwipeCopy.dismissed, undoTitle: NowSwipeCopy.undo, onUndo: onUndo)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 16)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                        .task(id: undo.id) {
                            try? await Task.sleep(for: voiceOverEnabled ? NowDismissUndo.accessibleDuration : NowDismissUndo.duration)
                            guard !Task.isCancelled else { return }
                            onExpire(undo)
                        }
                        .onAppear {
                            AccessibilityNotification.Announcement(NowSwipeCopy.dismissed).post()
                        }
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.3), value: undo)
    }
}

// MARK: - Copy

enum NowSwipeCopy {

    /// The red button a swipe reveals, and the VoiceOver action.
    static var dismiss: String {
        String(localized: "now.card.dismiss", defaultValue: "Dismiss",
               comment: "Now: button revealed by swiping a Live or Needs Attention card to the left, and its VoiceOver action. It hides the card from Now; nothing changes in the store or the code host.")
    }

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

    /// The full list's help line for Live and Needs attention.
    static var help: String {
        String(localized: "now.widgetList.swipeHelp", defaultValue: "Swipe left on an item to dismiss it.",
               comment: "Now: one line of help under the title of the Live and Needs Attention full lists.")
    }
}
