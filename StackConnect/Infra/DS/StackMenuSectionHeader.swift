import SwiftUI

/// A list section header with a trailing "…" menu for the section's own
/// actions (rename, delete, …): `{title} ——— (…)`.
struct StackMenuSectionHeader<MenuItems: View>: View {

    let title: String
    /// VoiceOver label of the menu button ("Group Options").
    let menuAccessibilityLabel: String
    var headerIdentifier: String?
    var menuIdentifier: String?
    @ViewBuilder let menuItems: () -> MenuItems

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(headerIdentifier ?? "stackMenuSectionHeader.title")

            Spacer(minLength: 8)

            Menu {
                menuItems()
            } label: {
                Image(systemName: "ellipsis.circle")
                    .imageScale(.large)
                    .contentShape(Rectangle())
            }
            .textCase(nil)
            .accessibilityLabel(menuAccessibilityLabel)
            .accessibilityIdentifier(menuIdentifier ?? "stackMenuSectionHeader.menu")
        }
    }
}
