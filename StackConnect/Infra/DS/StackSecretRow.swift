import SwiftUI

/// `{label}` over `{value}` with an eye and a copy button: a credential that
/// stays masked until the caller reveals it (API keys, tokens). While masked
/// the value never reaches the view: only dots are drawn. Revealed, long
/// values (PEM, JSON) show as a monospaced block that can't be selected, so
/// copying always goes through `onCopy` (local-only, expiring clipboard).
struct StackSecretRow: View {

    let label: String
    /// `nil` while masked.
    let revealedValue: String?
    var isMultiline = false
    /// Disables the buttons while a Face ID / passcode prompt is up.
    var isBusy = false
    let onToggleReveal: () -> Void
    let onCopy: () -> Void

    static let mask = String(repeating: "•", count: 12)

    private var isRevealed: Bool { revealedValue != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                buildRevealButton()
                StackCopyIconButton(
                    accessibilityLabel: String(localized: "Copy \(label)", comment: "Accessibility: copy button of a row. Argument: the row's label."),
                    action: onCopy
                )
                .disabled(isBusy)
            }
            buildValue()
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func buildValue() -> some View {
        if let revealedValue {
            if isMultiline {
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(revealedValue)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.primary)
                        .textSelection(.disabled)
                        .fixedSize(horizontal: true, vertical: true)
                        .padding(8)
                }
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
            } else {
                Text(revealedValue)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(.primary)
                    .textSelection(.disabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Text(Self.mask)
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(.secondary)
                .accessibilityLabel(String(localized: "Hidden value", comment: "Accessibility: a secret value that is masked."))
        }
    }

    private func buildRevealButton() -> some View {
        Button(action: onToggleReveal) {
            Image(systemName: isRevealed ? "eye.slash" : "eye")
                .font(.footnote)
                .foregroundStyle(Color.accentColor)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(isBusy)
        .accessibilityLabel(isRevealed
            ? String(localized: "Hide \(label)", comment: "Accessibility: hides a revealed secret. Argument: the secret's label, e.g. Private Key.")
            : String(localized: "Show \(label)", comment: "Accessibility: reveals a masked secret. Argument: the secret's label, e.g. Private Key."))
        .hoverEffect(.highlight)
    }
}

#Preview {
    List {
        StackSecretRow(label: "Private Key", revealedValue: nil, onToggleReveal: {}, onCopy: {})
        StackSecretRow(label: "Access Token", revealedValue: "ghp_example", onToggleReveal: {}, onCopy: {})
        StackSecretRow(label: "Private Key", revealedValue: "-----BEGIN PRIVATE KEY-----\nMIGTAgEAMBMGByqGSM49AgEGCCqGSM49\n-----END PRIVATE KEY-----",
                       isMultiline: true, onToggleReveal: {}, onCopy: {})
    }
}
