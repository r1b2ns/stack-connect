import SwiftUI

/// One row of a checklist laid out in a `StackCardSection`:
/// `{◉ / ○} [leading] {title / subtitle} ——— [trailing]`, the checkbox first
/// so long lists scan down one column. Render it as the `label` of a
/// `Button`; the toggle belongs to the caller. Used by the onboarding's Link
/// Items step (Suggested items and a store's items by company).
///
/// `StackSelectableRow` is the List variant, with the indicator trailing.
struct StackCheckRow<Leading: View, Trailing: View>: View {

    let title: String
    var subtitle: String?
    let isChecked: Bool
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    init(
        title: String,
        subtitle: String? = nil,
        isChecked: Bool,
        @ViewBuilder leading: @escaping () -> Leading,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.isChecked = isChecked
        self.leading = leading
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(isChecked ? Color.accentColor : Color(.systemGray3))
                .accessibilityHidden(true)
            leading()
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isChecked ? [.isButton, .isSelected] : .isButton)
    }
}

extension StackCheckRow where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, isChecked: Bool, @ViewBuilder leading: @escaping () -> Leading) {
        self.init(title: title, subtitle: subtitle, isChecked: isChecked, leading: leading, trailing: { EmptyView() })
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
