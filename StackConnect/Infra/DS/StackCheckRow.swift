import SwiftUI

/// One row of a checklist laid out in a `StackCardSection`:
/// `{◉ / ○} [leading] {title / subtitle / [below]} ——— [trailing]`, the
/// checkbox first so long lists scan down one column. Render it as the
/// `label` of a `Button`; the toggle belongs to the caller. Used by the
/// onboarding's Link Items step (Suggested, Added by you, and a store's
/// items by company).
///
/// `below` sits under the subtitle (e.g. a reason chip), so the title and
/// subtitle keep the full width; `lineLimit` lets them wrap instead of
/// truncating, so near-identical names stay distinguishable.
///
/// `StackSelectableRow` is the List variant, with the indicator trailing.
struct StackCheckRow<Leading: View, Trailing: View, Below: View>: View {

    let title: String
    var subtitle: String?
    let isChecked: Bool
    var lineLimit: Int
    /// A private repository: a lock after the title (`StackRepositoryName`).
    var isPrivate: Bool
    /// `false`: a read-only row (no checkbox, not a button), see `readOnly()`.
    private var isCheckable = true
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing
    @ViewBuilder let below: () -> Below

    init(
        title: String,
        subtitle: String? = nil,
        isChecked: Bool,
        lineLimit: Int = 1,
        isPrivate: Bool = false,
        @ViewBuilder leading: @escaping () -> Leading,
        @ViewBuilder trailing: @escaping () -> Trailing,
        @ViewBuilder below: @escaping () -> Below
    ) {
        self.title = title
        self.subtitle = subtitle
        self.isChecked = isChecked
        self.lineLimit = lineLimit
        self.isPrivate = isPrivate
        self.leading = leading
        self.trailing = trailing
        self.below = below
    }

    var body: some View {
        HStack(spacing: 12) {
            if isCheckable {
                Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isChecked ? Color.accentColor : Color(.systemGray3))
                    .accessibilityHidden(true)
            }
            leading()
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                StackRepositoryName(title, isPrivate: isPrivate, lineLimit: lineLimit)
                    .font(.body)
                    .foregroundStyle(.primary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(lineLimit)
                        .fixedSize(horizontal: false, vertical: lineLimit > 1)
                }
                below()
                    .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCheckable ? (isChecked ? [.isButton, .isSelected] : .isButton) : [])
    }

    /// The same row without the checkbox, for a list that only shows the
    /// items (e.g. the onboarding's Review). Don't wrap it in a `Button`.
    func readOnly() -> Self {
        var row = self
        row.isCheckable = false
        return row
    }
}

extension StackCheckRow where Below == EmptyView {
    init(title: String, subtitle: String? = nil, isChecked: Bool, lineLimit: Int = 1, isPrivate: Bool = false,
         @ViewBuilder leading: @escaping () -> Leading, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.init(title: title, subtitle: subtitle, isChecked: isChecked, lineLimit: lineLimit, isPrivate: isPrivate,
                  leading: leading, trailing: trailing, below: { EmptyView() })
    }
}

extension StackCheckRow where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, isChecked: Bool, lineLimit: Int = 1, isPrivate: Bool = false,
         @ViewBuilder leading: @escaping () -> Leading, @ViewBuilder below: @escaping () -> Below) {
        self.init(title: title, subtitle: subtitle, isChecked: isChecked, lineLimit: lineLimit, isPrivate: isPrivate,
                  leading: leading, trailing: { EmptyView() }, below: below)
    }
}

extension StackCheckRow where Trailing == EmptyView, Below == EmptyView {
    init(title: String, subtitle: String? = nil, isChecked: Bool, lineLimit: Int = 1, isPrivate: Bool = false,
         @ViewBuilder leading: @escaping () -> Leading) {
        self.init(title: title, subtitle: subtitle, isChecked: isChecked, lineLimit: lineLimit, isPrivate: isPrivate, leading: leading,
                  trailing: { EmptyView() }, below: { EmptyView() })
    }
}

#Preview {
    StackCardSection(title: "Acme") {
        StackCheckRow(title: "Checkout", subtitle: "com.example.checkout", isChecked: true) {
            StackIconTile(systemName: "apple.logo", color: .blue)
        } trailing: {
            StackCapsuleBadge(title: "Same bundle ID", color: .blue)
        }
        StackCardDivider()
        StackCheckRow(title: "Wallet", subtitle: "com.example.wallet", isChecked: false) {
            StackIconTile(systemName: "apple.logo", color: .blue)
        }
    }
    .padding()
    .background(Color(.systemGroupedBackground))
}
