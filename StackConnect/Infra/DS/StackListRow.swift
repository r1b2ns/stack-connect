import SwiftUI

/// Reusable Design System list row with the layout
/// `{icon} {title} ——— [badge] {chevron}` used across
/// navigational lists (e.g. `AppDetailView`'s General / App Store /
/// TestFlight sections).
/// Render it as the `label` of a `Button`/`NavigationLink`; the tap and
/// navigation logic belong to the caller.
///
/// Inside a disabled control (`.disabled(true)`) the row reads as
/// unavailable: dimmed icon, secondary title, no chevron. Say why in the
/// section footer (e.g. App Detail's Analytics for an account added with
/// email and password, see `AccountFeature`).
struct StackListRow: View {

    @Environment(\.isEnabled) private var isEnabled

    /// Optional trailing accessory shown just before the chevron.
    enum Badge {
        case exclamation
    }

    let icon: String
    let iconColor: Color
    let title: String
    var badge: Badge? = nil
    /// A secondary line under the title (e.g. Add Account's "How It Works"
    /// entry). `nil` keeps the single-line row.
    var subtitle: String? = nil
    /// A short trailing value before the badge and chevron, in secondary
    /// text ("6 open", the action of a picker row). `nil`: none.
    var value: String? = nil
    /// Opens a page outside the app: `↗` instead of the chevron.
    var opensExternally = false
    /// Shows `StackNewBadge` right after the title.
    var isNew = false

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

            Spacer()

            if let value {
                Text(value)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            if case .exclamation = badge {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(.orange)
                    .font(.body)
            }

            if isEnabled {
                Image(systemName: opensExternally ? "arrow.up.right.square" : "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(opensExternally)
            }
        }
    }

    /// The title, followed by `StackNewBadge` when `isNew`.
    @ViewBuilder
    private func buildTitle() -> some View {
        let text = Text(title)
            .font(.body)
            .foregroundStyle(isEnabled ? .primary : .secondary)
        if isNew {
            HStack(spacing: 8) {
                text
                StackNewBadge()
            }
        } else {
            text
        }
    }
}
