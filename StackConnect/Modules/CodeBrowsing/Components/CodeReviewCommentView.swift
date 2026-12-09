import SwiftUI

/// One pull request comment: `{↩} {author} {time} … {badges}`, the file and
/// line of a line comment, and the body as Markdown. Shared by the detail's
/// conversation (`CodePullRequestCommentRow`) and the threads and pending
/// comments under diff lines (`CodeReviewThreadCard`).
struct CodeReviewCommentView: View {

    struct Badge: Hashable {
        let title: String
        let color: Color
    }

    let author: String
    let date: Date?
    var isReply = false
    var badges: [Badge] = []
    /// "CodeTagsView.swift · line 42".
    var location: String?
    let markdown: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if isReply {
                    Image(systemName: "arrowshape.turn.up.left")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                Text(verbatim: author)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if let date {
                    Text(date, format: .relative(presentation: .named, unitsStyle: .abbreviated))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if !badges.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(badges, id: \.self) { badge in
                            StackCapsuleBadge(title: badge.title, color: badge.color)
                        }
                    }
                    .fixedSize()
                }
            }
            if let location {
                HStack(spacing: 4) {
                    Image(systemName: "doc.text")
                        .accessibilityHidden(true)
                    Text(verbatim: location)
                        .fontDesign(.monospaced)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            if !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                StackMarkdownText(markdown: markdown)
                    .textSelection(.enabled)
            }
        }
    }
}

extension CodeReviewCommentView.Badge {
    static var outdated: Self { Self(title: CodePullRequestCopy.outdated, color: Color(.systemGray)) }
    static var resolved: Self { Self(title: CodePullRequestCopy.resolved, color: .purple) }
    static var pending: Self { Self(title: CodeReviewCopy.pending, color: .orange) }

    static func verdict(_ verdict: CodeReviewVerdict) -> Self {
        let badge = CodePullRequestCopy.verdict(verdict)
        return Self(title: badge.title, color: badge.color)
    }
}
