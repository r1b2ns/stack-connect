import SwiftUI
import WidgetKit

// The CI run Live Activity's pieces (lock screen, banner, Dynamic Island),
// drawn from `CIRunActivityAttributes` only: the app wrote every value.
// Between two updates from the app, the elapsed time (`Text(timerInterval:)`)
// and the estimated progress (`ProgressView(timerInterval:)`) move on their
// own; a stale activity says "Open the app to refresh".

// MARK: - Phase style

extension CIRunActivityAttributes.Phase {

    /// Same words and colors as the app's CI status pill
    /// (`StackPipelineStatusPill`).
    var title: String {
        switch self {
        case .queued:             return String(localized: "Queued", comment: "CI run status: waiting to start.")
        case .running:            return String(localized: "Running", comment: "CI run status: in progress.")
        case .waitingForApproval: return String(localized: "Waiting for approval", comment: "CI run Live Activity: a stage waits for someone to approve it.")
        case .succeeded:          return String(localized: "Passed", comment: "CI run status: succeeded.")
        case .failed:             return String(localized: "Failed", comment: "CI run status: failed.")
        case .cancelled:          return String(localized: "Canceled", comment: "CI run status: canceled.")
        case .finished:           return String(localized: "Finished", comment: "CI run status: completed, neither passed nor failed (manual, partially succeeded).")
        }
    }

    var systemImage: String {
        switch self {
        case .queued:             return "clock"
        case .running:            return "arrow.triangle.2.circlepath"
        case .waitingForApproval: return "hand.raised.fill"
        case .succeeded:          return "checkmark.circle.fill"
        case .failed:             return "xmark.circle.fill"
        case .cancelled:          return "slash.circle"
        case .finished:           return "minus.circle"
        }
    }

    var color: Color {
        switch self {
        case .queued:             return .gray
        case .running:            return .blue
        case .waitingForApproval: return .orange
        case .succeeded:          return .green
        case .failed:             return .red
        case .cancelled, .finished: return .gray
        }
    }
}

// MARK: - Status

/// The phase's symbol in its color (Dynamic Island compact / minimal).
struct CIRunStatusGlyph: View {
    let phase: CIRunActivityAttributes.Phase

    var body: some View {
        Image(systemName: phase.systemImage)
            .foregroundStyle(phase.color)
            .accessibilityLabel(phase.title)
    }
}

/// Symbol and title of the phase, in its color.
struct CIRunStatusLabel: View {
    let phase: CIRunActivityAttributes.Phase

    var body: some View {
        Label(phase.title, systemImage: phase.systemImage)
            .font(.caption)
            .fontWeight(.semibold)
            .foregroundStyle(phase.color)
            .lineLimit(1)
    }
}

// MARK: - Time

/// Live: the elapsed time, counting on its own. Final: the run's duration.
/// Nothing before the run started.
///
/// Never give it `.fixedSize()` (nor put it in a layout that asks for its
/// ideal size): a timer text's ideal width is the widest value of its whole
/// range, and with that modifier the lock screen drew the Live Activity as
/// an empty card (background only, no text, no stages) while chronod still
/// logged "reload: succeeded". Bisected in the simulator: the same view
/// without `.fixedSize()` draws, with the same archive size (~380 KB, which
/// was not the cause), and with a bounded range or `distantFuture` alike.
/// Let it truncate in a flexible line instead (`CIRunStatusLine`).
struct CIRunTimeText: View {
    let state: CIRunActivityAttributes.ContentState

    var body: some View {
        Self.text(state)
            .monospacedDigit()
    }

    /// The time as one `Text`, so a line can concatenate it.
    static func text(_ state: CIRunActivityAttributes.ContentState) -> Text {
        if state.isFinal {
            return Text(verbatim: state.duration.map(format) ?? "")
        }
        guard let startedAt = state.startedAt else { return Text(verbatim: "") }
        return Text(timerInterval: startedAt...Date.distantFuture, countsDown: false)
    }

    static func format(_ duration: TimeInterval) -> String {
        let seconds = Int(duration.rounded())
        let pattern: Duration.TimeFormatStyle.Pattern = seconds >= 3600 ? .hourMinuteSecond : .minuteSecond
        return Duration.seconds(seconds).formatted(.time(pattern: pattern))
    }
}

