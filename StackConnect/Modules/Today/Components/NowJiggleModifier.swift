import SwiftUI

/// Edit mode's jiggle (plan `now-tab.md` §4): a ±0.5° rotation, its phase
/// alternating from one widget to the next. With Reduce Motion the widget
/// stays still and a dashed outline marks it as editable instead.
struct NowJiggleModifier: ViewModifier {

    let isActive: Bool
    /// Every other widget starts on the other side.
    let isAlternatePhase: Bool

    static let angle: Double = 0.5
    static let halfPeriod: Double = 0.15
    private static let cornerRadius: CGFloat = 18

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isTilted = false

    private var jiggles: Bool { isActive && !reduceMotion }

    private var degrees: Double {
        guard jiggles else { return 0 }
        let side: Double = isTilted ? 1 : -1
        return side * Self.angle * (isAlternatePhase ? -1 : 1)
    }

    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(degrees), anchor: UnitPoint(x: 0.5, y: 0.4))
            .overlay {
                if isActive && reduceMotion {
                    RoundedRectangle(cornerRadius: Self.cornerRadius)
                        .strokeBorder(Color.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                        .padding(-6)
                        .accessibilityHidden(true)
                }
            }
            .onChange(of: jiggles, initial: true) { _, jiggles in
                if jiggles {
                    withAnimation(.easeInOut(duration: Self.halfPeriod).repeatForever(autoreverses: true)) {
                        isTilted = true
                    }
                } else {
                    withAnimation(.easeOut(duration: 0.1)) {
                        isTilted = false
                    }
                }
            }
    }
}

extension View {
    func nowJiggle(isActive: Bool, isAlternatePhase: Bool) -> some View {
        modifier(NowJiggleModifier(isActive: isActive, isAlternatePhase: isAlternatePhase))
    }
}
