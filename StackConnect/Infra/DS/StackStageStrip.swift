import SwiftUI

/// A row of stages as capsule segments with their names under them: done
/// green, the current one highlighted (taller, its name in bold), a failed
/// one red, the ones not started grey; colours come from the caller. At
/// accessibility text sizes only `progressLabel` shows ("Test, stage 2 of
/// 3"), which can wrap. VoiceOver reads `progressLabel` as one element.
/// Used by Today's live run card (a run's stages or jobs) and delivery card
/// (a build's way through the store), and the delivery tracker.
struct StackStageStrip: View {

    struct Segment: Identifiable, Hashable {
        let id: String
        /// The name under the segment; `nil` for none (an indeterminate
        /// strip).
        let title: String?
        let color: Color
        /// The current stage: taller, its name in bold.
        var isHighlighted: Bool = false
        /// Something is happening in it now: outlined.
        var isActive: Bool = false
    }

    let segments: [Segment]
    /// "Test, stage 2 of 3": VoiceOver's label, and the only text at
    /// accessibility sizes.
    let progressLabel: String
    var identifier: String = "stageStrip"
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 3) {
                ForEach(segments) { segment in
                    Capsule()
                        .fill(segment.color)
                        .frame(height: segment.isHighlighted ? 6 : 4)
                        .overlay {
                            if segment.isActive {
                                Capsule().strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5)
                            }
                        }
                }
            }
            .frame(height: 6)
            if dynamicTypeSize.isAccessibilitySize {
                Text(progressLabel)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if segments.contains(where: { $0.title != nil }) {
                HStack(spacing: 3) {
                    ForEach(segments) { segment in
                        // Names in text colours (contrast); the segment above
                        // carries the stage's colour.
                        Text(segment.title ?? "")
                            .font(.caption2.weight(segment.isHighlighted ? .semibold : .regular))
                            .foregroundStyle(segment.isHighlighted ? Color.primary : Color.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(progressLabel))
        .accessibilityIdentifier(identifier)
    }
}

#Preview {
    VStack(alignment: .leading, spacing: 24) {
        StackStageStrip(segments: [
            .init(id: "build", title: "Build", color: .green),
            .init(id: "test", title: "Test", color: .blue, isHighlighted: true, isActive: true),
            .init(id: "deploy", title: "Deploy", color: Color(.systemFill))
        ], progressLabel: "Test, stage 2 of 3")
        StackStageStrip(segments: [.init(id: "run", title: nil, color: .blue, isHighlighted: true, isActive: true)],
                        progressLabel: "Running")
    }
    .padding()
}
