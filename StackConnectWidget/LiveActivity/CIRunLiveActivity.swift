import ActivityKit
import SwiftUI
import WidgetKit

/// The CI run Live Activity (flag `ciLiveActivity` in the app; started,
/// updated and ended by APNs push from the StackConnect relay): lock screen
/// and banner, Dynamic Island compact, minimal and expanded. A tap opens the run's detail in the app.
struct CIRunLiveActivity: Widget {

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CIRunActivityAttributes.self) { context in
            CIRunLockScreenView(attributes: context.attributes, state: context.state, isStale: context.isStale)
                .activityBackgroundTint(nil)
                .widgetURL(context.attributes.deepLink)
        } dynamicIsland: { context in
            // Expanded: the lock screen's row, condensed (badge, title and
            // pill around the camera; the strip and "build · build_app ·
            // 4:03" under them). The time shows once, in that line.
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    CIRunHostBadge(host: context.attributes.host, size: 28)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    StackCapsuleBadge(title: context.state.phase.title, color: context.state.phase.color)
                        .lineLimit(1)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.attributes.displayTitle)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    // Waiting for an approval: Approve / Reject take the
                    // status line's place (the pill already says it waits).
                    VStack(alignment: .leading, spacing: 6) {
                        CIRunStages(state: context.state, isStale: context.isStale)
                        if context.state.showsApprovalActions(isStale: context.isStale) {
                            CIRunApprovalButtons(attributes: context.attributes, state: context.state)
                        } else if context.state.showsSubmission, let verdict = context.state.submittingVerdict {
                            CIRunApprovalSubmittingView(verdict: verdict)
                        } else {
                            // Under CIRunStages: no stage name twice.
                            CIRunStatusLine(state: context.state, isStale: context.isStale,
                                            showsStageStrip: context.state.showsStageStrip)
                        }
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                CIRunStatusGlyph(phase: context.state.phase)
            } compactTrailing: {
                CIRunTimeText(state: context.state)
                    .font(.caption2)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 48)
                    .foregroundStyle(context.state.phase.color)
            } minimal: {
                CIRunStatusGlyph(phase: context.state.phase)
            }
            .widgetURL(context.attributes.deepLink)
            .keylineTint(context.state.phase.color)
        }
    }
}

// MARK: - Previews

private extension CIRunActivityAttributes {
    static let preview = CIRunActivityAttributes(
        runKey: "preview", accountId: "a", repositoryId: "github:octo/app", runId: "1", host: .github,
        repositoryName: "octo/app", workflowName: "Release", ref: "main", runNumber: "#812",
        deepLink: URL(string: "stackconnect://run/a/github%3Aocto%2Fapp/1")!,
        title: "Release #812", triggerLine: "push by avery on main", repositoryShortName: "app"
    )
}

private extension CIRunActivityAttributes.ContentState {
    static let running = CIRunActivityAttributes.ContentState(
        phase: .running, currentStep: "Run UI tests", stepIndex: 2, stepCount: 4, completedFraction: 0.25,
        startedAt: .now.addingTimeInterval(-240), expectedEndAt: .now.addingTimeInterval(360), updatedAt: .now
    )
    static let stages = CIRunActivityAttributes.ContentState(
        phase: .running, currentStep: "build_app", stepIndex: 2, stepCount: 3, completedFraction: 1.0 / 3,
        startedAt: .now.addingTimeInterval(-2483), updatedAt: .now,
        stages: [
            .init(title: "setup", tone: .done),
            .init(title: "build", tone: .running, isHighlighted: true, isActive: true),
            .init(title: "update_jira", tone: .pending)
        ],
        currentStage: "build", currentJob: "build_app", stagesLabel: "build, stage 2 of 3"
    )
    static let waitingForApproval = CIRunActivityAttributes.ContentState(
        phase: .waitingForApproval, currentStep: "deploy_prod", stepIndex: 3, stepCount: 3, completedFraction: 2.0 / 3,
        startedAt: .now.addingTimeInterval(-1260), updatedAt: .now,
        stages: [
            .init(title: "build", tone: .done),
            .init(title: "test", tone: .done),
            .init(title: "deploy", tone: .attention, isHighlighted: true)
        ],
        currentStage: "deploy", currentJob: "deploy_prod", stagesLabel: "deploy, stage 3 of 3", approvalJobId: "380"
    )
    /// Azure DevOps, still running: the stage and its job share a name, and
    /// the relay closes the strip with a "…" stage (more to come) and sends
    /// no `stepCount`. The status line reads "0:22" alone.
    static let azure = CIRunActivityAttributes.ContentState(
        phase: .running, currentStep: "✈️ Preflight App Store Connect",
        startedAt: .now.addingTimeInterval(-22), updatedAt: .now,
        stages: [
            .init(title: "🔨 Build", tone: .done),
            .init(title: "✈️ Preflight App Store Connect", tone: .running, isHighlighted: true, isActive: true),
            .init(title: "…", tone: .pending)
        ],
        currentStage: "✈️ Preflight App Store Connect", currentJob: "✈️ Preflight App Store Connect",
        stagesLabel: "✈️ Preflight App Store Connect, stage 2"
    )
    static let failed = CIRunActivityAttributes.ContentState(
        phase: .failed, completedFraction: 1, startedAt: .now.addingTimeInterval(-600),
        finishedAt: .now.addingTimeInterval(-30), updatedAt: .now
    )
}

#Preview("Lock screen", as: .content, using: CIRunActivityAttributes.preview) {
    CIRunLiveActivity()
} contentStates: {
    CIRunActivityAttributes.ContentState.stages
    CIRunActivityAttributes.ContentState.azure
    CIRunActivityAttributes.ContentState.waitingForApproval
    CIRunActivityAttributes.ContentState.running
    CIRunActivityAttributes.ContentState.failed
}

#Preview("Expanded", as: .dynamicIsland(.expanded), using: CIRunActivityAttributes.preview) {
    CIRunLiveActivity()
} contentStates: {
    CIRunActivityAttributes.ContentState.stages
    CIRunActivityAttributes.ContentState.azure
    CIRunActivityAttributes.ContentState.waitingForApproval
    CIRunActivityAttributes.ContentState.running
}
