import SwiftUI

/// A tinted card inside a List section: `{icon} {title / message}` with an
/// optional row of actions below. Not dismissible: it stays while what it
/// warns about is true.
///
/// For a warning the user must see before acting (a backup without a
/// password) or a state with its ways out ("The file was not saved
/// anywhere": Share / Done). Actions and tracking belong to the caller.
struct StackAlertCard<Actions: View>: View {

    let systemImage: String
    var tint: Color = .orange
    let title: String
    let message: String
    /// Accessibility identifier of the card's icon and text (the actions keep
    /// their own).
    var identifier: String?
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: systemImage)
                    .font(.title3)
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.primary.opacity(0.8))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            // On the text only: an identifier on the whole card would
            // override the identifiers of the action buttons below.
            .modifier(OptionalIdentifier(identifier: identifier))

            if Actions.self != EmptyView.self {
                HStack(spacing: 12) {
                    actions()
                }
                .buttonStyle(.bordered)
                .tint(tint)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
        .listRowBackground(Color.clear)
    }
}

extension StackAlertCard where Actions == EmptyView {
    init(systemImage: String, tint: Color = .orange, title: String, message: String, identifier: String? = nil) {
        self.init(systemImage: systemImage, tint: tint, title: title, message: message, identifier: identifier, actions: { EmptyView() })
    }
}

private struct OptionalIdentifier: ViewModifier {
    let identifier: String?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let identifier {
            content.accessibilityIdentifier(identifier)
        } else {
            content
        }
    }
}

#Preview {
    List {
        StackAlertCard(
            systemImage: "exclamationmark.triangle.fill",
            title: "No password",
            message: "Anyone with StackConnect and this file can open your keys."
        )
        StackAlertCard(systemImage: "tray", tint: .blue, title: "Not saved", message: "Share it again or finish.") {
            Button("Share") {}
            Button("Done") {}
        }
    }
}
