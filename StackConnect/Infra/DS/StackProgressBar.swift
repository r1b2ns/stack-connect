import SwiftUI

/// Design System thin progress bar: a rounded `tint` fill over a gray track,
/// 6 pt tall by default. Changes of `value` animate, except with Reduce
/// Motion. Hidden from accessibility: the caller reads the progress out (e.g.
/// "3 of 6" as the accessibility value of the card that holds it).
struct StackProgressBar: View {

    /// Progress, `0...1` (clamped).
    let value: Double
    var tint: Color = .orange
    var height: CGFloat = 6

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var clamped: Double { min(1, max(0, value)) }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color(.systemGray5))
                Capsule()
                    .fill(tint)
                    .frame(width: proxy.size.width * clamped)
            }
        }
        .frame(height: height)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: clamped)
        .accessibilityHidden(true)
    }
}

#Preview {
    VStack(spacing: 16) {
        StackProgressBar(value: 0)
        StackProgressBar(value: 0.4)
        StackProgressBar(value: 1, tint: .blue)
    }
    .padding()
}
