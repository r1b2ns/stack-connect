import SwiftUI

/// The checks card of a commit or a pull request (code navigation):
/// `{status badge} {title / runs summary} {chevron}`. Render it as the label
/// of a button when it opens something; the tap belongs to the caller.
struct StackChecksRow: View {

    let status: CodePipelineStatus
    /// "Checks", "Checks: 1 of 3 failed".
    let title: String
    /// "Build & Test: Running · UI Tests: Failed".
    let summary: String
    let showsChevron: Bool

    var body: some View {
        HStack(spacing: 12) {
            StackPipelineStatusIcon(status: status)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .font(.subheadline.weight(.semibold))
                Text(verbatim: summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            Spacer(minLength: 8)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
