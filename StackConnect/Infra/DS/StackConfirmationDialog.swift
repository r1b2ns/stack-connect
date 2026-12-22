import SwiftUI

/// What a confirmation asks: its title, message and the confirming button.
struct StackConfirmation: Equatable {
    let title: String
    let message: String
    let confirmTitle: String
    var isDestructive = false
    /// The dismissing button's title ("Cancel" by default).
    var cancelTitle: String = String(localized: "Cancel")
    /// The confirming button's accessibility identifier (UI tests).
    var confirmIdentifier: String?
}

extension View {
    /// A confirmation anchored to **this** view: attach it to the button,
    /// row or menu owner that asks, never to the screen's `List`/`Form`.
    ///
    /// On iOS 26 `.confirmationDialog` is a popover pointing at the view the
    /// modifier is attached to; attached to a whole screen it shows at the
    /// top, far from the tapped control. On iOS 17–18 (iPhone) it stays an
    /// action sheet at the bottom either way.
    ///
    /// `isPresented` should read the owner's live state: SwiftUI writes
    /// `false` through it once any button closed the dialog, so its setter
    /// must ignore that write after `onConfirm` already cleared the state.
    /// Dismissing (Cancel, tap outside) goes through the same setter. The
    /// write can also come *before* the confirming action runs: `onConfirm`
    /// must not read state that setter clears (capture what it needs, or use
    /// `stackConfirmationAlert(presenting:confirmation:isPresented:onConfirm:)`).
    func stackConfirmationDialog(
        _ confirmation: StackConfirmation?,
        isPresented: Binding<Bool>,
        onConfirm: @escaping () -> Void
    ) -> some View {
        confirmationDialog(
            confirmation?.title ?? "",
            isPresented: Binding(
                get: { isPresented.wrappedValue && confirmation != nil },
                set: { isPresented.wrappedValue = $0 }
            ),
            titleVisibility: .visible,
            presenting: confirmation
        ) { confirmation in
            Button(confirmation.confirmTitle, role: confirmation.isDestructive ? .destructive : nil) {
                onConfirm()
            }
            .accessibilityIdentifier(confirmation.confirmIdentifier ?? "stackConfirmation.confirm")
            Button(confirmation.cancelTitle, role: .cancel) {
                isPresented.wrappedValue = false
            }
        } message: { confirmation in
            Text(confirmation.message)
        }
    }
}

extension View {
    /// The same confirmation as a centered alert, for a confirmation asked by
    /// a **list row** (swipe action). Attach it to the `List` (or the screen),
    /// never to the row: a row-anchored dialog dies with the row's cell when
    /// the swipe closes or the list redraws, before the user can confirm.
    ///
    /// `isPresented` follows the same rules as `stackConfirmationDialog`.
    func stackConfirmationAlert(
        _ confirmation: StackConfirmation?,
        isPresented: Binding<Bool>,
        onConfirm: @escaping () -> Void
    ) -> some View {
        stackConfirmationAlert(
            presenting: confirmation,
            confirmation: { $0 },
            isPresented: isPresented,
            onConfirm: { _ in onConfirm() }
        )
    }

    /// The alert confirmation for one `item` (the row being deleted, ...).
    /// `onConfirm` receives the item the alert **presented**.
    ///
    /// Use it whenever the owner clears its pending item when the binding is
    /// set to `false`: SwiftUI writes `false` through `isPresented` *before*
    /// the tapped button's action runs, so the action can no longer read the
    /// pending item from the owner's state (it is already `nil`). The item
    /// SwiftUI hands to the actions is the one captured at presentation.
    ///
    /// `onCancel` runs only for the cancel button (to track it, say).
    func stackConfirmationAlert<Item>(
        presenting item: Item?,
        confirmation: @escaping (Item) -> StackConfirmation,
        isPresented: Binding<Bool>,
        onCancel: @escaping () -> Void = {},
        onConfirm: @escaping (Item) -> Void
    ) -> some View {
        alert(
            item.map(confirmation)?.title ?? "",
            isPresented: Binding(
                get: { isPresented.wrappedValue && item != nil },
                set: { isPresented.wrappedValue = $0 }
            ),
            presenting: item
        ) { item in
            let confirmation = confirmation(item)
            Button(confirmation.confirmTitle, role: confirmation.isDestructive ? .destructive : nil) {
                onConfirm(item)
            }
            .accessibilityIdentifier(confirmation.confirmIdentifier ?? "stackConfirmation.confirm")
            Button(confirmation.cancelTitle, role: .cancel) {
                isPresented.wrappedValue = false
                onCancel()
            }
        } message: { item in
            Text(confirmation(item).message)
        }
    }
}