// MARK: - Progress

/// Without stages: the estimated progress (fills on its own until the
/// expected end), else the share of finished steps, else an empty track for
/// a live run; full in the phase color once final.
struct CIRunProgressBar: View {
    let state: CIRunActivityAttributes.ContentState
    var isStale = false

    var body: some View {
        if state.isFinal {
            WidgetProgressBar(value: 1, color: state.phase.color)
        } else if !isStale, let startedAt = state.startedAt, let end = state.expectedEndAt, end > startedAt {
            ProgressView(timerInterval: startedAt...end, countsDown: false, label: { EmptyView() }, currentValueLabel: { EmptyView() })
                .progressViewStyle(.linear)
                .tint(state.phase.color)
        } else {
            WidgetProgressBar(value: state.completedFraction ?? 0, color: state.phase.color)
        }
    }
}

// MARK: - Stages

/// The run's stages as the Home's Running Pipelines widget draws them
/// (`StackStageStrip`, the same view): done green, the current one blue,
/// taller and its name in bold, failed red, not started grey; the names
/// (with their icons or emoji, when the stage names carry them) under
/// them. Without stages (`ContentState.knownStages` empty) the progress
/// bar instead.
struct CIRunStages: View {
    let state: CIRunActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        if !state.showsStageStrip {
            CIRunProgressBar(state: state, isStale: isStale)
        } else {
            StackStageStrip(segments: StackStageStrip.segments(state.knownStages),
                            progressLabel: state.stagesLabel ?? state.phase.title,
                            identifier: "ciLiveActivity.stageStrip")
        }
    }
}

// MARK: - Status line

/// "build · build_app · 4:03" (stage · job · elapsed, ticking; the duration
/// once final), the time alone when the stage is unknown, or "Open the app
/// to refresh" when stale. Under the stage strip (`showsStageStrip`), which
/// already names the stage, "build_app · 4:03" or the time alone
/// (`ContentState.statusLineNames`). One `Text`: it truncates as a whole
/// and never asks the timer for its ideal width (see `CIRunTimeText`).
struct CIRunStatusLine: View {
    let state: CIRunActivityAttributes.ContentState
    let isStale: Bool
    /// The layout draws `CIRunStages` with this line, and it shows the
    /// strip (`ContentState.showsStageStrip`).
    let showsStageStrip: Bool

    var body: some View {
        if isStale && !state.isFinal {
            Label(String(localized: "Open the app to refresh", comment: "CI run Live Activity: not updated for a while; opening the app updates it."),
                  systemImage: "arrow.clockwise")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        } else {
            (Text(verbatim: prefix) + CIRunTimeText.text(state))
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
    }

    /// "build · build_app · ", "build_app · ", or nothing.
    private var prefix: String {
        let names = state.statusLineNames(showsStageStrip: showsStageStrip)
        guard !names.isEmpty else { return "" }
        return names.joined(separator: " · ") + " · "
    }
}

// MARK: - Header

/// The run's title ("Release #808") in bold, its status pill trailing, as
/// the widget's row (`StackLiveRunView.buildHeader`).
struct CIRunHeader: View {
    let attributes: CIRunActivityAttributes
    let phase: CIRunActivityAttributes.Phase

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(attributes.displayTitle)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Spacer(minLength: 0)
            StackCapsuleBadge(title: phase.title, color: phase.color)
                .lineLimit(1)
        }
    }
}

/// The host's badge ("GL" on orange-red), as the widget's row.
struct CIRunHostBadge: View {
    let host: CIRunActivityAttributes.Host
    var size: CGFloat = 32

    var body: some View {
        StackHostBadge(brand: host.brand, size: size, accessibilityName: host.displayName)
    }
}

// MARK: - Approval

/// Approve and Reject, side by side, while a stage waits for an approval
/// (`ContentState.showsApprovalActions`). Each runs its `LiveActivityIntent`
/// in the app once the iPhone is unlocked (`requiresAuthentication`); the
/// relay's next push draws the run's new state. Same words as the "Deploy
/// waiting for approval" notification's actions.
struct CIRunApprovalButtons: View {
    let attributes: CIRunActivityAttributes
    let state: CIRunActivityAttributes.ContentState

