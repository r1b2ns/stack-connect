import SwiftUI
import StackProtocols

/// A secret text field for `Form`s: `{field} {paste} {eye}`.
///
/// Hidden by default (`SecureField`); the eye ("eye" / "eye.slash") swaps in a
/// monospaced `TextField` on the same binding so the secret can be checked.
/// Both variants turn off autocorrection, capitalization and password
/// autofill (`textContentType(.none)`): the secret is a token, not a password
/// of this app. The reveal state is `@State`, so it starts hidden again
/// whenever the field is recreated (e.g. a new wizard step).
///
/// With `pasteButton` set, a paste icon puts the pasteboard's text in the
/// field, trimmed of surrounding whitespace and newlines (`cleanedPaste`).
/// Taps are reported as `pasteButton` / `revealButton` on `trackingScreen`;
/// the secret itself is never sent nor logged.
struct StackRevealableSecureField: View {

    let title: String
    @Binding var text: String
    var trackingScreen: AnalyticsScreen?
    /// Reported when the eye is tapped (either way).
    let revealButton: AnalyticsButton
    /// Shows the paste icon, reported as this button. `nil`: no paste.
    var pasteButton: AnalyticsButton?
    var showLabel: String = String(localized: "Show Token", comment: "Accessibility label: reveals the hidden token typed in the field next to it.")
    var hideLabel: String = String(localized: "Hide Token")
    /// Prefix of the accessibility identifiers: `.field`, `.paste`, `.reveal`.
    var identifier: String = "revealableSecureField"

    @State private var isRevealed = false
    @Environment(\.analytics) private var analytics

    var body: some View {
        HStack {
            Group {
                if isRevealed {
                    TextField(title, text: $text)
                        .font(.system(.body, design: .monospaced))
                } else {
                    SecureField(title, text: $text)
                }
            }
            .textContentType(.none)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .accessibilityIdentifier(identifier)

            if let pasteButton {
                StackPasteButton(trackingScreen: trackingScreen, button: pasteButton) {
                    text = Self.cleanedPaste($0)
                }
                .accessibilityIdentifier("\(identifier).paste")
            }

            Button {
                if let trackingScreen {
                    analytics.track(.buttonTap(revealButton, on: trackingScreen))
                }
                isRevealed.toggle()
            } label: {
                Image(systemName: Self.systemImage(isRevealed: isRevealed))
                    .foregroundStyle(.secondary)
            }
            // `.plain` like the paste icon: both stay secondary, not tinted,
            // and keep their own tap inside the row.
            .buttonStyle(.plain)
            .accessibilityLabel(isRevealed ? hideLabel : showLabel)
            .accessibilityIdentifier("\(identifier).reveal")
        }
    }

    /// The eye of the current state: "eye" while hidden, "eye.slash" while shown.
    static func systemImage(isRevealed: Bool) -> String {
        isRevealed ? "eye.slash" : "eye"
    }

    /// What a paste puts in the field: the text without surrounding
    /// whitespace and newlines (a token copied from a web page often has them).
    static func cleanedPaste(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

#Preview {
    Form {
        StackRevealableSecureField(
            title: "Paste the token",
            text: .constant("glpat-123"),
            trackingScreen: .accountWizardCredentials,
            revealButton: .revealToken,
            pasteButton: .pasteToken
        )
    }
}
