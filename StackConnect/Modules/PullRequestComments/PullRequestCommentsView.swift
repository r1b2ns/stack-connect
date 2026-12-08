import SwiftUI

// MARK: - Factory

@MainActor
struct PullRequestCommentsViewFactory {
    static func build(target: TodayPullRequestTarget, account: AccountModel) -> some View {
        PullRequestCommentsEntry(target: target, account: account)
    }
}

// MARK: - Entry

private struct PullRequestCommentsEntry: View {
    @StateObject private var viewModel: PullRequestCommentsViewModel

    init(target: TodayPullRequestTarget, account: AccountModel) {
        _viewModel = StateObject(wrappedValue: PullRequestCommentsViewModel(target: target, account: account))
    }

    var body: some View {
        PullRequestCommentsView(viewModel: viewModel)
    }
}

// MARK: - View

/// A pull / merge request's comments (plan `today.md` §8, prototype board
/// 3), read only: what it is and where it stands, its checks, the comments
/// written since the last visit, the earlier ones and "Open in …" (replies
/// are written on the host, plan §11 default 4).
struct PullRequestCommentsView<ViewModel: PullRequestCommentsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var homeCoordinator: HomeCoordinator

    private var state: PullRequestCommentsUiState { viewModel.uiState }

    var body: some View {
        List {
            buildHeaderSection()
            if let run = state.latestRun {
                buildChecksSection(run)
            }
            buildCommentsSections()
            buildOpenSection()
        }
        .listStyle(.insetGrouped)
        .navigationTitle(state.reference)
        .navigationBarTitleDisplayMode(.inline)
        .trackScreen(.pullRequestComments)
        .task { await viewModel.load() }
        .refreshable { await viewModel.load() }
    }

    // MARK: - Header

    private func buildHeaderSection() -> some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                CodeHostBadge(host: state.repository.host, size: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text(state.title ?? state.reference)
                        .font(.headline)
                        .accessibilityIdentifier("pullRequestComments.title")
                    Text(verbatim: "\(state.repository.fullPath) \(state.reference)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    buildChips()
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("pullRequestComments.header")
            if let pull = state.pullRequest, let source = pull.sourceBranch, let target = pull.targetBranch {
                LabeledContent(PullRequestCommentsCopy.branches) {
                    Text(verbatim: "\(source) → \(target)")
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            if let author = state.pullRequest?.author {
                LabeledContent(PullRequestCommentsCopy.author) {
                    Text(author).lineLimit(1)
                }
            }
        }
    }

    @ViewBuilder
    private func buildChips() -> some View {
        let chips = PullRequestCommentsCopy.chips(status: state.status, awaitsYourReview: state.awaitsYourReview)
        if !chips.isEmpty {
            HStack(spacing: 6) {
                ForEach(chips, id: \.title) { chip in
                    StackCapsuleBadge(title: chip.title, color: chip.color)
                }
            }
            .padding(.top, 2)
        }
    }

    // MARK: - Checks

    private func buildChecksSection(_ run: CodePipelineRun) -> some View {
        Section {
            StackTrackedButton(.pullRequestChecks, on: .pullRequestComments) {
                homeCoordinator.navigateToPipelineRunDetail(run: run, repository: state.repository, account: state.account)
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(run.name ?? PipelineRunDetailCopy.untitled)
                            .lineLimit(1)
                        if let started = run.startedAt {
                            Text(started, format: .relative(presentation: .named))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 8)
                    StackPipelineStatusPill(status: run.status)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("pullRequestComments.checks")
        } header: {
            Text(PullRequestCommentsCopy.checks)
        }
    }

    // MARK: - Comments

    @ViewBuilder
    private func buildCommentsSections() -> some View {
        if !state.hasLoaded {
            Section {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        } else if state.isEmpty {
            Section {
                Text(PullRequestCommentsCopy.noComments)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("pullRequestComments.empty")
            }
        } else {
            if !state.newComments.isEmpty {
                Section {
                    ForEach(state.newComments) { comment in
                        PullRequestCommentRow(comment: comment, isNew: true)
                    }
                } header: {
                    Text(PullRequestCommentsCopy.newSinceLastVisit)
                }
            }
            if !state.earlierComments.isEmpty {
                Section {
                    ForEach(state.earlierComments) { comment in
                        PullRequestCommentRow(comment: comment, isNew: false)
                    }
                } header: {
                    Text(PullRequestCommentsCopy.earlier)
                }
            }
        }
    }

    // MARK: - Open

    @ViewBuilder
    private func buildOpenSection() -> some View {
        if let url = state.webURL {
            Section {
                StackExternalLink(
                    title: PipelineRunDetailCopy.openIn(state.repository.host),
                    systemImage: "safari",
                    destination: url,
                    button: .openPullRequest,
                    screen: .pullRequestComments
                )
                .accessibilityIdentifier("pullRequestComments.open")
            } footer: {
                Text(PullRequestCommentsCopy.replyOnHost(state.repository.host))
            }
        }
    }
}

// MARK: - Comment row

/// One comment: author and time, the file and line of a review comment, the
/// start of the body.
struct PullRequestCommentRow: View {

    let comment: CodeComment
    let isNew: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if isNew {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 8, height: 8)
                        .accessibilityLabel(PullRequestCommentsCopy.new)
                }
                Text(comment.author ?? PullRequestCommentsCopy.someone)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(comment.createdAt, format: .relative(presentation: .named, unitsStyle: .abbreviated))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let location = comment.location {
                Label {
                    Text(verbatim: location)
                        .font(.caption.monospaced())
                        .lineLimit(1)
                        .truncationMode(.head)
                } icon: {
                    Image(systemName: "doc.text")
                        .font(.caption)
                }
                .foregroundStyle(.secondary)
            }
            Text(comment.body)
                .font(.subheadline)
                .lineLimit(12)
                .textSelection(.enabled)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("pullRequestComments.comment.\(comment.id)")
    }
}

// MARK: - Copy

enum PullRequestCommentsCopy {

    struct Chip {
        let title: String
        let color: Color
    }

    static let branches = String(localized: "today.prComments.branches", defaultValue: "Branches",
                                 comment: "PR comments screen: the source and target branches of the pull request (e.g. feature → main).")
    static let author = String(localized: "today.prComments.author", defaultValue: "Author",
                               comment: "PR comments screen: who opened the pull request.")
    static let checks = String(localized: "today.prComments.checks", defaultValue: "Checks",
                               comment: "PR comments screen: section with the latest CI run of the pull request's branch.")
    static let newSinceLastVisit = String(localized: "today.prComments.newSinceLastVisit", defaultValue: "New Since Your Last Visit",
                                          comment: "PR comments screen: section of the comments written after the user last opened this screen.")
    static let earlier = String(localized: "today.prComments.earlier", defaultValue: "Earlier",
                                comment: "PR comments screen: section of the older comments.")
    static let noComments = String(localized: "today.prComments.none", defaultValue: "No recent comments.",
                                   comment: "PR comments screen: no comment of the last days is stored for this pull request.")
    static let new = String(localized: "New")
    static let someone = String(localized: "today.activity.someone", defaultValue: "Someone",
                                comment: "Today: stands for the author of a comment or event when the host doesn't name them.")

    static func replyOnHost(_ host: CodeHostKind) -> String {
        let name = host.displayName
        return String(localized: "today.prComments.replyOnHost", defaultValue: "To reply, open it in \(name).",
                      comment: "PR comments screen footer: the app is read only, replies are written on the host. The argument is GitHub, GitLab or Azure DevOps.")
    }

    static func chips(status: PullRequestCommentsStatus?, awaitsYourReview: Bool) -> [Chip] {
        var chips: [Chip] = []
        switch status {
        case .open?:
            chips.append(Chip(title: String(localized: "today.prComments.status.open", defaultValue: "Open",
                                            comment: "PR comments screen chip: the pull request is open."), color: .green))
        case .draft?:
            chips.append(Chip(title: String(localized: "today.prComments.status.draft", defaultValue: "Draft",
                                            comment: "PR comments screen chip: the pull request is a draft."), color: .secondary))
        case .merged?:
            chips.append(Chip(title: String(localized: "today.prComments.status.merged", defaultValue: "Merged",
                                            comment: "PR comments screen chip: the pull request was merged."), color: .purple))
        case nil:
            break
        }
        if awaitsYourReview {
            chips.append(Chip(title: String(localized: "today.prComments.awaitingYourReview", defaultValue: "Awaiting Your Review",
                                            comment: "PR comments screen chip: the user is asked to review this pull request."), color: .orange))
        }
        return chips
    }
}
