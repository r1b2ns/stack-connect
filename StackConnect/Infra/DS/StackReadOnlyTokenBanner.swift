import SwiftUI

/// "This token only reads" as the first section of a Form that writes (New
/// Issue, New Tag, New Release): a bold title, what the token needs and an
/// "Update Token" button, on an orange wash. The form's primary action stays
/// off while it shows.
struct StackReadOnlyTokenBanner: View {

    let title: String
    let message: String
    let buttonTitle: String
    /// Accessibility identifier: `<identifier>` for the section,
    /// `<identifier>.update` for the button… kept as the callers' own ids.
    let identifier: String
    let buttonIdentifier: String
    let onUpdate: () -> Void

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.headline)
                Text(message)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                Button(buttonTitle, action: onUpdate)
                    .fontWeight(.semibold)
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier(buttonIdentifier)
            }
            .padding(.vertical, 4)
            .listRowBackground(Color.orange.opacity(0.14))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(identifier)
        }
    }
}

#Preview {
    Form {
        StackReadOnlyTokenBanner(title: "This Token Only Reads",
                                 message: "To create tags, the token needs Contents: Read and write.",
                                 buttonTitle: "Update Token", identifier: "preview.readOnly",
                                 buttonIdentifier: "preview.updateToken") {}
    }
}
