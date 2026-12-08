import SwiftUI

/// The card surface of the feeds and dashboards: grouped background, rounded
/// corners and a hairline border (the look of `StackCard` and the Home
/// widgets), for content that brings its own layout.
struct StackSurfaceModifier: ViewModifier {

    var cornerRadius: CGFloat = 16
    var padding: CGFloat = 14

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .stroke(Color.gray.opacity(0.2), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius))
    }
}

extension View {
    /// Draws the view on a `StackSurfaceModifier` card.
    func stackSurface(cornerRadius: CGFloat = 16, padding: CGFloat = 14) -> some View {
        modifier(StackSurfaceModifier(cornerRadius: cornerRadius, padding: padding))
    }
}
