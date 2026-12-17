import SwiftUI

/// A toast with a message and an Undo button, for an action that can be
/// taken back for a few seconds (Now's dismissed cards). The caller owns
/// when it shows and hides.
struct StackUndoToast: View {

    let message: String
    let undoTitle: String
    let onUndo: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(message)
                .font(.subheadline.weight(.medium))
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(undoTitle, action: onUndo)
                .font(.subheadline.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .accessibilityIdentifier("stack.undoToast.undo")
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 2)
        .frame(maxWidth: 480)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("stack.undoToast")
    }
}
