import SwiftUI

/// Design System toggle row: `StackRowLabel` (icon tile, title, optional
/// subtitle) with a trailing `Toggle`, matching `StackListRow`'s look.
/// Apply `.disabled(_:)` / `.accessibilityIdentifier(_:)` from the caller.
struct StackToggleRow: View {

    let icon: String
    let iconColor: Color
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool

    init(
        icon: String,
        iconColor: Color,
        title: String,
        subtitle: String? = nil,
        isOn: Binding<Bool>
    ) {
        self.icon = icon
        self.iconColor = iconColor
        self.title = title
        self.subtitle = subtitle
        self._isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            StackRowLabel(icon: icon, iconColor: iconColor, title: title, subtitle: subtitle)
        }
    }
}
