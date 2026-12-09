import SwiftUI

/// A CI run queued or running, in Today's Live section, whatever it builds
/// (plan `today.md` §7): "ios-release #20261209.3" with its state, the run's
/// real stages (or jobs) as a strip with the current one highlighted,
/// "Test · Run UI tests · 10:55" ticking, "push by Rubens Machion on
/// deploy/qa/contoso" and "Azure DevOps · ios". Opens the run's detail. The
/// whole card is one button.
struct TodayRunCardView: View {

    let item: TodayFeedCard
    let pipeline: TodayPipelineRun
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var isLarge: Bool { dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        Button(action: action) {
            buildContent()
                .stackSurface()
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityIdentifier("today.card.\(item.card.content.analyticsKind)")
    }

    private func buildContent() -> some View {
        let run = pipeline.run
        let progress = pipeline.progress
        return HStack(alignment: .top, spacing: 12) {
            TodayCardLeadingView(leading: .codeHost(pipeline.repository.host), size: 40)
            VStack(alignment: .leading, spacing: 6) {
                buildHeader()
                StackStageStrip(segments: TodayRunPresentation.segments(run, progress: progress),
                                progressLabel: TodayRunPresentation.stripLabel(run, progress: progress),
                                identifier: "today.run.stageStrip")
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
        }
        .accessibilityElement(children: .combine)
    }

    /// The run's title, then its state and "New"; stacked at accessibility
    /// text sizes.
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
                    .accessibilityIdentifier("today.run.state")
                if item.isNew {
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
