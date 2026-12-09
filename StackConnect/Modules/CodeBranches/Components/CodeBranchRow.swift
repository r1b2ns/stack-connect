import SwiftUI

/// One branch (Branches board): `{CI dot} {name [Default] [Protected] /
/// author · 2 days ago} {↑ahead ↓behind} {✓ when selected}`. Render it as the
/// label of a button; the tap belongs to the caller.
struct CodeBranchRow: View {

    let branch: CodeBranch
    let ci: CodeCommitCIState
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 12) {
            buildDot()

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: branch.name)
                        .font(.body.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if branch.isDefault {
                        StackCapsuleBadge(title: CodeBrowsingCopy.defaultBadge, color: .blue)
                    }
                    if branch.isProtected {
                        StackCapsuleBadge(title: CodeBrowsingCopy.protectedBadge, color: .orange)
                    }
                }
                if let meta {
                    Text(verbatim: meta)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            // The separator starts under the name, not under the dot.
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }

            Spacer(minLength: 8)

            if let ahead = branch.aheadCount, let behind = branch.behindCount, !branch.isDefault {
                Text(verbatim: "↑\(ahead) ↓\(behind)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(CodeBrowsingCopy.aheadBehind(ahead: ahead, behind: behind))
            }

            if isSelected {
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// The tip's CI; an empty slot of the same width while unknown, so the
    /// names line up.
    @ViewBuilder
    private func buildDot() -> some View {
        switch ci {
        case .unknown:
            Color.clear.frame(width: 10, height: 10).accessibilityHidden(true)
        case .none:
            StackPipelineStatusIcon(status: nil, style: .dot)
        case .status(let status):
            StackPipelineStatusIcon(status: status, style: .dot)
        }
    }

    /// "r1b2ns · 2 days ago", or what the host gave of it.
    private var meta: String? {
        let parts = [branch.lastCommitAuthor, branch.lastCommitDate?.formatted(.relative(presentation: .named))]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
