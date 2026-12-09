import SwiftUI

/// One branch (Branches board): `{CI dot} {name [Default] [Protected] /
/// author · 2 days ago} {↑ahead ↓behind} {✓ when selected}`. Render it as the
/// label of a button; the tap belongs to the caller.
struct CodeBranchRow: View {

    let branch: CodeBranch
    let ci: CodeCommitCIState
    let isSelected: Bool

    var body: some View {
        CodeRefRow(name: branch.name, ci: ci, meta: meta, isSelected: isSelected) {
            if branch.isDefault {
                StackCapsuleBadge(title: CodeBrowsingCopy.defaultBadge, color: .blue)
            }
            if branch.isProtected {
                StackCapsuleBadge(title: CodeBrowsingCopy.protectedBadge, color: .orange)
            }
        } accessory: {
            if let ahead = branch.aheadCount, let behind = branch.behindCount, !branch.isDefault {
                Text(verbatim: "↑\(ahead) ↓\(behind)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(CodeBrowsingCopy.aheadBehind(ahead: ahead, behind: behind))
            }
        }
    }

    /// "r1b2ns · 2 days ago", or what the host gave of it.
    private var meta: String? {
        let parts = [branch.lastCommitAuthor, branch.lastCommitDate?.formatted(.relative(presentation: .named).locale(.app))]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
