import SwiftUI

// MARK: - Factory

@MainActor
struct CodePullRequestDetailViewFactory {
    /// `focus`: from the Feed, scrolled to a comment or with the review
    /// sheet open.
    static func build(pull: CodePullRequest, repository: CodeRepository, account: AccountModel,
                      focus: CodePullRequestDetailFocus = .none) -> some View {
        CodePullRequestDetailEntry(pull: pull, repository: repository, account: account, focus: focus)
    }
}

// MARK: - Entry

private struct CodePullRequestDetailEntry: View {
    @StateObject private var viewModel: CodePullRequestDetailViewModel

    init(pull: CodePullRequest, repository: CodeRepository, account: AccountModel, focus: CodePullRequestDetailFocus) {
        _viewModel = StateObject(wrappedValue: CodePullRequestDetailViewModel(pull: pull, repository: repository, account: account,
                                                                              focus: focus))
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
    @Environment(\.dismiss) private var dismiss
    /// This screen presents the review sheet it opened.
    @State private var presenterId = UUID()
    /// The conversation composer's text (kept after a failure).
    @State private var generalComment = ""

    private var state: CodePullRequestDetailUiState { viewModel.uiState }
    private var repository: CodeRepository { state.repository }
    /// The review state, once the detail is read.
    private var reviewState: CodePullRequestReviewUiState? { viewModel.review?.uiState }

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
        // Before the bar: the toast sits above it, not over it.
        .toast(message: Binding(
            get: { reviewState?.toast },
            set: { if $0 == nil { viewModel.review?.dismissToast() } }
        ))
        .safeAreaInset(edge: .bottom) { buildActionsBar() }
        .codeReviewSheet(review: viewModel.review, presenterId: presenterId) { comment in
            openFile(of: comment)
        }
        .codeMergeSheet(merge: viewModel.merge) {
            dismiss()
        }
        .alert(
            CodeReviewCopy.errorTitle,
            isPresented: Binding(
                get: { reviewState?.generalComment.errorMessage != nil },
                set: { if !$0 { viewModel.review?.dismissGeneralCommentError() } }
            ),
            presenting: reviewState?.generalComment.errorMessage
        ) { _ in
            Button(String(localized: "OK")) { viewModel.review?.dismissGeneralCommentError() }
        } message: { message in
            Text(message)
        }
        .codeReadOnlyTokenFlow(
            reviewState?.generalComment.tokenFlow ?? CodeReadOnlyTokenFlow(), host: repository.host, purpose: .pullRequests,
            account: state.account, repository: repository,
            onCloseSheet: { viewModel.review?.closeReadOnlySheet(.generalComment, updateToken: $0) },
            onSheetDismiss: { viewModel.review?.readOnlySheetDidDismiss(.generalComment) },
            onTokenUpdateFinished: { Task { await viewModel.review?.tokenUpdateDidFinish(.generalComment) } }
        )
        .trackScreen(.codePullRequestDetail)
        .task { await viewModel.load() }
        // From the Feed (review requested): the review sheet once it can be
        // reviewed.
        .onChange(of: reviewState?.canReview == true, initial: true) { _, canReview in
            guard canReview, state.opensReviewOnArrival, let review = viewModel.review else { return }
            viewModel.reviewDidOpenOnArrival()
            review.presentReview(from: presenterId, on: .codePullRequestDetail)
        }
    }

    /// A pending comment tapped in the review sheet: its file's diff (the
    /// files list when the file isn't found).
    private func openFile(of comment: CodeReviewDraftComment) {
        guard let review = viewModel.review else { return }
        let path = comment.position.path
        Task {
            if await review.prepareFile(path) {
                coordinator.navigateToCodePullRequestFileDiff(review: review, path: path)
            } else {
                coordinator.navigateToCodePullRequestFiles(review: review)
            }
        }
    }

