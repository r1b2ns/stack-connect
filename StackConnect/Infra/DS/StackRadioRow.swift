import SwiftUI

/// One option of a radio group in a Form, with a help line under its title:
/// `(◉) {title / help}`. The ring, the dot and the title take `tint` when
/// selected; a disabled option is dimmed, says why in `help`, and can't be
/// picked. Used by the pull request review sheet's verdicts (Comment,
/// Approve, Request Changes).
struct StackRadioRow: View {

    let title: String
    var help: String? = nil
    var tint: Color = .accentColor
    let isSelected: Bool
    var isEnabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                buildRadio()
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(isSelected ? tint : Color.primary)
                    if let help {
                        Text(help)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private func buildRadio() -> some View {
        ZStack {
            Circle()
                .strokeBorder(isSelected ? tint : Color(.systemGray3), lineWidth: 2)
            if isSelected {
                Circle()
                    .fill(tint)
                    .padding(6)
            }
        }
        .frame(width: 22, height: 22)
        .accessibilityHidden(true)
    }
}
