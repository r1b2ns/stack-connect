import ActivityKit
import SwiftUI
import WidgetKit

/// The app review Live Activity (flag `ciLiveActivity` in the app; started,
/// updated and ended by APNs push from the StackConnect relay, fed by the
/// App Store Connect webhooks): lock screen and banner, Dynamic Island
/// compact, minimal and expanded, styled like the CI run activity. The
/// attributes carry ids only; the app's name, icon and version come from the
/// App Group (`AppReviewActivityDisplay`). A tap opens the app's detail.
struct AppReviewLiveActivity: Widget {

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AppReviewActivityAttributes.self) { context in
            let display = AppReviewActivityDisplay(attributes: context.attributes)
            AppReviewLockScreenView(display: display, state: context.state, isStale: context.isStale)
                .activityBackgroundTint(nil)
                .widgetURL(display.deepLink)
        } dynamicIsland: { context in
            let display = AppReviewActivityDisplay(attributes: context.attributes)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    WidgetAppIcon(data: display.iconData, size: 28)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    StackCapsuleBadge(title: context.state.phase.title, color: context.state.phase.color)
                        .lineLimit(1)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(display.appName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    AppReviewStatusLine(display: display, state: context.state, isStale: context.isStale)
                        .padding(.horizontal, 4)
                }
            } compactLeading: {
                AppReviewStatusGlyph(phase: context.state.phase)
            } compactTrailing: {
                AppReviewTimeText(state: context.state)
                    .font(.caption2)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 48)
                    .foregroundStyle(context.state.phase.color)
            } minimal: {
                AppReviewStatusGlyph(phase: context.state.phase)
            }
            .widgetURL(display.deepLink)
            .keylineTint(context.state.phase.color)
        }
    }
}

// MARK: - Previews

private extension AppReviewActivityAttributes {
    static let preview = AppReviewActivityAttributes(activityKey: "hook|version", hookId: "hook", versionId: "version")
}

private extension AppReviewActivityAttributes.ContentState {
    static let waiting = AppReviewActivityAttributes.ContentState(
        state: "WAITING_FOR_REVIEW", phase: .waiting, since: .now.addingTimeInterval(-5400), updatedAt: .now
    )
    static let inReview = AppReviewActivityAttributes.ContentState(
        state: "IN_REVIEW", phase: .inReview, since: .now.addingTimeInterval(-600), updatedAt: .now
    )
    static let ready = AppReviewActivityAttributes.ContentState(
        state: "READY_FOR_DISTRIBUTION", phase: .ready, since: .now, updatedAt: .now
    )
}

#Preview("Lock screen", as: .content, using: AppReviewActivityAttributes.preview) {
    AppReviewLiveActivity()
} contentStates: {
    AppReviewActivityAttributes.ContentState.waiting
    AppReviewActivityAttributes.ContentState.inReview
    AppReviewActivityAttributes.ContentState.ready
}
