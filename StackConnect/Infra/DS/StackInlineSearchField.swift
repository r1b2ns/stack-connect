import SwiftUI

/// A search field drawn inside the content, for screens without a
/// `NavigationStack` to hang `.searchable` on (the onboarding's steps):
/// `{🔍} {query} ——— {⊗}` on a rounded fill. Match with `StackSearch`.
struct StackInlineSearchField: View {

    @Binding var text: String
    let prompt: String
    var accessibilityIdentifier: String?

    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(prompt, text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($isFocused)
                .accessibilityIdentifier(accessibilityIdentifier ?? "")
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Clear Search", comment: "Accounts lists: clears the search field."))
            }
        }
        .font(.body)
        .padding(.horizontal, 10)
        .frame(minHeight: 40)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onTapGesture { isFocused = true }
    }
}

#Preview {
    StackInlineSearchField(text: .constant("checkout"), prompt: "Search")
        .padding()
}
