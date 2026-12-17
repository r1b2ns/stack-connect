import SwiftUI

/// A row of stages as capsule segments with their names under them: done
/// green, the current one highlighted (taller, its name in bold), a failed
/// one red, the ones not started grey; colours come from the caller. At
/// accessibility text sizes only `progressLabel` shows ("Test, stage 2 of
/// 3"), which can wrap. VoiceOver reads `progressLabel` as one element.
/// Used by Today's live run card (a run's stages or jobs) and delivery card
/// (a build's way through the store), the delivery tracker, and the CI run
/// Live Activity.
///
/// Compiled into BOTH the app and the widget extension (project.yml lists
/// this file in the extension's sources): keep it free of app types.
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
        /// Fills on its own over this interval (a timer-driven
        /// `ProgressView`, which a Live Activity animates without updates),
        /// never all the way (`fillCap`): the stage is still going. `nil`:
        /// a solid segment.
        var progressInterval: ClosedRange<Date>? = nil
    }

    /// The share of a timed segment its fill reaches at the interval's end.
    static let fillCap: CGFloat = 0.85

    /// A stage as plain values: what a segment draws, without SwiftUI types,
    /// so it can travel in a Live Activity's state (`Codable`, small).
    struct Stage: Codable, Hashable, Sendable {
        /// The name under the segment; `nil` for none.
        var title: String?
        var tone: Tone
        var isHighlighted: Bool = false
        var isActive: Bool = false
    }

    /// A segment's colour, by meaning.
    enum Tone: String, Codable, Hashable, Sendable {
        /// Done (passed, neutral): green.
        case done
        /// Running: blue.
        case running
        /// Failed: red.
        case failed
        /// Waiting for someone to approve or start it: orange.
        case attention
        /// Not started, or never will (queued, waiting, skipped): grey.
        case pending

        var color: Color {
            switch self {
            case .done:      return .green
            case .running:   return .blue
            case .failed:    return .red
            case .attention: return .orange
            case .pending:   return Color(.systemFill)
            }
        }
    }

    let segments: [Segment]

    /// The segments of `stages`, identified by position.
    static func segments(_ stages: [Stage]) -> [Segment] {
        stages.enumerated().map { index, stage in
            Segment(id: "\(index)", title: stage.title, color: stage.tone.color,
                    isHighlighted: stage.isHighlighted, isActive: stage.isActive)
        }
    }

    /// "Test, stage 2 of 3": VoiceOver's label, and the only text at
    /// accessibility sizes.
    let progressLabel: String
    var identifier: String = "stageStrip"
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 3) {
                ForEach(segments) { segment in
                    buildBar(segment)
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

    /// A solid capsule, or the segment's colour as a tinted track with a
    /// solid fill growing on it over its `progressInterval` (up to
    /// `fillCap`) and an outline in that colour: it reads as the current
    /// stage in its colour from the first second.
    @ViewBuilder
    private func buildBar(_ segment: Segment) -> some View {
        if let interval = segment.progressInterval {
            let height: CGFloat = segment.isHighlighted ? 6 : 4
            ZStack(alignment: .leading) {
                // A timer-driven ProgressView is the only fill a Live
                // Activity animates without updates. Linear style + tint
                // (a custom style would freeze); 4 pt tall: scaled to the
                // segment's height, its width to the cap.
                ProgressView(timerInterval: interval, countsDown: false,
                             label: { EmptyView() }, currentValueLabel: { EmptyView() })
                    .progressViewStyle(.linear)
                    .tint(segment.color)
                    .scaleEffect(x: Self.fillCap, y: height / 4, anchor: .leading)
                // The tint on top: it colours the ProgressView's own grey
                // track (and the tail past the cap) and leaves the solid
                // fill as it is.
                Capsule()
                    .fill(segment.color.opacity(0.35))
            }
            .clipShape(Capsule())
            .overlay {
                Capsule().strokeBorder(segment.color, lineWidth: 0.5)
            }
        } else {
            Capsule().fill(segment.color)
        }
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
        StackStageStrip(segments: [
            .init(id: "submitted", title: "Submitted", color: .green),
            .init(id: "review", title: "In Review", color: .blue, isHighlighted: true, isActive: true,
                  progressInterval: Date.now.addingTimeInterval(-600)...Date.now.addingTimeInterval(3000)),
            .init(id: "approved", title: "Approved", color: Color(.systemFill)),
            .init(id: "live", title: "Live", color: Color(.systemFill))
        ], progressLabel: "In Review, step 2 of 4")
    }
    .padding()
}
