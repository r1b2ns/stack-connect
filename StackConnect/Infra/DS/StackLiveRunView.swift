import SwiftUI

/// A CI run queued or running, whatever it builds: "ios-release #20261209.3"
/// with its state, the run's real stages (or jobs) as a strip with the
/// current one highlighted, "Test · Run UI tests · 10:55" ticking, "push by
/// Rubens Machion on deploy/qa/contoso" and "Azure DevOps · ios"
/// (`TodayRunPresentation`). Not a button: Today's live card wraps it in a
/// card surface, the Running Pipelines widget in a row with a chevron.
/// VoiceOver reads it as one element. Stacks its header and footer at
/// accessibility text sizes.
struct StackLiveRunView: View {

    enum Style {
        /// Today's Live card: a 40 pt host badge, the title on two lines.
        case card
        /// A widget row: a 32 pt host badge and a trailing chevron.
        case row
    }

    let pipeline: TodayPipelineRun
    var style: Style = .card
    /// Today's "New" badge next to the state.
    var isNew = false
    /// Prefix of the strip's and state badge's identifiers ("today.run" →
    /// "today.run.stageStrip", "today.run.state").
    var identifierPrefix = "today.run"
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var isLarge: Bool { dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        let run = pipeline.run
        let progress = pipeline.progress
        HStack(alignment: .top, spacing: style == .card ? 12 : 10) {
            CodeHostBadge(host: pipeline.repository.host, size: style == .card ? 40 : 32)
            VStack(alignment: .leading, spacing: 6) {
                buildHeader()
                StackStageStrip(segments: TodayRunPresentation.segments(run, progress: progress),
                                progressLabel: TodayRunPresentation.stripLabel(run, progress: progress),
                                identifier: "\(identifierPrefix).stageStrip")
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(TodayRunPresentation.statusLine(run, progress: progress, now: context.date))
                        .font(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .lineLimit(isLarge ? 4 : 1)
                }
                if let trigger = TodayRunPresentation.triggerLine(run, host: pipeline.repository.host) {
                    Text(trigger)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(isLarge ? 4 : 1)
                        .truncationMode(.middle)
                }
                buildFooter()
            }
            if style == .row {
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// The run's title, then its state (and "New"); stacked at
    /// accessibility text sizes.
    private func buildHeader() -> some View {
        let phase = TodayRunPresentation.phase(pipeline.run, progress: pipeline.progress)
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
        return layout {
            Text(TodayRunPresentation.title(pipeline.run, repository: pipeline.repository))
                .font(.subheadline.weight(.semibold))
                .lineLimit(isLarge ? 4 : 2)
            if !isLarge { Spacer(minLength: 0) }
            HStack(spacing: 6) {
                StackCapsuleBadge(title: TodayRunPresentation.stateTitle(phase), color: TodayRunPresentation.tint(phase))
                    .accessibilityIdentifier("\(identifierPrefix).state")
                if isNew {
                    TodayNewBadge()
                }
            }
        }
    }

    /// "Azure DevOps · ios".
    private func buildFooter() -> some View {
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            Text(pipeline.repository.host.displayName)
                .lineLimit(1)
            if !isLarge { Text(verbatim: "·").accessibilityHidden(true) }
            Text(pipeline.repository.name)
                .lineLimit(isLarge ? 2 : 1)
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }
}
