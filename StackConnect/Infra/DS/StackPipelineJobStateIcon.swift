import SwiftUI

/// The state of a CI job as a 24 pt round mark (prototype board RunDetail):
/// a tinted circle with a glyph, or, for a job waiting on an earlier stage,
/// an empty circle with a dashed outline. Each state has its own glyph, so
/// colour is never the only cue; the row next to it says the state in words
/// (`CodePipelineJobDisplayState.title`), so the mark is hidden from
/// VoiceOver.
struct StackPipelineJobStateIcon: View {

    let state: CodePipelineJobDisplayState
    var size: CGFloat = 24

    var body: some View {
        Group {
            if state == .waiting {
                Circle()
                    .strokeBorder(Color(.systemGray2), style: StrokeStyle(lineWidth: 1.5, dash: [3, 2.5]))
            } else {
                Image(systemName: state.glyph)
                    .font(.system(size: size * 0.42, weight: .bold))
                    .foregroundStyle(state.tint)
                    .frame(width: size, height: size)
                    .background(state.tint.opacity(0.15), in: Circle())
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

extension CodePipelineJobDisplayState {

    /// The job row's words. `hasStages`: the run groups its jobs in stages
    /// ("Waiting for previous stage"), else jobs wait on other jobs (GitHub).
    func title(hasStages: Bool) -> String {
        switch self {
        case .succeeded: return CodePipelineStatus.succeeded.title
        case .failed:    return CodePipelineStatus.failed.title
        case .running:   return CodePipelineStatus.running.title
        case .queued:    return CodePipelineStatus.queued.title
        case .cancelled: return CodePipelineStatus.cancelled.title
        case .skipped:   return CodePipelineStatus.skipped.title
        case .neutral:   return CodePipelineStatus.neutral.title
        case .waiting:
            return hasStages
                ? String(localized: "code.job.waitingForStage", defaultValue: "Waiting for previous stage",
                         comment: "Run detail: a CI job that waits for an earlier stage to finish before it can start.")
                : String(localized: "code.job.waitingForJobs", defaultValue: "Waiting for earlier jobs",
                         comment: "Run detail: a GitHub Actions job that waits for the jobs it needs to finish before it can start.")
        case .manual:
            return String(localized: "code.job.waitingForApproval", defaultValue: "Waiting for manual approval",
                          comment: "Run detail: a CI job that only starts when someone approves or starts it by hand.")
        case .notRun:
            return String(localized: "code.job.notRun", defaultValue: "Not run",
                          comment: "Run detail: a CI job (or stage) that never ran because the run ended before it (an earlier stage failed).")
        }
    }

    /// A stage header's summary: shorter words for a stage that waits.
    var stageTitle: String {
        switch self {
        case .waiting:
            return String(localized: "code.stage.waiting", defaultValue: "Waiting",
                          comment: "Run detail: summary of a CI stage whose jobs wait for an earlier stage.")
        case .manual:
            return String(localized: "code.stage.awaitingApproval", defaultValue: "Awaiting approval",
                          comment: "Run detail: summary of a CI stage whose jobs wait for a manual approval.")
        default:
            return title(hasStages: true)
        }
    }

    var glyph: String {
        switch self {
        case .succeeded: return "checkmark"
        case .failed:    return "xmark"
        case .running:   return "circle.fill"
        case .queued:    return "clock"
        case .waiting:   return "circle.dashed"
        case .manual:    return "play.fill"
        case .notRun:    return "minus"
        case .cancelled: return "stop.fill"
        case .skipped:   return "forward.end.fill"
        case .neutral:   return "equal"
        }
    }

    var tint: Color {
        switch self {
        case .succeeded: return .green
        case .failed:    return .red
        case .running:   return .blue
        case .manual:    return .orange
        case .queued, .waiting, .notRun, .cancelled, .skipped, .neutral: return Color(.systemGray)
        }
    }

    /// The colour of the state's words: the tint, or the secondary text
    /// colour for the grey states (readable in light and dark).
    var textStyle: AnyShapeStyle {
        switch self {
        case .succeeded, .failed, .running, .manual: return AnyShapeStyle(tint)
        default:                                     return AnyShapeStyle(.secondary)
        }
    }
}

#Preview {
    VStack(alignment: .leading, spacing: 10) {
        ForEach(CodePipelineJobDisplayState.allCases, id: \.self) { state in
            HStack {
                StackPipelineJobStateIcon(state: state)
                Text(state.title(hasStages: true))
                    .foregroundStyle(state.textStyle)
            }
        }
    }
    .padding()
}
