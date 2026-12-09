import SwiftUI

/// A sheet's success state, centred: `{symbol in a tinted circle} {title}
/// {message} [button]`. Shared by the pull request review sheet ("Review
/// Sent") and the merge sheet ("Pull Request #47 Merged").
struct StackDoneState: View {

    let systemImage: String
    /// The symbol's colour; its circle is a light wash of it.
    let tint: Color
    let title: String
    let message: String
    let buttonTitle: String
    /// The button's fill.
    var buttonTint: Color = .accentColor
    /// Accessibility identifier prefix: `<prefix>`, `<prefix>Message`,
    /// `<prefix>Button`.
    var identifier: String = "stack.done"
    let onButton: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: systemImage)
                .font(.title2.weight(.bold))
                .foregroundStyle(tint)
                .frame(width: 56, height: 56)
                .background(tint.opacity(0.15), in: Circle())
                .accessibilityHidden(true)
            Text(title)
                .font(.title3.bold())
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("\(identifier)Message")
            Button(action: onButton) {
                Text(buttonTitle)
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(buttonTint)
            .controlSize(.large)
            .padding(.top, 8)
            .accessibilityIdentifier("\(identifier)Button")
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }
}

#Preview {
    StackDoneState(systemImage: "arrow.triangle.merge", tint: .purple, title: "Pull Request #47 Merged",
                   message: "Merged into main. The branch fix/today was deleted.", buttonTitle: "Back to Pull Requests") {}
}
