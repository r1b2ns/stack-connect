import SwiftUI

/// A list of short values typed one by one and shown as removable chips
/// (country codes, audience names, IDs). Return or a comma adds what was
/// typed; pasting `a, b, c` adds each value.
struct StackTokenField: View {

    @Binding var values: [String]
    let placeholder: String
    var autocapitalization: TextInputAutocapitalization = .never

    @State private var draft = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !values.isEmpty {
                StackFlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                        buildChip(value, at: index)
                    }
                }
            }
            TextField(placeholder, text: $draft)
                .textInputAutocapitalization(autocapitalization)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($isFocused)
                .onSubmit {
                    commit(draft)
                    isFocused = true
                }
                .onChange(of: draft) { _, newValue in
                    // A comma ends a value (typed or pasted).
                    guard newValue.contains(",") else { return }
                    var parts = newValue.components(separatedBy: ",")
                    let rest = parts.removeLast()
                    parts.forEach(commit)
                    draft = rest
                }
                .onChange(of: isFocused) { _, focused in
                    if !focused { commit(draft) }
                }
        }
    }

    private func buildChip(_ value: String, at index: Int) -> some View {
        HStack(spacing: 4) {
            Text(value)
                .font(.subheadline)
                .lineLimit(1)
            Button {
                guard values.indices.contains(index) else { return }
                values.remove(at: index)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(String(localized: "Remove \(value)"))
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.vertical, 5)
        .background(Capsule().fill(Color(.tertiarySystemFill)))
    }

    private func commit(_ text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text == draft { draft = "" }
        guard !value.isEmpty, !values.contains(value) else { return }
        values.append(value)
    }
}

#Preview {
    struct Demo: View {
        @State private var values = ["us", "br"]
        var body: some View {
            List {
                StackTokenField(values: $values, placeholder: "Add a country code")
            }
        }
    }
    return Demo()
}