    private func buildList() -> some View {
        ScrollViewReader { proxy in
            buildListContent()
                // From the Feed (a comment, a mention): the comment once the
                // conversation is read.
                .onChange(of: state.focusedItemId, initial: true) { _, itemId in
                    guard let itemId else { return }
                    viewModel.focusDidScroll()
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(300))
                        withAnimation { proxy.scrollTo(itemId, anchor: .top) }
                    }
                }
        }
    }

    private func buildListContent() -> some View {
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

    /// PR detail board's bottom bar, for an open pull request: Review with
    /// the pending comments count (the review sheet) and Merge (the merge
    /// sheet) (`CodePullRequestActionsBar`). Hidden once merged or closed,
    /// and until the detail is read.
    @ViewBuilder
    private func buildActionsBar() -> some View {
        let showsReview = reviewState?.canReview == true
        let showsMerge = viewModel.merge?.uiState.canShowMerge == true
        if showsReview || showsMerge {
            CodePullRequestActionsBar(pendingCount: reviewState?.pendingCount ?? 0, host: repository.host, showsReview: showsReview, showsMerge: showsMerge) {
                viewModel.review?.presentReview(from: presenterId, on: .codePullRequestDetail)
            } onMerge: {
                Task { await viewModel.merge?.present() }
            }
        }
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
        if let date = state.createdAt { parts.append(date.formatted(.relative(presentation: .named).locale(.app))) }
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

    /// "Files Changed · 4 / +38 −6": pushes the changed files with the
    /// detail's review state (viewed marks, pending and line comments).
    @ViewBuilder
    private func buildFilesRow() -> some View {
        if let review = viewModel.review {
            StackTrackedButton(.pullRequestFiles, on: .codePullRequestDetail) {
                coordinator.navigateToCodePullRequestFiles(review: review)
            } label: {
                buildFilesLabel(showsChevron: true)
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("codePullRequestDetail.files")
        } else {
            buildFilesLabel(showsChevron: false)
                .accessibilityIdentifier("codePullRequestDetail.files")
        }
    }

    private func buildFilesLabel(showsChevron: Bool) -> some View {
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
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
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
                // On the header: on the section it would replace each
                // reviewer row's identifier.
                Text(CodePullRequestCopy.reviewers)
                    .accessibilityIdentifier("codePullRequestDetail.reviewers")
            }
        }
    }

    private func buildReviewerRow(_ reviewer: CodePullRequestReviewer) -> some View {
        let verdict = CodePullRequestCopy.verdict(reviewer.verdict, host: state.repository.host)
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

    /// The comments, then the composer ("Comment on the pull request").
    @ViewBuilder
    private func buildConversation() -> some View {
        buildComments()
        if state.threads != nil, let review = viewModel.review, let reviewState {
            Section {
                CodePullRequestCommentComposer(text: $generalComment, isSending: reviewState.generalComment.isSending, host: repository.host) {
                    let text = generalComment
                    Task {
                        if await review.sendGeneralComment(text) {
                            generalComment = ""
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func buildComments() -> some View {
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
                    CodePullRequestCommentRow(item: item, host: state.repository.host)
                        .id(item.id)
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
    /// The host, for the verdict's words (Azure DevOps "Rejected").
    let host: CodeHostKind

    var body: some View {
        CodeReviewCommentView(
            author: CodeReviewCommentView.authorName(of: item.comment),
            date: item.comment.createdAt,
            isReply: item.isReply,
            badges: badges,
            location: item.fileName.map { CodePullRequestCopy.location(file: $0, line: item.position?.line) },
            markdown: item.comment.body,
            verdictLine: verdictLine,
            host: host
        )
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("codePullRequestDetail.comment.\(item.comment.id)")
    }

    /// A review sent without a summary: its verdict as the body ("Requested
    /// changes") instead of an empty card.
    private var verdictLine: CodeReviewVerdict? {
        CodeReviewCommentView.verdictLine(verdict: item.verdict, body: item.comment.body)
    }

    private var badges: [CodeReviewCommentView.Badge] {
        var badges: [CodeReviewCommentView.Badge] = []
        if item.isOutdated && !item.isReply { badges.append(.outdated) }
        if item.isResolved { badges.append(.resolved) }
        if let verdict = item.verdict, verdictLine == nil { badges.append(.verdict(verdict, host: host)) }
        return badges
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
