import SwiftUI

/// The pull request detail's bottom bar (PR detail board), for open pull
/// requests: Review with the pending comments count (the review sheet) and
/// Merge, outlined, the same width (the merge sheet; it stays on while the
/// merge is blocked and explains why there). Attach with
/// `.safeAreaInset(edge: .bottom)`.
struct CodePullRequestActionsBar: View {

    let pendingCount: Int
    var showsReview = true
    var showsMerge = false
    let onReview: () -> Void
    var onMerge: () -> Void = {}

    var body: some View {
        StackActionBar {
            HStack(spacing: 12) {
                if showsReview {
                    buildReviewButton()
                }
                if showsMerge {
                    buildMergeButton()
                }
            }
        }
    }

    private func buildMergeButton() -> some View {
        // Built like Review's label (same height), outlined.
        Button(action: onMerge) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.triangle.merge")
                    .accessibilityHidden(true)
                Text(CodeMergeCopy.mergeButton)
                    .fontWeight(.semibold)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 24)
            .padding(.vertical, 12)
            .foregroundStyle(Color.accentColor)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color(.separator), lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("codePullRequestDetail.merge")
    }

    private func buildReviewButton() -> some View {
        Button(action: onReview) {
            HStack(spacing: 8) {
                Text(CodeReviewCopy.reviewButton)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                if pendingCount > 0 {
                    Text(verbatim: "\(pendingCount)")
                        .font(.caption.weight(.bold))
                        .monospacedDigit()
                        .padding(.horizontal, 7)
                        .padding(.vertical, 1)
                        .foregroundStyle(Color.accentColor)
                        .background(Color.white, in: Capsule())
                }
            }
            .frame(maxWidth: .infinity, minHeight: 24)
            .padding(.vertical, 12)
            .foregroundStyle(.white)
            .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(CodeReviewCopy.reviewButton)
        .accessibilityValue(pendingCount > 0 ? CodeReviewCopy.pendingComments(pendingCount) : "")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("codePullRequestDetail.review")
    }
}

/// The conversation's last row (PR detail board): "Comment on the pull
/// request" and Send. The text stays while sending and after a failure.
struct CodePullRequestCommentComposer: View {

    @Binding var text: String
    let isSending: Bool
    let host: CodeHostKind
    let onSend: () -> Void

    private var hasText: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(CodeReviewCopy.generalCommentPlaceholder(host), text: $text, axis: .vertical)
                .lineLimit(1...6)
                .disabled(isSending)
                .accessibilityIdentifier("codePullRequestDetail.commentField")
            Button(action: onSend) {
                ZStack {
                    Text(CodeReviewCopy.send)
                        .fontWeight(.semibold)
                        .opacity(isSending ? 0 : 1)
                    if isSending {
                        ProgressView()
                    }
                }
            }
            .buttonStyle(.borderless)
            .disabled(isSending || !hasText)
            .accessibilityIdentifier("codePullRequestDetail.sendComment")
        }
        .padding(.vertical, 2)
    }
}
