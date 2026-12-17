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

    /// The trailing indicator of an enabled row.
    enum Accessory {
        /// `›`: pushes a screen in the app.
        case chevron
        /// `↗`: opens a page outside the app.
        case external
        /// Presents something over the app (e.g. the StackAudit inspector).
        case presents
        /// No indicator (e.g. a destructive action row).
        case none
        /// A lock: the value can't be changed here (e.g. Repository
        /// Settings without the admin role). Shown even when disabled.
        case locked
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
    /// A custom capsule after the title (e.g. Settings' Audit "NEW").
    var titleBadge: String? = nil
    /// The color of `titleBadge` (blue unless set).
    var titleBadgeColor: Color = .blue
    /// The title's color while enabled (e.g. `.red` for a destructive row).
    var titleColor: Color = .primary
    /// Overrides the trailing indicator; `nil` derives it from
    /// `opensExternally` (chevron or `↗`).
    var accessory: Accessory? = nil
    /// Where `value` goes when the title leaves no room for it.
    var valueLayout: ValueLayout = .trailing

    /// How the row places `value`.
    enum ValueLayout {
        /// Always after the title; a long value truncates.
        case trailing
        /// After the title when both fit on one line, else under the title
        /// (as the subtitle's next line), so the value is always readable,
        /// at large Dynamic Type sizes too. For rows whose value matters
        /// (e.g. Repository Settings' read-only values).
        case adaptive
    }

    private var resolvedAccessory: Accessory {
        accessory ?? (opensExternally ? .external : .chevron)
    }

    var body: some View {
        if let value, valueLayout == .adaptive {
            // The first layout that fits without truncating: side by side,
            // then the value under the title.
            ViewThatFits(in: .horizontal) {
                buildRow(subtitle: subtitle, value: value, isValueFixed: true)
                buildRow(subtitle: [subtitle, value].compactMap { $0 }.joined(separator: "\n"), value: nil, isValueFixed: false)
            }
        } else {
            buildRow(subtitle: subtitle, value: value, isValueFixed: false)
        }
    }

    private func buildRow(subtitle: String?, value: String?, isValueFixed: Bool) -> some View {
        HStack(spacing: 12) {
            StackRowLabel(
                icon: icon,
                iconColor: iconColor,
                title: title,
                subtitle: subtitle,
                titleColor: titleColor,
                isNew: isNew,
                titleBadge: titleBadge,
                titleBadgeColor: titleBadgeColor
            )
            // The title (and its badge) takes its width before the value:
            // a long value truncates instead of breaking a one-word title
            // mid-word ("Issu-es" next to "New" and "0 open").
            .layoutPriority(1)

            Spacer(minLength: 8)

            if let value {
                Text(value)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: isValueFixed, vertical: false)
            }

            if case .exclamation = badge {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(.orange)
                    .font(.body)
            }

            if isEnabled || resolvedAccessory == .locked {
                buildAccessory()
            }
        }
    }

    @ViewBuilder
    private func buildAccessory() -> some View {
        switch resolvedAccessory {
        case .chevron:
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
        case .external:
            Image(systemName: "arrow.up.right.square")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        case .presents:
            Image(systemName: "arrow.up.forward.app")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        case .locked:
            Image(systemName: "lock.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        case .none:
            EmptyView()
        }
    }
}
