import ActivityKit
import SwiftUI
import WidgetKit

/// The app review Live Activity (flag `ciLiveActivity` in the app; started,
/// updated and ended by APNs push from the StackConnect relay, fed by the
/// App Store Connect webhooks): lock screen and banner, Dynamic Island
/// compact, minimal and expanded, styled like the CI run activity. Its steps
/// bar (Submitted · In Review · Approved · Live) comes from
/// `AppReviewProgress`. The attributes carry ids only; the app's name, icon
/// and version come from the App Group (`AppReviewActivityDisplay`). A tap
/// opens the app's detail.
struct AppReviewLiveActivity: Widget {

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AppReviewActivityAttributes.self) { context in
            let display = AppReviewActivityDisplay(attributes: context.attributes)
            AppReviewLockScreenView(display: display, state: context.state, isStale: context.isStale)
                .activityBackgroundTint(nil)
                .widgetURL(display.deepLink)
        } dynamicIsland: { context in
            let display = AppReviewActivityDisplay(attributes: context.attributes)
            let progress = AppReviewProgress(state: context.state)
            // Expanded: the lock screen's row, condensed (icon, name and
            // badge around the camera; the steps bar and "In review for
            // 0:42" under them).
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    WidgetAppIcon(data: display.iconData, size: 28)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    StackCapsuleBadge(title: progress.badgeTitle, color: progress.color)
                        .lineLimit(1)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(display.appName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        AppReviewStepsBar(state: context.state, isStale: context.isStale)
                        AppReviewStatusLine(state: context.state, isStale: context.isStale)
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                WidgetAppIcon(data: display.iconData, size: 20)
            } compactTrailing: {
                AppReviewMiniSteps(progress: progress)
            } minimal: {
                AppReviewStatusGlyph(state: context.state)
            }
            .widgetURL(display.deepLink)
            .keylineTint(progress.color)
        }
    }
}

// MARK: - Previews

private extension AppReviewActivityAttributes {
    static let preview = AppReviewActivityAttributes(activityKey: "hook|version", hookId: "hook", versionId: "version")
}

private extension AppReviewActivityAttributes.ContentState {
    static func preview(_ state: String, _ phase: AppReviewActivityAttributes.Phase, ago: TimeInterval) -> Self {
        .init(state: state, phase: phase, since: .now.addingTimeInterval(-ago), updatedAt: .now)
    }

    static let waiting = preview("WAITING_FOR_REVIEW", .waiting, ago: 5400)
    static let inReview = preview("IN_REVIEW", .inReview, ago: 600)
    static let waitingForRelease = preview("PENDING_DEVELOPER_RELEASE", .approved, ago: 190)
    static let releasing = preview("PROCESSING_FOR_DISTRIBUTION", .approved, ago: 900)
    static let rejected = preview("METADATA_REJECTED", .rejected, ago: 0)
    static let ready = preview("READY_FOR_DISTRIBUTION", .ready, ago: 0)
}

#Preview("Lock screen", as: .content, using: AppReviewActivityAttributes.preview) {
    AppReviewLiveActivity()
} contentStates: {
    AppReviewActivityAttributes.ContentState.waiting
    AppReviewActivityAttributes.ContentState.inReview
    AppReviewActivityAttributes.ContentState.waitingForRelease
    AppReviewActivityAttributes.ContentState.releasing
    AppReviewActivityAttributes.ContentState.rejected
    AppReviewActivityAttributes.ContentState.ready
}

#Preview("Expanded", as: .dynamicIsland(.expanded), using: AppReviewActivityAttributes.preview) {
    AppReviewLiveActivity()
} contentStates: {
    AppReviewActivityAttributes.ContentState.inReview
    AppReviewActivityAttributes.ContentState.waitingForRelease
    AppReviewActivityAttributes.ContentState.rejected
    AppReviewActivityAttributes.ContentState.ready
}

#Preview("Compact", as: .dynamicIsland(.compact), using: AppReviewActivityAttributes.preview) {
    AppReviewLiveActivity()
} contentStates: {
    AppReviewActivityAttributes.ContentState.inReview
    AppReviewActivityAttributes.ContentState.waitingForRelease
    AppReviewActivityAttributes.ContentState.rejected
}

#Preview("Minimal", as: .dynamicIsland(.minimal), using: AppReviewActivityAttributes.preview) {
    AppReviewLiveActivity()
} contentStates: {
    AppReviewActivityAttributes.ContentState.inReview
    AppReviewActivityAttributes.ContentState.ready
}
