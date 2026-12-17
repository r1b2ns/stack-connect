import SwiftUI

// MARK: - Card

/// A delivery in Today once its build is in a store (prototype board 1):
/// the app and its version processing or ready in the store, the five-stage
/// strip with the current stage highlighted, and "<stage> for m:ss · push
/// by <author> on <branch>", ticking while the build processes. The whole
/// card is one button. While CI runs, the run's card (`TodayRunCardView`)
/// stands in.
struct TodayDeliveryCardView: View {

    let item: TodayFeedCard
    let delivery: Delivery
    let action: () -> Void
    /// The swipe the card sits in (Live, Needs attention): a tap ending a
    /// swipe, or on an open one, does not open the card.
    @Environment(\.nowSwipeTapGate) private var tapGate
    @Environment(\.nowSwipeTracker) private var swipeTracker
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Button { tapGate.perform(action, tracker: swipeTracker) } label: {
            buildContent()
                .stackSurface()
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityIdentifier("today.card.\(item.card.content.analyticsKind)")
    }

    private func buildContent() -> some View {
        HStack(alignment: .top, spacing: 12) {
            TodayCardLeadingView(leading: TodayDeliveryPresentation.leading(delivery), size: 40)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(TodayDeliveryPresentation.title(delivery))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 4 : 2)
                    Spacer(minLength: 0)
                    if item.isNew {
                        StackNewBadge()
                    }
                }
                DeliveryStageStrip(delivery: delivery)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(TodayDeliveryPresentation.statusLine(delivery, now: delivery.state.isInProgress ? context.date : item.card.date))
                        .font(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 5 : 2)
                }
                buildFooter()
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func buildFooter() -> some View {
        let isLarge = dynamicTypeSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            Text(delivery.repository.host.displayName)
                .lineLimit(1)
            if !isLarge { Text(verbatim: "·").accessibilityHidden(true) }
            Text(delivery.repository.name)
                .lineLimit(isLarge ? 2 : 1)
            if !delivery.state.isInProgress {
                if !isLarge { Text(verbatim: "·").accessibilityHidden(true) }
                Text(item.card.date, format: .relative(presentation: .named, unitsStyle: .abbreviated).locale(.app))
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }
}

// MARK: - Stage strip

/// The five stages of a delivery (Push, CI, Upload, Processing, Ready) on
/// the shared strip (`StackStageStrip`): done green, the current one in the
/// state's colour, a failed one red, the rest grey. VoiceOver reads the
/// current stage and the progress ("Processing, stage 4 of 5").
struct DeliveryStageStrip: View {

    let delivery: Delivery

    var body: some View {
        StackStageStrip(segments: Self.segments(delivery), progressLabel: TodayDeliveryPresentation.stageProgress(delivery),
                        identifier: "delivery.stageStrip")
    }

    static func segments(_ delivery: Delivery) -> [StackStageStrip.Segment] {
        let current = delivery.currentStage?.kind
        return delivery.stages.map { stage in
            StackStageStrip.Segment(id: stage.kind.rawValue, title: TodayDeliveryPresentation.stageTitle(stage.kind),
                                    color: TodayDeliveryPresentation.tint(stage.status, state: delivery.state),
                                    isHighlighted: stage.kind == current, isActive: stage.status == .current)
        }
    }
}
