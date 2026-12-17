import SwiftUI

/// The detail screens' top-right pair (App Store Connect app, Google Play
/// app, repository home, store app): the pin toggle — filled and tinted once
/// pinned — and a "…" menu with Show / Hide, in one navigation bar group.
///
/// In the navigation bar, not a bottom toolbar: one would be drawn over the
/// tab bar on iOS 26 (HIG).
///
/// The taps are tracked by the screen's ViewModel (button tap and outcome),
/// so this only forwards them. Accessibility identifiers:
/// `<identifierPrefix>.favorite` (the pin) and `<identifierPrefix>.actions`
/// (the menu).
struct StackPinHideToolbar: ToolbarContent {

    let isPinned: Bool
    let isHidden: Bool
    /// "appDetail" → `appDetail.favorite`, `appDetail.actions`.
    let identifierPrefix: String
    let onTogglePin: () -> Void
    let onToggleHide: () -> Void

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button(action: onTogglePin) {
                Image(systemName: StackPinAction.stateSystemImage(isPinned: isPinned))
                    .foregroundStyle(isPinned ? AnyShapeStyle(StackPinAction.tint) : AnyShapeStyle(.secondary))
            }
            .accessibilityLabel(StackPinAction.title(isPinned: isPinned))
            .accessibilityIdentifier("\(identifierPrefix).favorite")

            Menu {
                Button(action: onToggleHide) {
                    Label(StackHideAction.title(isHidden: isHidden),
                          systemImage: StackHideAction.systemImage(isHidden: isHidden))
                }
                .accessibilityIdentifier("\(identifierPrefix).hide")
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel(String(localized: "Actions"))
            .accessibilityIdentifier("\(identifierPrefix).actions")
        }
    }
}
