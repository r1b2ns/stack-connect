import SwiftUI

/// The bottom bar of a pull request's files and diffs (Files board): "2
/// pending comments" and Review (the review sheet). Shown only when there
/// is something pending or a Review button. Attach with
/// `.safeAreaInset(edge: .bottom)`. (The detail has its own bar,
/// `CodePullRequestActionsBar`.)
struct CodeReviewPendingBar: View {

    let pendingCount: Int
    /// `nil`: no Review button (a merged or closed pull request).
    let onReview: (() -> Void)?

    var body: some View {
        if pendingCount > 0 || onReview != nil {
            StackActionBar {
                HStack(spacing: 12) {
                    if pendingCount > 0 {
                        Label {
                            Text(CodeReviewCopy.pendingComments(pendingCount))
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "clock")
                                .foregroundStyle(.orange)
                        }
                        .font(.subheadline.weight(.semibold))
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("codeReview.pendingCount")
                    }
                    Spacer(minLength: 8)
                    if let onReview {
                        Button(action: onReview) {
                            Text(CodeReviewCopy.reviewButton)
                                .fontWeight(.semibold)
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("codeReview.review")
                    }
                }
                .frame(minHeight: 36)
            }
        }
    }
}
