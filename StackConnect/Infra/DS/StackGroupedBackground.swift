import SwiftUI
import UIKit

/// The grouped gray of Settings-like screens (`systemGroupedBackground`,
/// light and dark), behind a whole screen: its list, its overlays (empty,
/// loading and error states) and the navigation bar area.
///
/// A `List` only paints its gray behind rows it has: a screen whose list is
/// empty and whose state sits in an overlay (no account, loading) showed the
/// container under it, white in a full-screen cover. This hides the list's
/// own background and paints the screen instead, so every state looks the
/// same. Rows keep their cell background.
enum StackGroupedBackground {
    /// The color itself, resolved per trait collection by UIKit.
    static let uiColor: UIColor = .systemGroupedBackground
    static let color = Color(uiColor: uiColor)
}

extension View {
    /// Puts the screen on `StackGroupedBackground`: hides the scroll content
    /// background of the lists inside and fills behind them, safe areas
    /// included (navigation bar, home indicator).
    func stackGroupedBackground() -> some View {
        scrollContentBackground(.hidden)
            .background(StackGroupedBackground.color.ignoresSafeArea())
    }
}

#Preview("Empty list") {
    NavigationStack {
        List {}
            .overlay { Text(verbatim: "Empty state") }
            .navigationTitle(Text(verbatim: "Title"))
            .navigationBarTitleDisplayMode(.inline)
            .stackGroupedBackground()
    }
}
