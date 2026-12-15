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

    private var hasText: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(placeholder, text: $text, axis: .vertical)
                .lineLimit(1...6)
                .disabled(isSending)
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
    }
}
