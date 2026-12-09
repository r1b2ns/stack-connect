import SwiftUI

/// One changed file of a commit (CommitDetail board): `{A/M/D/R} {name /
/// directory} {+N −M} ›`. A pull request's file (Files board) adds its
/// comment threads, its pending comments and the viewed mark:
/// `{A/M/D/R} {name / directory} {💬 2} {✎ 1} {+N −M} {✓} ›`. Render it as
/// the label of a button; the tap belongs to the caller.
struct CodeFileChangeRow: View {

    let file: CodeFileChange
    /// `false` on Azure DevOps, which doesn't count lines.
    let showsLineCounts: Bool
    /// Pull request files: comment threads on the file.
    var commentCount = 0
    /// Pull request files: comments pending on this device.
    var pendingCount = 0
    /// Pull request files: marked viewed (`nil`: a commit's file, no mark).
    var isViewed: Bool?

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

            buildCounts()
            if showsLineCounts, let additions = file.additions, let deletions = file.deletions {
                StackLineCounts(additions: additions, deletions: deletions)
            }
            if let isViewed {
                Image(systemName: isViewed ? "checkmark.circle.fill" : "circle")
                    .font(.body)
                    .foregroundStyle(isViewed ? AnyShapeStyle(StackDiffPalette.addedText) : AnyShapeStyle(.tertiary))
                    .accessibilityHidden(true)
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(accessibilityValue)
    }

    @ViewBuilder
    private func buildCounts() -> some View {
        if commentCount > 0 {
            Label {
                Text(verbatim: "\(commentCount)")
            } icon: {
                Image(systemName: "text.bubble")
            }
            .labelStyle(CodeFileCountLabelStyle())
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
        }
        if pendingCount > 0 {
            Label {
                Text(verbatim: "\(pendingCount)")
            } icon: {
                Image(systemName: "clock")
            }
            .labelStyle(CodeFileCountLabelStyle())
            .foregroundStyle(.orange)
            .accessibilityHidden(true)
        }
    }

    /// "Viewed, 2 comments, 1 pending comment".
    private var accessibilityValue: String {
        var parts: [String] = []
        if isViewed == true { parts.append(CodeReviewCopy.viewed) }
        if commentCount > 0 { parts.append(CodeReviewCopy.comments(commentCount)) }
        if pendingCount > 0 { parts.append(CodeReviewCopy.pendingComments(pendingCount)) }
        return parts.joined(separator: ", ")
    }
}

/// An icon and a small count, tight.
private struct CodeFileCountLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon
            configuration.title
                .monospacedDigit()
        }
        .font(.caption.weight(.semibold))
    }
}
