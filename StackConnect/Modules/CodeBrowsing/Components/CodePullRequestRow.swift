import SwiftUI

/// One open pull / merge request, opening it on its host: the repository
/// detail's section (flag `codeBrowsing` OFF) and the pull request list of
/// code navigation. `{title [Draft] / #42 · author · 2 days ago} ↗`.
struct CodePullRequestRow: View {

    let pull: CodePullRequest
    /// The screen the tap is reported on.
    let screen: AnalyticsScreen

    @Environment(\.openURL) private var openURL

    var body: some View {
        StackTrackedButton(.pullRequest, on: screen) {
            if let url = CodeHostWebURL.sanitized(pull.webURL) { openURL(url) }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(pull.title)
                            .font(.body)
                            .lineLimit(2)
                        if pull.isDraft {
                            StackCapsuleBadge(title: String(localized: "Draft", comment: "Code host: a draft pull / merge request."), color: .gray)
                        }
                    }
                    Text(Self.detail(pull))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.right.square")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
        .disabled(CodeHostWebURL.sanitized(pull.webURL) == nil)
    }

    /// "#42 · octocat · 2 days ago".
    static func detail(_ pull: CodePullRequest) -> String {
        var parts = ["#\(pull.number)"]
        if let author = pull.author { parts.append(author) }
        if let date = pull.createdAt { parts.append(date.formatted(.relative(presentation: .named))) }
        return parts.joined(separator: " · ")
    }
}
