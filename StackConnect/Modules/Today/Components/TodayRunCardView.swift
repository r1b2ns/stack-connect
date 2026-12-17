import SwiftUI

/// A CI run queued or running, in Today's Live section, whatever it builds
/// (plan `today.md` §7): the run as `StackLiveRunView` draws it (title and
/// state, stages strip, "Test · Run UI tests · 10:55" ticking, trigger and
/// "Azure DevOps · ios") on a card. Opens the run's detail. The whole card
/// is one button.
struct TodayRunCardView: View {

    let item: TodayFeedCard
    let pipeline: TodayPipelineRun
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            StackLiveRunView(pipeline: pipeline, style: .card, isNew: item.isNew, identifierPrefix: "today.run")
                .nowCardSurface()
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityIdentifier("today.card.\(item.card.content.analyticsKind)")
    }
}
