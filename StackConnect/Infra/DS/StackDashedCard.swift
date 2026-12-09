import SwiftUI

/// A suggestion that is not content yet: a dashed outline around
/// `{icon} {title / message}` and one bordered action below. Reads as
/// "something you could add", unlike the solid cards of real items.
///
/// Used by the projects list's "apps without a project" card. Tracking and
/// navigation belong to the caller. In a `List`, the caller clears the row
/// background and insets.
struct StackDashedCard: View {

    let systemImage: String
    var tint: Color = .accentColor
    let title: String
    let message: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                StackIconTile(systemName: systemImage, color: tint, size: 36)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)

            Button(action: action) {
                Text(actionTitle)
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(tint)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
        )
    }
}

#Preview {
    List {
        StackDashedCard(
            systemImage: "sparkles",
            title: "3 apps without a project",
            message: "Same bundle ID or name in different accounts",
            actionTitle: "See suggestions"
        ) {}
        .listRowBackground(Color.clear)
    }
}
