import SwiftUI

// MARK: - Factory

@MainActor
struct CodePullRequestDetailViewFactory {
    static func build(pull: CodePullRequest, repository: CodeRepository, account: AccountModel) -> some View {
        CodePullRequestDetailEntry(pull: pull, repository: repository, account: account)
    }
}

// MARK: - Entry

private struct CodePullRequestDetailEntry: View {
    @StateObject private var viewModel: CodePullRequestDetailViewModel

    init(pull: CodePullRequest, repository: CodeRepository, account: AccountModel) {
        _viewModel = StateObject(wrappedValue: CodePullRequestDetailViewModel(pull: pull, repository: repository, account: account))
    }

    var body: some View {
        CodePullRequestDetailView(viewModel: viewModel)
    }
}

// MARK: - View

/// One pull / merge request (PR detail board): title, state, author and
/// branches; Overview (changed files, checks, reviewers, description) and
/// Conversation (comments and reviews, oldest first, "New since your last
/// visit"). Pushed by a pull request row (`CodePullRequestButton`) and by
/// Today's pull request cards while `codeBrowsing` is ON.
struct CodePullRequestDetailView<ViewModel: CodePullRequestDetailViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: HomeCoordinator
    @Environment(\.openURL) private var openURL

    private var state: CodePullRequestDetailUiState { viewModel.uiState }
    private var repository: CodeRepository { state.repository }

    private var errorReportContext: ErrorReportContext {
        ErrorReportContext(screen: state.reference, account: state.account, appName: repository.fullPath)
    }

    var body: some View {
        // The header (from the row tapped) shows while the detail loads; the
        // full-screen error only when the pull request couldn't be read.
        StackLoadableContent(
            isLoading: false,
            hasContent: state.detail != nil || state.error == nil,
            error: state.error,
            errorReportContext: errorReportContext,
            onRetry: { Task { await viewModel.refresh() } }
        ) {
            buildList()
        }
        .navigationTitle(Text(verbatim: state.reference))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { buildToolbar() }
        .safeAreaInset(edge: .bottom) { buildActionsBar() }
        .trackScreen(.codePullRequestDetail)
        .task { await viewModel.load() }
    }

    private func buildList() -> some View {
        List {
            buildHeaderSection()
            if let error = state.error, state.detail != nil {
                StackInlineErrorSection(message: error, reportContext: errorReportContext)
            }
            buildTabsSection()
            switch state.tab {
            case .overview:
                buildOverview()
            case .conversation:
                buildConversation()
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .refreshable { await viewModel.refresh() }
    }

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if let url = state.webURL {
                StackTrackedButton(.openPullRequest, on: .codePullRequestDetail) {
                    openURL(url)
                } label: {
                    Image(systemName: "arrow.up.right.square")
                }
                .accessibilityLabel(CodeBrowsingCopy.openOn(repository.host))
                .accessibilityIdentifier("codePullRequestDetail.openOnHost")
            }
        }
    }

    /// Phases 4 and 5 put the Review and Merge buttons here (PR detail
    /// board's bottom bar: Review with the pending comments count, Merge),
    /// presenting their sheets. Nothing yet.
    @ViewBuilder
    private func buildActionsBar() -> some View {
        EmptyView()
    }

    // MARK: - Header

    private func buildHeaderSection() -> some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: state.title)
                    .font(.title3.bold())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("codePullRequestDetail.title")
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    let badge = CodePullRequestCopy.state(state.state)
                    StackCapsuleBadge(title: badge.title, color: badge.color)
                        .accessibilityIdentifier("codePullRequestDetail.state")
                    Text(verbatim: Self.byline(state))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                buildBranches()
            }
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private func buildBranches() -> some View {
        if let source = state.sourceBranch, let target = state.targetBranch {
            StackFlowLayout(spacing: 6, lineSpacing: 6) {
                StackChip(title: source, systemImage: "arrow.triangle.branch", isMonospaced: true)
                Image(systemName: "arrow.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 5)
                StackChip(title: target, isMonospaced: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(CodePullRequestCopy.branches(source: source, target: target))
        }
    }

    /// "#48 · ana-lima · 2 hours ago".
    static func byline(_ state: CodePullRequestDetailUiState) -> String {
        var parts = [state.reference]
        if let author = state.author, !author.isEmpty { parts.append(author) }
        if let date = state.createdAt { parts.append(date.formatted(.relative(presentation: .named))) }
        return parts.joined(separator: " · ")
    }

    // MARK: - Tabs

    private func buildTabsSection() -> some View {
        Section {
            Picker(selection: Binding(get: { state.tab }, set: { viewModel.selectTab($0) })) {
                ForEach(CodePullRequestDetailTab.allCases, id: \.self) { tab in
                    Text(CodePullRequestCopy.tabTitle(tab, count: tab == .conversation ? state.conversationCount : nil))
                        .tag(tab)
                }
            } label: {
                EmptyView()
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
            .accessibilityIdentifier("codePullRequestDetail.tabs")
        }
    }

    // MARK: - Overview

    @ViewBuilder
    private func buildOverview() -> some View {
        if state.detail == nil {
            Section {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        } else {
            Section {
                buildFilesRow()
            }
            buildChecksSection()
            buildReviewersSection()
            buildDescriptionSection()
        }
    }

    /// "Files Changed · 4 / +38 −6". Phase 3 makes it a button pushing the
    /// changed files (`HomeCoordinator.navigateToCodePullRequestFiles`, see
    /// `CodePullRequestDetailCoordinator.swift`); until then it only reads.
    private func buildFilesRow() -> some View {
        HStack(spacing: 12) {
            StackIconTile(systemName: "doc.on.doc", color: .blue)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: CodePullRequestCopy.filesChanged(count: state.detail?.changedFilesCount))
                    .font(.subheadline.weight(.semibold))
                if let additions = state.detail?.additions, let deletions = state.detail?.deletions {
                    StackLineCounts(additions: additions, deletions: deletions)
                }
            }
            Spacer(minLength: 8)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("codePullRequestDetail.files")
    }

    @ViewBuilder
    private func buildChecksSection() -> some View {
        if let checks = state.checks {
            Section {
                if let destination = state.checksDestination {
                    StackTrackedButton(.pullRequestChecks, on: .codePullRequestDetail) {
                        open(destination)
                    } label: {
                        buildChecksRow(checks, showsChevron: true)
                    }
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("codePullRequestDetail.checks")
                } else {
                    buildChecksRow(checks, showsChevron: false)
                        .accessibilityIdentifier("codePullRequestDetail.checks")
                }
            }
        }
    }

    private func buildChecksRow(_ checks: CodeCommitChecks, showsChevron: Bool) -> some View {
        StackChecksRow(status: checks.status, title: CodePullRequestCopy.checksTitle(checks), summary: checks.summary,
                       showsChevron: showsChevron)
    }

    private func open(_ destination: CodeCommitChecksDestination) {
        switch destination {
        case .run(let run):
            coordinator.navigateToPipelineRunDetail(run: run, repository: repository, account: state.account)
        case .runs:
            coordinator.navigateToCodeRuns(repository: repository, account: state.account, scope: state.runsScope)
        case .web(let url):
            openURL(url)
        }
    }

    @ViewBuilder
    private func buildReviewersSection() -> some View {
        if let reviewers = state.reviewers {
            Section {
                if reviewers.isEmpty {
                    Text(CodePullRequestCopy.noReviewers)
                        .foregroundStyle(.secondary)
                }
                ForEach(reviewers) { reviewer in
                    buildReviewerRow(reviewer)
                }
            } header: {
                Text(CodePullRequestCopy.reviewers)
            }
            .accessibilityIdentifier("codePullRequestDetail.reviewers")
        }
    }

    private func buildReviewerRow(_ reviewer: CodePullRequestReviewer) -> some View {
        let verdict = CodePullRequestCopy.verdict(reviewer.verdict)
        let notes = [reviewer.isRequired ? CodePullRequestCopy.required : nil, reviewer.isTeam ? CodePullRequestCopy.team : nil]
            .compactMap { $0 }
        return StackPersonRow(
            avatar: StackAvatar(initials: CodeCommitRow.initials(of: reviewer.name), tint: CodeCommitRow.tint(of: reviewer.login ?? reviewer.name),
                                size: 30, placeholderSymbol: reviewer.isTeam ? "person.2.fill" : "person.fill"),
            title: reviewer.isViewer ? CodePullRequestCopy.you : reviewer.name,
            subtitle: notes.isEmpty ? nil : notes.joined(separator: " · "),
            badge: StackPersonRow.Badge(title: verdict.title, color: verdict.color),
            showsChevron: false
        )
        .accessibilityIdentifier("codePullRequestDetail.reviewer.\(reviewer.id)")
    }

    @ViewBuilder
    private func buildDescriptionSection() -> some View {
        if let body = state.body {
            Section {
                if body.isEmpty {
                    Text(CodePullRequestCopy.noDescription)
                        .foregroundStyle(.secondary)
                } else {
                    StackMarkdownText(markdown: body)
                        .padding(.vertical, 2)
                        .textSelection(.enabled)
                }
            } header: {
                Text(CodePullRequestCopy.description)
            }
            .accessibilityIdentifier("codePullRequestDetail.description")
        }
    }

    // MARK: - Conversation

    /// Phase 4 adds the composer ("Comment on the pull request") under the
    /// last comment.
    @ViewBuilder
    private func buildConversation() -> some View {
        if let error = state.conversationError, state.threads == nil {
            StackInlineErrorSection(message: error, reportContext: errorReportContext)
        } else if state.threads == nil {
            Section {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        } else if state.conversation.isEmpty {
            Section {
                Text(CodePullRequestCopy.noComments)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("codePullRequestDetail.noComments")
            }
        } else {
            let firstNew = state.firstNewItemId
            ForEach(state.conversation) { item in
                Section {
                    CodePullRequestCommentRow(item: item)
                } header: {
                    if item.id == firstNew {
                        CodePullRequestNewDivider()
                    }
                }
            }
        }
    }
}

// MARK: - Comment row

/// One comment of the conversation (PR detail board): author, time and the
/// review's verdict; the file and line of a line comment; the body as
/// Markdown.
struct CodePullRequestCommentRow: View {

    let item: CodePullRequestConversationItem

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if item.isReply {
                    Image(systemName: "arrowshape.turn.up.left")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                Text(verbatim: item.comment.author ?? CodePullRequestCopy.someone)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if let date = item.comment.createdAt {
                    Text(date, format: .relative(presentation: .named, unitsStyle: .abbreviated))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                buildBadges()
            }
            if let file = item.fileName {
                HStack(spacing: 4) {
                    Image(systemName: "doc.text")
                        .accessibilityHidden(true)
                    Text(verbatim: CodePullRequestCopy.location(file: file, line: item.position?.line))
                        .fontDesign(.monospaced)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            if !item.comment.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                StackMarkdownText(markdown: item.comment.body)
                    .textSelection(.enabled)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("codePullRequestDetail.comment.\(item.comment.id)")
    }

    @ViewBuilder
    private func buildBadges() -> some View {
        HStack(spacing: 4) {
            if item.isOutdated && !item.isReply {
                StackCapsuleBadge(title: CodePullRequestCopy.outdated, color: Color(.systemGray))
            }
            if item.isResolved {
                StackCapsuleBadge(title: CodePullRequestCopy.resolved, color: .purple)
            }
            if let verdict = item.verdict {
                let badge = CodePullRequestCopy.verdict(verdict)
                StackCapsuleBadge(title: badge.title, color: badge.color)
            }
        }
        .fixedSize()
    }
}

/// "—— New Since Your Last Visit ——", above the first new comment.
struct CodePullRequestNewDivider: View {

    var body: some View {
        HStack(spacing: 8) {
            line
            Text(CodePullRequestCopy.newSinceLastVisit)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tint)
                .textCase(nil)
                .lineLimit(1)
                .layoutPriority(1)
            line
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("codePullRequestDetail.newDivider")
    }

    private var line: some View {
        Rectangle()
            .fill(.tint)
            .frame(height: 1)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
    }
}
