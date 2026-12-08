import SwiftUI

/// The status of a CI run as a small tinted capsule with a glyph: "Passed",
/// "Failed", "Running"… Used by the code host repository rows and detail
/// (and the project CI widget of phase 5b).
struct StackPipelineStatusPill: View {

    let status: CodePipelineStatus

    var body: some View {
        Label(status.title, systemImage: status.systemImage)
            .labelStyle(.titleAndIcon)
            .font(.caption2)
            .fontWeight(.semibold)
            .foregroundStyle(status.color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(status.color.opacity(0.15))
            .clipShape(Capsule())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("CI: \(status.title)", comment: "VoiceOver label of a pipeline status pill. The placeholder is the status, e.g. Passed."))
    }
}

extension CodePipelineStatus {

    var title: String {
        switch self {
        case .queued:    return String(localized: "Queued", comment: "CI run status: waiting to start.")
        case .running:   return String(localized: "Running", comment: "CI run status: in progress.")
        case .succeeded: return String(localized: "Passed", comment: "CI run status: succeeded.")
        case .failed:    return String(localized: "Failed", comment: "CI run status: failed.")
        case .cancelled: return String(localized: "Canceled", comment: "CI run status: canceled.")
        case .skipped:   return String(localized: "Skipped", comment: "CI run status: skipped.")
        case .neutral:   return String(localized: "Finished", comment: "CI run status: completed, neither passed nor failed (manual, partially succeeded).")
        }
    }

    var systemImage: String {
        switch self {
        case .queued:    return "clock"
        case .running:   return "arrow.triangle.2.circlepath"
        case .succeeded: return "checkmark.circle.fill"
        case .failed:    return "xmark.circle.fill"
        case .cancelled: return "slash.circle"
        case .skipped:   return "forward.end.circle"
        case .neutral:   return "minus.circle"
        }
    }

    var color: Color {
        switch self {
        case .queued:    return .gray
        case .running:   return .blue
        case .succeeded: return .green
        case .failed:    return .red
        case .cancelled, .skipped, .neutral: return .secondary
        }
    }
}

#Preview {
    VStack(alignment: .leading) {
        StackPipelineStatusPill(status: .succeeded)
        StackPipelineStatusPill(status: .failed)
        StackPipelineStatusPill(status: .running)
        StackPipelineStatusPill(status: .queued)
    }
}
