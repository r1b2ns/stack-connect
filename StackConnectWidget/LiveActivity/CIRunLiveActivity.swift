import ActivityKit
import SwiftUI
import WidgetKit

/// The CI run Live Activity (flag `ciLiveActivity` in the app, which alone
/// starts and updates it): lock screen and banner, Dynamic Island compact,
/// minimal and expanded. A tap opens the run's detail in the app.
struct CIRunLiveActivity: Widget {

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CIRunActivityAttributes.self) { context in
            CIRunLockScreenView(attributes: context.attributes, state: context.state, isStale: context.isStale)
                .activityBackgroundTint(nil)
                .widgetURL(context.attributes.deepLink)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    CIRunStatusGlyph(phase: context.state.phase)
                        .font(.title2)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    CIRunTimeText(state: context.state)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 72, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 0) {
                        Text(context.attributes.workflowName)
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .lineLimit(1)
                        Text(verbatim: [context.attributes.repositoryName, context.attributes.ref].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        CIRunProgressBar(state: context.state, isStale: context.isStale)
                        HStack {
                            CIRunStatusLabel(phase: context.state.phase)
                            Spacer(minLength: 8)
                            CIRunStepLine(state: context.state, isStale: context.isStale)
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
        deepLink: URL(string: "stackconnect://run/a/github%3Aocto%2Fapp/1")!
    )
}

private extension CIRunActivityAttributes.ContentState {
    static let running = CIRunActivityAttributes.ContentState(
        phase: .running, currentStep: "Run UI tests", stepIndex: 2, stepCount: 4, completedFraction: 0.25,
        startedAt: .now.addingTimeInterval(-240), expectedEndAt: .now.addingTimeInterval(360), updatedAt: .now
    )
    static let failed = CIRunActivityAttributes.ContentState(
        phase: .failed, completedFraction: 1, startedAt: .now.addingTimeInterval(-600),
        finishedAt: .now.addingTimeInterval(-30), updatedAt: .now
    )
}

#Preview("Lock screen", as: .content, using: CIRunActivityAttributes.preview) {
    CIRunLiveActivity()
} contentStates: {
    CIRunActivityAttributes.ContentState.running
    CIRunActivityAttributes.ContentState.failed
}

#Preview("Expanded", as: .dynamicIsland(.expanded), using: CIRunActivityAttributes.preview) {
    CIRunLiveActivity()
} contentStates: {
    CIRunActivityAttributes.ContentState.running
}
