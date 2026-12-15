import SwiftUI

/// A one-line comment composer that grows to six lines, with a Send button
/// that turns into a spinner while sending (a pull request's conversation,
/// an issue's comments). Render it as a List row; the send belongs to the
/// caller.
struct StackCommentComposer: View {

    @Binding var text: String
    let placeholder: String
    let sendTitle: String
    let isSending: Bool
    /// The field's and the button's accessibility identifiers (UI tests).
    let fieldIdentifier: String
    let sendIdentifier: String
    let onSend: () -> Void

    /// Dropped once a send ends with the field cleared: the field is off
    /// while sending, and SwiftUI focuses it again when it turns back on,
    /// which brought the keyboard back over the buttons below.
    @FocusState private var isFocused: Bool

    private var hasText: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(placeholder, text: $text, axis: .vertical)
                .lineLimit(1...6)
                .disabled(isSending)
                .focused($isFocused)
                .accessibilityIdentifier(fieldIdentifier)
            Button(action: onSend) {
                ZStack {
                    Text(sendTitle)
                        .fontWeight(.semibold)
                        .opacity(isSending ? 0 : 1)
                    if isSending {
                        ProgressView()
                    }
                }
            }
            .buttonStyle(.borderless)
            .disabled(isSending || !hasText)
            .accessibilityIdentifier(sendIdentifier)
        }
        .padding(.vertical, 2)
        .onChange(of: isSending) { wasSending, sending in
            guard wasSending, !sending else { return }
            // After the caller cleared the text (a sent comment); a failed
            // send keeps the text and the keyboard.
            DispatchQueue.main.async {
                if !hasText { isFocused = false }
            }
        }
    }
}
