import SwiftUI

/// The leading part of a Design System row: `StackIconTile` (the iOS
/// Settings style colored tile with a white SF Symbol), then the title and an
/// optional caption subtitle. Shared by `StackListRow` (navigation rows),
/// `StackToggleRow` and the label of a `Picker` row, so every row of a list
/// draws its icon the same way.
///
/// Inside a disabled control (`.disabled(true)`) it reads as unavailable:
/// dimmed tile and secondary title.
struct StackRowLabel: View {

    @Environment(\.isEnabled) private var isEnabled

    let icon: String
    let iconColor: Color
    let title: String
    /// A secondary line under the title. `nil` keeps the single-line label.
    var subtitle: String? = nil
    /// The title's color while enabled (e.g. `.red` for a destructive row).
    var titleColor: Color = .primary
    /// Shows `StackNewBadge` right after the title.
    var isNew = false
    /// A custom capsule after the title (e.g. Settings' Audit "NEW"), drawn
    /// in blue. Ignored when `isNew` is set.
    var titleBadge: String? = nil
    /// The color of `titleBadge` (e.g. green for a release's "Latest").
    var titleBadgeColor: Color = .blue

    var body: some View {
        HStack(spacing: 12) {
            StackIconTile(systemName: icon, color: iconColor)
                .opacity(isEnabled ? 1 : 0.4)

            if let subtitle {
                VStack(alignment: .leading, spacing: 2) {
                    buildTitle()
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                buildTitle()
            }
        }
    }

    /// The title, followed by its badge when there is one.
    @ViewBuilder
    private func buildTitle() -> some View {
        let text = Text(title)
            .font(.body)
            .foregroundStyle(isEnabled ? titleColor : .secondary)
        if isNew {
            HStack(spacing: 8) {
                text.layoutPriority(1)
                StackNewBadge()
                    .fixedSize()
            }
        } else if let titleBadge {
            HStack(spacing: 6) {
                text.layoutPriority(1)
                StackCapsuleBadge(title: titleBadge, color: titleBadgeColor)
                    .fixedSize()
            }
        } else {
            text
        }
    }
}