    var body: some View {
        HStack(spacing: 8) {
            Button(intent: RejectCIRunDeploymentIntent(runKey: attributes.runKey, approvalJobId: state.approvalJobId)) {
                buildLabel(String(localized: "Reject", comment: "CI run Live Activity button: rejects the deployment waiting for approval (needs the iPhone unlocked)."),
                           systemImage: "xmark")
            }
            .tint(.red)
            .accessibilityLabel(String(localized: "Reject deployment", comment: "App Intent title of the CI run Live Activity's Reject button (hidden from Shortcuts), and VoiceOver label of that button."))
            .accessibilityIdentifier("ciLiveActivity.reject")

            Button(intent: ApproveCIRunDeploymentIntent(runKey: attributes.runKey, approvalJobId: state.approvalJobId)) {
                buildLabel(String(localized: "Approve", comment: "CI run Live Activity button: approves the deployment waiting for approval (needs the iPhone unlocked)."),
                           systemImage: "checkmark")
            }
            .tint(.green)
            .accessibilityLabel(String(localized: "Approve deployment", comment: "App Intent title of the CI run Live Activity's Approve button (hidden from Shortcuts), and VoiceOver label of that button."))
            .accessibilityIdentifier("ciLiveActivity.approve")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    private func buildLabel(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.footnote.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity)
    }
}

/// "Approving…" / "Rejecting…" in Approve / Reject's place, from the tap
/// until the relay's next push (`ContentState.submittingVerdict`, written by
/// the app).
struct CIRunApprovalSubmittingView: View {
    let verdict: CIRunApprovalVerdict

    var body: some View {
        HStack(spacing: 6) {
            ProgressView()
                .controlSize(.mini)
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ciLiveActivity.submitting")
    }

    private var title: String {
        switch verdict {
        case .approve:
            return String(localized: "Approving…", comment: "CI run Live Activity: shown in place of Approve / Reject after tapping Approve, while the approval is sent.")
        case .reject:
            return String(localized: "Rejecting…", comment: "CI run Live Activity: shown in place of Approve / Reject after tapping Reject, while the rejection is sent.")
        }
    }
}

// MARK: - Lock screen / banner

/// One row of the Home's Running Pipelines widget (`StackLiveRunView`,
/// style `.row`): the host badge; then the title and status pill, the stage
/// strip, "build · build_app · 4:03", "push by avery on release/3.2" and
/// "GitLab · trailhead-android". While a stage waits for an approval, the
/// trigger and footer lines give their room to Approve / Reject (the lock
/// screen's Live Activity is at most 160 pt tall); the badge already names
/// the host.
struct CIRunLockScreenView: View {
    let attributes: CIRunActivityAttributes
    let state: CIRunActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        let showsApproval = state.showsApprovalActions(isStale: isStale)
        let submittingVerdict = state.showsSubmission ? state.submittingVerdict : nil
        HStack(alignment: .top, spacing: 10) {
            CIRunHostBadge(host: attributes.host)
            VStack(alignment: .leading, spacing: 5) {
                // One VoiceOver element for the run; the buttons stay apart
                // so each can be activated.
                VStack(alignment: .leading, spacing: 5) {
                    CIRunHeader(attributes: attributes, phase: state.phase)
                    CIRunStages(state: state, isStale: isStale)
                    CIRunStatusLine(state: state, isStale: isStale, showsStageStrip: state.showsStageStrip)
                    if !showsApproval && submittingVerdict == nil {
                        buildDetails()
                    }
                }
                .accessibilityElement(children: .combine)
                if showsApproval {
                    CIRunApprovalButtons(attributes: attributes, state: state)
                        .padding(.top, 2)
                } else if let submittingVerdict {
                    CIRunApprovalSubmittingView(verdict: submittingVerdict)
                        .padding(.top, 2)
                }
            }
        }
        .padding(14)
    }

    @ViewBuilder
    private func buildDetails() -> some View {
        if let trigger = attributes.triggerLine {
            Text(trigger)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        Text(attributes.footerLine)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }
}
