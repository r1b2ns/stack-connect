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
struct CIRunTimeText: View {
    let state: CIRunActivityAttributes.ContentState

    var body: some View {
        Group {
            if state.isFinal {
                if let duration = state.duration {
                    Text(Self.format(duration))
                }
            } else if let startedAt = state.startedAt {
                Text(timerInterval: startedAt...Date.distantFuture, countsDown: false)
            }
        }
        .monospacedDigit()
    }

    static func format(_ duration: TimeInterval) -> String {
        let seconds = Int(duration.rounded())
        let pattern: Duration.TimeFormatStyle.Pattern = seconds >= 3600 ? .hourMinuteSecond : .minuteSecond
        return Duration.seconds(seconds).formatted(.time(pattern: pattern))
    }
}

// MARK: - Progress

/// The estimated progress (fills on its own until the expected end), else
/// the share of finished stages, else an empty track for a live run; full
/// in the phase color once final.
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

// MARK: - Step

/// "Build · Step 2 of 5", the stale notice, or nothing.
struct CIRunStepLine: View {
    let state: CIRunActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        if isStale && !state.isFinal {
            Label(String(localized: "Open the app to refresh", comment: "CI run Live Activity: not updated for a while; opening the app updates it."),
                  systemImage: "arrow.clockwise")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        } else if !state.isFinal, let step = state.currentStep {
            HStack(spacing: 4) {
                Text(step)
                    .lineLimit(1)
                if let index = state.stepIndex, let count = state.stepCount, count > 1 {
                    Text(verbatim: "·")
                        .foregroundStyle(.tertiary)
                    Text(String(localized: "Step \(index) of \(count)", comment: "CI run Live Activity: the stage the run is at, e.g. Step 2 of 5."))
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Header

/// "GitHub · owner/repo" over the workflow name and "main · #812".
struct CIRunTitleBlock: View {
    let attributes: CIRunActivityAttributes

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: "\(attributes.host.displayName) · \(attributes.repositoryName)")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(attributes.workflowName)
                .font(.subheadline)
                .fontWeight(.semibold)
                .lineLimit(1)
            if let refLine {
                Label(refLine, systemImage: "arrow.triangle.branch")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var refLine: String? {
        let parts = [attributes.ref, attributes.runNumber].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

// MARK: - Lock screen / banner

struct CIRunLockScreenView: View {
    let attributes: CIRunActivityAttributes
    let state: CIRunActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                CIRunTitleBlock(attributes: attributes)
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    CIRunStatusLabel(phase: state.phase)
                    CIRunTimeText(state: state)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 80, alignment: .trailing)
                }
            }
            CIRunProgressBar(state: state, isStale: isStale)
            CIRunStepLine(state: state, isStale: isStale)
        }
        .padding(14)
        .accessibilityElement(children: .combine)
    }
}
