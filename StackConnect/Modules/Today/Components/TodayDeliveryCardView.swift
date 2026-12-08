import SwiftUI

// MARK: - Card

/// A delivery in Today (prototype board 1): the app and its version on its
/// way to a store, the five-stage strip with the current stage highlighted,
/// and "<stage> for m:ss · push by <author> on <branch>", ticking while the
/// delivery is in progress. The whole card is one button.
struct TodayDeliveryCardView: View {

    let item: TodayFeedCard
    let delivery: Delivery
    let action: () -> Void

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
        HStack(alignment: .top, spacing: 12) {
            TodayCardLeadingView(leading: TodayDeliveryPresentation.leading(delivery), size: 40)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(TodayDeliveryPresentation.title(delivery))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    if item.isNew {
                        TodayNewBadge()
                    }
                }
                DeliveryStageStrip(delivery: delivery)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(TodayDeliveryPresentation.statusLine(delivery, now: delivery.state.isInProgress ? context.date : item.card.date))
                        .font(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                buildFooter()
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func buildFooter() -> some View {
        HStack(spacing: 4) {
            Text(delivery.repository.host.displayName)
                .lineLimit(1)
            Text(verbatim: "·")
            Text(delivery.repository.name)
                .lineLimit(1)
            if !delivery.state.isInProgress {
                Text(verbatim: "·")
                Text(item.card.date, format: .relative(presentation: .named, unitsStyle: .abbreviated))
            }
        }
        .font(.caption2)
        .foregroundStyle(.tertiary)
    }
}

// MARK: - Stage strip

/// The five stages of a delivery (Push, CI, Upload, Processing, Ready) as
/// segments: done green, the current one in the state's colour, a failed one
/// red, the rest grey. The current stage's name shows under the strip.
struct DeliveryStageStrip: View {

    let delivery: Delivery

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 3) {
                ForEach(delivery.stages, id: \.kind) { stage in
                    Capsule()
                        .fill(TodayDeliveryPresentation.tint(stage.status, state: delivery.state))
                        .frame(height: isHighlighted(stage) ? 6 : 4)
                        .overlay {
                            if stage.status == .current {
                                Capsule().strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5)
                            }
                        }
                }
            }
            .frame(height: 6)
            HStack(spacing: 3) {
                ForEach(delivery.stages, id: \.kind) { stage in
                    Text(TodayDeliveryPresentation.stageTitle(stage.kind))
                        .font(.caption2.weight(isHighlighted(stage) ? .semibold : .regular))
                        .foregroundStyle(isHighlighted(stage) ? TodayDeliveryPresentation.tint(stage.status, state: delivery.state) : Color.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(TodayDeliveryPresentation.stageLine(delivery, now: Date())))
    }

    private func isHighlighted(_ stage: DeliveryStage) -> Bool {
        stage.kind == delivery.currentStage?.kind
    }
}
