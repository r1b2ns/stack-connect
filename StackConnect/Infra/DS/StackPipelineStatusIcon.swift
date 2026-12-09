import SwiftUI

/// The CI status of a commit or a branch tip as a small round mark, the
/// compact sibling of `StackPipelineStatusPill` for dense rows (code
/// navigation's branches and commits):
///
/// - `.dot`: a 10 pt dot in the status colour (a branch row);
/// - `.badge`: a 22 pt tinted circle with the status glyph (a commit row).
///
/// `status == nil` is "no CI": a grey dot / a dash. Leave the icon out
/// altogether when the status isn't known (not loaded, lookup failed).
struct StackPipelineStatusIcon: View {

    enum Style {
        case dot
        case badge
    }

    let status: CodePipelineStatus?
    var style: Style = .badge

    var body: some View {
        Group {
            switch style {
            case .dot:
                Circle()
                    .fill(color)
                    .frame(width: 10, height: 10)
            case .badge:
                Image(systemName: glyph)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(color)
                    .frame(width: 22, height: 22)
                    .background(color.opacity(0.15), in: Circle())
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var color: Color {
        guard let status else { return Color(.systemGray3) }
        switch status {
        // `.secondary` is a style, not a colour that tints a fill well.
        case .cancelled, .skipped, .neutral: return Color(.systemGray)
        default: return status.color
        }
    }

    /// A plainer glyph than the pill's (which sits inside a filled circle
    /// here already).
    private var glyph: String {
        guard let status else { return "minus" }
        switch status {
        case .succeeded: return "checkmark"
        case .failed:    return "xmark"
        case .running:   return "circle.fill"
        case .queued:    return "clock"
        case .cancelled: return "slash.circle"
        case .skipped:   return "forward.end"
        case .neutral:   return "minus"
        }
    }

    private var accessibilityText: Text {
        if let status {
            return Text("CI: \(status.title)", comment: "VoiceOver label of a pipeline status pill. The placeholder is the status, e.g. Passed.")
        }
        return Text(String(localized: "code.ci.none", defaultValue: "No CI",
                           comment: "VoiceOver label of a commit or branch without any CI run."))
    }
}

#Preview {
    VStack(spacing: 12) {
        HStack {
            StackPipelineStatusIcon(status: .succeeded, style: .dot)
            StackPipelineStatusIcon(status: .failed, style: .dot)
            StackPipelineStatusIcon(status: .running, style: .dot)
            StackPipelineStatusIcon(status: nil, style: .dot)
        }
        HStack {
            StackPipelineStatusIcon(status: .succeeded)
            StackPipelineStatusIcon(status: .failed)
            StackPipelineStatusIcon(status: .running)
            StackPipelineStatusIcon(status: nil)
        }
    }
}
