import SwiftUI

/// What a name-entry alert asks: its title, the field and the saving button.
struct StackNameEntryPrompt: Equatable {
    let title: String
    var message: String?
    let placeholder: String
    /// The saving button's title ("Save" by default).
    var confirmTitle: String = String(localized: "Save")
    /// The field's text when the alert opens (the current name when renaming).
    var initialText: String = ""
    /// The field's accessibility identifier (UI tests).
    var fieldIdentifier: String?
    /// The saving button's accessibility identifier (UI tests).
    var confirmIdentifier: String?
}

extension View {
    /// An alert with one text field, to name (or rename) something in place:
    /// "New Group", "Rename Group". The saving button is disabled while the
    /// trimmed text is empty; `transform` shapes every edit (e.g. a length
    /// cap) and `onSave` receives the item the alert **presented** with the
    /// text as typed (callers trim and validate).
    ///
    /// Attach it to the screen or the `List`, never to a row, for the same
    /// reason as `stackConfirmationAlert`. `isPresented` follows the same
    /// rules: SwiftUI writes `false` through it before the button's action.
    func stackNameEntryAlert<Item>(
        presenting item: Item?,
        prompt: @escaping (Item) -> StackNameEntryPrompt,
        isPresented: Binding<Bool>,
        transform: @escaping (String) -> String = { $0 },
        onSave: @escaping (Item, String) -> Void
    ) -> some View {
        modifier(StackNameEntryAlertModifier(item: item, prompt: prompt, isPresented: isPresented,
                                             transform: transform, onSave: onSave))
    }
}

private struct StackNameEntryAlertModifier<Item>: ViewModifier {
    let item: Item?
    let prompt: (Item) -> StackNameEntryPrompt
    @Binding var isPresented: Bool
    let transform: (String) -> String
    let onSave: (Item, String) -> Void

    /// The field's text, owned here so the presenter keeps no draft.
    @State private var text = ""

    private var isShown: Bool { isPresented && item != nil }

    func body(content: Content) -> some View {
        content
            .alert(
                item.map(prompt)?.title ?? "",
                isPresented: Binding(
                    get: { isShown },
                    set: { isPresented = $0 }
                ),
                presenting: item
            ) { item in
                let prompt = prompt(item)
                TextField(prompt.placeholder, text: Binding(
                    get: { text },
                    set: { text = transform($0) }
                ))
                .textInputAutocapitalization(.words)
                .accessibilityIdentifier(prompt.fieldIdentifier ?? "stackNameEntry.field")
                Button(prompt.confirmTitle) {
                    onSave(item, text)
                }
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier(prompt.confirmIdentifier ?? "stackNameEntry.confirm")
                Button(String(localized: "Cancel"), role: .cancel) {
                    isPresented = false
                }
            } message: { item in
                if let message = prompt(item).message {
                    Text(message)
                }
            }
            // Fill the field each time the alert opens (a rename starts
            // from the current name, a new name from empty).
            .onChange(of: isShown, initial: true) { _, shown in
                guard shown, let item else { return }
                text = prompt(item).initialText
            }
    }
}
