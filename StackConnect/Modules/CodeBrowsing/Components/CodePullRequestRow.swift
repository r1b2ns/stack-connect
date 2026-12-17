import SwiftUI

/// A pull request row as a button: the one place a pull request tap of
/// code navigation's list is handled. It pushes the pull request detail.
struct CodePullRequestButton: View {

    let pull: CodePullRequest
    let repository: CodeRepository
    let account: AccountModel
    /// The row's review state; `nil` while unknown (no badge).
    var review: CodePullRequestReviewSummary.State?
    /// The head commit's CI; `nil` leaves the dot's slot out.
    var ci: CodeCommitCIState?
    /// The screen the tap is reported on.
    let screen: AnalyticsScreen

    @EnvironmentObject private var coordinator: HomeCoordinator

    var body: some View {
        StackTrackedButton(.pullRequest, on: screen) {
            coordinator.navigateToCodePullRequestDetail(pull: pull, repository: repository, account: account)
        } label: {
            CodePullRequestRowLabel(pull: pull, host: repository.host, review: review, ci: ci, badgesBelow: true,
                                    accessory: .chevron)
        }
        .foregroundStyle(.primary)
        .accessibilityIdentifier("codePullRequest.\(pull.number)")
    }
}

/// The content of a pull request row (PR list board): `{CI dot} {title /
/// #42 · author · 2 days ago / [review state] [Draft]} {chevron or ↗}`.
/// Render it as the label of a button; the tap belongs to the caller.
struct CodePullRequestRowLabel: View {

    enum Accessory {
        /// Pushes a screen.
        case chevron
        /// Opens the host.
        case external
    }

    let pull: CodePullRequest
    /// The host, for its number form ("#42" or "!42").
    let host: CodeHostKind
    var review: CodePullRequestReviewSummary.State?
    /// `nil`: no CI slot. `.unknown` keeps the slot empty (aligned with
    /// the rows that have a dot).
    var ci: CodeCommitCIState?
    /// The review state and Draft on their own line (the pull request
    /// list); else Draft beside the title (the repository detail, as
    /// before).
    var badgesBelow = false
    let accessory: Accessory

    /// "#42 · octocat · 2 days ago" ("!42" on GitLab: the host's own form,
    /// as the detail's header writes it).
    static func detail(_ pull: CodePullRequest, host: CodeHostKind) -> String {
        var parts = [host.pullRequestReference(pull.number)]
        if let author = pull.author { parts.append(author) }
        if let date = pull.createdAt { parts.append(date.formatted(.relative(presentation: .named).locale(.app))) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let ci {
                buildCIDot(ci)
                    .padding(.top, 5)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(pull.title)
                        .font(.body)
                        .lineLimit(2)
                    if pull.isDraft && !badgesBelow {
                        buildDraftBadge()
                    }
                }
                Text(Self.detail(pull, host: host))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                buildBadges()
            }
            // The separator starts under the title, not under the dot.
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 8)
            buildAccessory()
                .padding(.top, 3)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func buildCIDot(_ ci: CodeCommitCIState) -> some View {
        switch ci {
        case .unknown:
            Color.clear.frame(width: 10, height: 10)
                .accessibilityHidden(true)
        case .none:
            StackPipelineStatusIcon(status: nil, style: .dot)
        case .status(let status):
            StackPipelineStatusIcon(status: status, style: .dot)
        }
    }

    @ViewBuilder
    private func buildBadges() -> some View {
        if badgesBelow && (review != nil || pull.isDraft || pull.closure != nil) {
            StackFlowLayout(spacing: 6, lineSpacing: 4) {
                if let closure = pull.closure {
                    // The Closed chip: Merged or Closed, as the detail says.
                    let badge = CodePullRequestCopy.state(closure == .merged ? .merged : .closed)
                    StackCapsuleBadge(title: badge.title, color: badge.color)
                }
                if let review {
                    let badge = CodePullRequestCopy.reviewState(review)
                    StackCapsuleBadge(title: badge.title, color: badge.color)
                }
                if pull.isDraft {
                    buildDraftBadge()
                }
            }
            .padding(.top, 2)
        }
    }

    private func buildDraftBadge() -> some View {
        StackCapsuleBadge(title: String(localized: "Draft", comment: "Code host: a draft pull / merge request."), color: .gray)
    }

    @ViewBuilder
    private func buildAccessory() -> some View {
        switch accessory {
        case .chevron:
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        case .external:
            Image(systemName: "arrow.up.right.square")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
    }
}
