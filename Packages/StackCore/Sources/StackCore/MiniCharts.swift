import SwiftUI

// Small charts drawn with shapes (no Swift Charts axes): the Firebase Analytics
// widgets of the Home and of the home screen draw the same bars and line.

/// One bar per value, left to right, scaled to the largest; zeros keep a
/// hairline so the time axis stays readable.
public struct StackMiniBarChart: View {
    let values: [Int]
    let tint: Color
    var spacing: CGFloat

    public init(values: [Int], tint: Color, spacing: CGFloat = 1.5) {
        self.values = values
        self.tint = tint
        self.spacing = spacing
    }

    public var body: some View {
        GeometryReader { proxy in
            let maxValue = max(values.max() ?? 0, 1)
            let count = max(values.count, 1)
            let barWidth = max((proxy.size.width - spacing * CGFloat(count - 1)) / CGFloat(count), 1)
            HStack(alignment: .bottom, spacing: spacing) {
                ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                    RoundedRectangle(cornerRadius: min(barWidth / 2, 1.5))
                        .fill(tint.opacity(value == 0 ? 0.25 : 1))
                        .frame(width: barWidth, height: max(proxy.size.height * CGFloat(value) / CGFloat(maxValue), 1))
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottomLeading)
        }
        .accessibilityHidden(true)
    }
}

/// A line through the values, left to right, with a soft fill below and a dot
/// on the last value.
public struct StackSparkline: View {
    let values: [Int]
    let tint: Color

    public init(values: [Int], tint: Color) {
        self.values = values
        self.tint = tint
    }

    public var body: some View {
        GeometryReader { proxy in
            let points = Self.points(values, in: proxy.size)
            ZStack(alignment: .topLeading) {
                if points.count > 1 {
                    Path { path in
                        path.move(to: CGPoint(x: points[0].x, y: proxy.size.height))
                        points.forEach { path.addLine(to: $0) }
                        path.addLine(to: CGPoint(x: points[points.count - 1].x, y: proxy.size.height))
                        path.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [tint.opacity(0.25), tint.opacity(0.02)], startPoint: .top, endPoint: .bottom))

                    Path { path in
                        path.addLines(points)
                    }
                    .stroke(tint, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                }
                if let last = points.last {
                    Circle()
                        .fill(tint)
                        .frame(width: 5, height: 5)
                        .position(last)
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// The values mapped into `size`, the lowest at the bottom (with a small
    /// inset so the line never touches the edges).
    static func points(_ values: [Int], in size: CGSize) -> [CGPoint] {
        guard !values.isEmpty else { return [] }
        let low = Double(values.min() ?? 0)
        let high = Double(values.max() ?? 0)
        let range = max(high - low, 1)
        let inset: CGFloat = 3
        let height = max(size.height - inset * 2, 1)
        let step = values.count > 1 ? size.width / CGFloat(values.count - 1) : 0
        return values.enumerated().map { index, value in
            let ratio = (Double(value) - low) / range
            return CGPoint(x: CGFloat(index) * step, y: inset + height * CGFloat(1 - ratio))
        }
    }
}

// MARK: - Stability colour

public extension CrashFreeLevel {
    /// Green, orange or red.
    var color: Color {
        switch self {
        case .good:     return .green
        case .warning:  return .orange
        case .critical: return .red
        }
    }

    var systemImage: String {
        switch self {
        case .good:     return "checkmark.shield.fill"
        case .warning:  return "exclamationmark.triangle.fill"
        case .critical: return "xmark.octagon.fill"
        }
    }
}

public extension FirebaseAnalyticsWidgetMetrics {
    /// The crash-free rate as shown by the widgets: "99.42%".
    static func formattedRate(_ rate: Double) -> String {
        rate.formatted(.percent.precision(.fractionLength(0...2)))
    }
}
