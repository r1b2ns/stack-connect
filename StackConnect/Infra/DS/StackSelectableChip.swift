import SwiftUI

/// An outlined capsule chip that toggles or picks something: a checkmark
/// and a tinted wash when selected. For several in a wrapping row put them in
/// a `StackFlowLayout`. Used by New Issue's labels, the version chips of New
/// Tag / New Release and the GitLab milestones.
struct StackSelectableChip: View {

    let title: String
    let isSelected: Bool
    var tint: Color = .accentColor
    /// Shows a checkmark before the title when selected (multiple choice).
    var showsCheckmark = true
    var identifier: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if isSelected, showsCheckmark {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(.subheadline.weight(.semibold))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .foregroundStyle(isSelected ? tint : .primary)
            .background(isSelected ? tint.opacity(0.15) : Color.clear, in: Capsule())
            .overlay(Capsule().strokeBorder(isSelected ? tint : Color(.separator)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(identifier ?? title)
    }
}

#Preview {
    StackFlowLayout(spacing: 8, lineSpacing: 8) {
        StackSelectableChip(title: "Patch v2.6.1", isSelected: true, showsCheckmark: false) {}
        StackSelectableChip(title: "Minor v2.7.0", isSelected: false) {}
        StackSelectableChip(title: "bug", isSelected: true, tint: .red) {}
    }
    .padding()
}
