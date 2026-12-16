import SwiftUI

/// A Form section's header with a control under its title (chips, a
/// segmented picker), outside the section's card: the title keeps the
/// header style, the control its own (no uppercase, primary colours). Used
/// by New Tag and the New Release wizard.
struct StackFormHeader<Content: View>: View {

    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
            content()
                .foregroundStyle(.primary)
                .font(.body)
        }
        .textCase(nil)
        .padding(.bottom, 4)
    }
}

#Preview {
    Form {
        Section {
            Text("main")
        } header: {
            StackFormHeader(title: "From") {
                Picker("From", selection: .constant(0)) {
                    Text("Branch").tag(0)
                    Text("Commit").tag(1)
                }
                .pickerStyle(.segmented)
            }
        }
    }
}
