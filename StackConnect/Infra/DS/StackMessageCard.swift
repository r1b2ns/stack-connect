import SwiftUI

/// Something to know with its ways out, as the content of a card or a `List`
/// row: a glyph, a title, a line of text and full-width buttons under them.
/// Style the first button with `stackMessageCardButton(.primary)`, the
/// others with `.secondary`.
///
/// ```swift
/// StackMessageCard(systemImage: "equal.circle", title: "Published with no changes", message: "…") {
///     Button("View Contents") { … }.stackMessageCardButton(.primary)
/// }
/// ```
struct StackMessageCard<Actions: View>: View {

    let systemImage: String
    var tint: Color = .secondary
    let title: String
    let message: String
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.title)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            VStack(spacing: 8) { actions() }
                .padding(.top, 8)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
    }
}

enum StackMessageCardButtonRole {
    case primary
    case secondary
}

extension View {
    /// A button of a `StackMessageCard`: full width, filled when `.primary`.
    @ViewBuilder
    func stackMessageCardButton(_ role: StackMessageCardButtonRole) -> some View {
        switch role {
        case .primary:
            frame(maxWidth: .infinity).buttonStyle(StackMessageCardButtonStyle(isPrimary: true))
        case .secondary:
            frame(maxWidth: .infinity).buttonStyle(StackMessageCardButtonStyle(isPrimary: false))
        }
    }
}

private struct StackMessageCardButtonStyle: ButtonStyle {
    let isPrimary: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.horizontal, 12)
            .foregroundStyle(isPrimary ? AnyShapeStyle(.white) : AnyShapeStyle(.tint))
            .background(isPrimary ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(.tertiarySystemFill)),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 12))
    }
}

#Preview {
    List {
        Section {
            StackMessageCard(systemImage: "clock.arrow.circlepath", title: "No earlier version to compare",
                             message: "Firebase no longer keeps the version before this one.") {
                Button("Compare with Current") {}.stackMessageCardButton(.primary)
                Button("View Contents") {}.stackMessageCardButton(.secondary)
            }
        }
    }
}
