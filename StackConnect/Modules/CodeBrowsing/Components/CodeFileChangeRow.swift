import SwiftUI

/// One changed file of a commit (CommitDetail board): `{A/M/D/R} {name /
/// directory} {+N −M} ›`. Render it as the label of a button; the tap
/// belongs to the caller.
struct CodeFileChangeRow: View {

    let file: CodeFileChange
    /// `false` on Azure DevOps, which doesn't count lines.
    let showsLineCounts: Bool

    var body: some View {
        HStack(spacing: 10) {
            StackFileChangeBadge(kind: file.kind)

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: file.fileName)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if !file.directory.isEmpty {
                    Text(verbatim: file.directory)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }
            // The separator starts under the name, not under the badge.
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }

            Spacer(minLength: 8)

            if showsLineCounts, let additions = file.additions, let deletions = file.deletions {
                StackLineCounts(additions: additions, deletions: deletions)
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
