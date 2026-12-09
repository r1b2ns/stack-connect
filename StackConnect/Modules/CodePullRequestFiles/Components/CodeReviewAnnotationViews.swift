import SwiftUI

/// What sits under a diff line (Files board): each thread with its replies
/// and Reply, each pending comment with its Pending badge and Edit / Delete.
struct CodeReviewAnnotationsView: View {

    let annotations: [CodeReviewAnnotation]
    /// The file's name, shown with the line (the "Comments Outside the
    /// Diff" list).
    var showsLocation = false
    let onReply: (CodeReviewThread) -> Void
    let onEdit: (CodeReviewDraftComment) -> Void
    let onDelete: (CodeReviewDraftComment) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(annotations) { annotation in
                switch annotation {
                case .thread(let thread):
                    CodeReviewThreadCard(thread: thread, showsLocation: showsLocation) {
                        onReply(thread)
                    }
                case .pending(let comment):
                    CodeReviewPendingCard(comment: comment, showsLocation: showsLocation,
                                          onEdit: { onEdit(comment) }, onDelete: { onDelete(comment) })
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    static func location(of position: CodeReviewLinePosition?) -> String? {
        guard let position else { return nil }
        return CodePullRequestCopy.location(file: (position.path as NSString).lastPathComponent, line: position.line)
    }
}

/// A conversation thread under its line: the root comment (Outdated /
/// Resolved), the replies, and Reply when the host takes one.
struct CodeReviewThreadCard: View {

    let thread: CodeReviewThread
    var showsLocation = false
    let onReply: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(thread.comments.enumerated()), id: \.element.id) { index, comment in
                CodeReviewCommentView(
                    author: CodeReviewCommentView.authorName(of: comment),
                    date: comment.createdAt,
                    isReply: index > 0,
                    badges: index == 0 ? rootBadges : [],
                    location: index == 0 && showsLocation ? CodeReviewAnnotationsView.location(of: thread.position) : nil,
                    markdown: comment.body
                )
                .accessibilityElement(children: .combine)
            }
            if thread.canReply {
                Button(action: onReply) {
                    Label(CodeReviewCopy.reply, systemImage: "arrowshape.turn.up.left")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("codeReview.reply.\(thread.id)")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color(.separator), lineWidth: 0.5)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("codeReview.thread.\(thread.id)")
    }

    private var rootBadges: [CodeReviewCommentView.Badge] {
        var badges: [CodeReviewCommentView.Badge] = []
        if thread.isOutdated { badges.append(.outdated) }
        if thread.isResolved == true { badges.append(.resolved) }
        return badges
    }
}

/// A comment kept on this device until the review is sent: "You", Pending,
/// the body, and Edit / Delete in a menu.
struct CodeReviewPendingCard: View {

    let comment: CodeReviewDraftComment
    var showsLocation = false
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            CodeReviewCommentView(
                author: CodePullRequestCopy.you,
                date: comment.createdAt,
                badges: [.pending],
                location: showsLocation ? CodeReviewAnnotationsView.location(of: comment.position) : nil,
                markdown: comment.body
            )
            .accessibilityElement(children: .combine)
            Menu {
                Button(action: onEdit) {
                    Label(CodeReviewCopy.edit, systemImage: "pencil")
                }
                Button(role: .destructive, action: onDelete) {
                    Label(CodeReviewCopy.delete, systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.body)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(CodeReviewCopy.moreActions)
            .accessibilityIdentifier("codeReview.pendingMenu.\(comment.id)")
        }
        .padding(.leading, 12)
        .padding(.vertical, 8)
        .padding(.trailing, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.55), lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: CodeReviewCopy.edit, onEdit)
        .accessibilityAction(named: CodeReviewCopy.delete, onDelete)
        .accessibilityIdentifier("codeReview.pending.\(comment.id)")
    }
}
