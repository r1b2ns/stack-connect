import SwiftUI

// MARK: - Factory

@MainActor
struct CodeIssueDetailViewFactory {
    /// `issue` is the row it was opened from (shown until the detail
    /// answers); `nil` when only the number is known (a sub-issue).
    static func build(number: Int, issue: CodeIssue?, repository: CodeRepository, account: AccountModel) -> some View {
        CodeIssueDetailEntry(number: number, issue: issue, repository: repository, account: account)
    }
}

// MARK: - Entry

private struct CodeIssueDetailEntry: View {
    @StateObject private var viewModel: CodeIssueDetailViewModel

    init(number: Int, issue: CodeIssue?, repository: CodeRepository, account: AccountModel) {
        _viewModel = StateObject(wrappedValue: CodeIssueDetailViewModel(repository: repository, account: account,
                                                                        number: number, issue: issue))
    }

    var body: some View {
        CodeIssueDetailView(viewModel: viewModel)
    }
}

// MARK: - View

/// One issue / work item (Issue detail board): header with the state and
/// the task progress, Labels / Assignee / Project (Azure DevOps: Type,
/// Tags, Assignee, Area, Iteration), the body with task checkboxes,
/// sub-issues, comments with the composer, Close / Reopen.
struct CodeIssueDetailView<ViewModel: CodeIssueDetailViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: HomeCoordinator
    @State private var comment = ""

    private var state: CodeIssueDetailUiState { viewModel.uiState }
    private var repository: CodeRepository { state.repository }
    private var host: CodeHostKind { repository.host }

    private var errorReportContext: ErrorReportContext {
        ErrorReportContext(screen: CodeIssuesCopy.title(host), account: state.account, appName: repository.fullPath)
    }

    var body: some View {
        StackLoadableContent(
            isLoading: state.isLoading || !state.hasLoaded,
            hasContent: state.issue != nil,
            error: state.error,
            errorReportContext: errorReportContext,
            onRetry: { Task { await viewModel.refresh() } }
        ) {
            if let issue = state.issue {
                buildList(issue)
            }
        }
        .navigationTitle(state.issue.map { Self.reference(of: $0, host: host) } ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .trackScreen(.codeIssueDetail)
        .task { await viewModel.load() }
        .alert(
            CodeIssuesCopy.updateFailed,
            isPresented: Binding(get: { state.errorMessage != nil }, set: { if !$0 { viewModel.dismissError() } }),
            presenting: state.errorMessage
        ) { _ in
            Button(String(localized: "OK")) { viewModel.dismissError() }
        } message: { message in
            Text(message)
        }
        .toast(message: Binding(get: { state.toast }, set: { if $0 == nil { viewModel.dismissToast() } }))
        .codeReadOnlyTokenFlow(
            state.tokenFlow, host: host, purpose: .issues, account: state.account, repository: repository,
            onCloseSheet: { viewModel.closeReadOnlySheet(updateToken: $0) },
            onSheetDismiss: { viewModel.readOnlySheetDidDismiss() },
            onTokenUpdateFinished: { viewModel.tokenUpdateDidFinish() }
        )
    }

    /// "#117", or "Bug 4821" for a work item.
    static func reference(of issue: CodeIssue, host: CodeHostKind) -> String {
        if let workItem = issue.workItem { return CodeIssuesCopy.workItem(type: workItem.type, number: issue.number) }
        return "#\(issue.number)"
    }

    private func buildList(_ issue: CodeIssue) -> some View {
        List {
            buildHeaderSection(issue)
            if let error = state.error {
                StackInlineErrorSection(message: error, reportContext: errorReportContext)
            }
            buildFieldsSection(issue)
            buildBodySection(issue)
            buildSubIssuesSection(issue)
            buildCommentsSection()
            buildStateSection(issue)
            buildOpenSection(issue)
        }
        .listStyle(.insetGrouped)
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await viewModel.refresh() }
    }

    // MARK: - Header

    private func buildHeaderSection(_ issue: CodeIssue) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: "\(repository.fullPath) \(Self.reference(of: issue, host: host))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(issue.title)
                    .font(.title2.bold())
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    buildStateBadge(issue)
                    if let progress = issue.taskProgress {
                        Text(CodeIssuesCopy.tasksOf(progress))
                            .font(.subheadline)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .overlay(Capsule().strokeBorder(Color(.separator)))
                            .accessibilityIdentifier("codeIssueDetail.taskProgress")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("codeIssueDetail.header")
        }
    }

    /// "Open" in green, "Closed" in purple, "Not Planned" in grey; a work
    /// item's process state ("Active", "Closed") in the same colors.
    private func buildStateBadge(_ issue: CodeIssue) -> some View {
        let title: String
        if let workItem = issue.workItem {
            title = workItem.processState
        } else if !issue.isOpen, issue.closeReason == .notPlanned {
            title = CodeIssuesCopy.closedNotPlanned
        } else {
            title = CodeIssuesCopy.state(issue.state)
        }
        return Label(title, systemImage: issue.isOpen ? "smallcircle.filled.circle" : "checkmark.circle")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(CodeIssueStateIcon.color(of: issue), in: Capsule())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityIdentifier("codeIssueDetail.state")
    }

    // MARK: - Fields

    @ViewBuilder
    private func buildFieldsSection(_ issue: CodeIssue) -> some View {
        Section {
            if let workItem = issue.workItem {
                buildField(CodeIssuesCopy.type, value: workItem.type, identifier: "type")
                buildLabelsField(issue, title: CodeIssuesCopy.tags)
                buildField(CodeIssuesCopy.assignee, value: issue.assignees.first, identifier: "assignee")
                if let area = workItem.areaPath {
                    buildField(CodeIssuesCopy.area, value: area, identifier: "area")
                }
                if let iteration = workItem.iterationPath {
                    buildField(CodeIssuesCopy.iteration, value: iteration, identifier: "iteration")
                }
            } else {
                buildLabelsField(issue, title: CodeIssuesCopy.labels)
                buildField(CodeIssuesCopy.assignee, value: issue.assignees.isEmpty ? nil : issue.assignees.joined(separator: ", "),
                           identifier: "assignee")
            }
            if state.showsProject {
                buildField(CodeIssuesCopy.project, value: state.projectName, identifier: "project")
            }
        }
    }

    private func buildField(_ title: String, value: String?, identifier: String) -> some View {
        LabeledContent(title) {
            Text(value ?? CodeIssuesCopy.none)
                .foregroundStyle(value == nil ? .secondary : .primary)
                .multilineTextAlignment(.trailing)
        }
        .accessibilityIdentifier("codeIssueDetail.\(identifier)")
    }

    private func buildLabelsField(_ issue: CodeIssue, title: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
            Spacer(minLength: 8)
            if issue.labels.isEmpty {
                Text(CodeIssuesCopy.none)
                    .foregroundStyle(.secondary)
            } else {
                CodeIssueLabels(labels: issue.labels)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 220, alignment: .trailing)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("codeIssueDetail.labels")
    }

    // MARK: - Body

    private func buildBodySection(_ issue: CodeIssue) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Text(verbatim: issue.author ?? CodeIssuesCopy.someone)
                        .font(.subheadline.weight(.semibold))
                    if let date = issue.createdAt {
                        Text(date, format: .relative(presentation: .named, unitsStyle: .abbreviated).locale(.app))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                let segments = state.bodySegments
                if segments.isEmpty {
                    Text(CodeIssuesCopy.noDescription)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                        buildSegment(segment)
                    }
                }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("codeIssueDetail.body")
        }
    }

    @ViewBuilder
    private func buildSegment(_ segment: CodeTaskList.Segment) -> some View {
        switch segment {
        case .markdown(let text):
            StackMarkdownText(markdown: text, font: .body)
        case .task(let index, let text, let isDone, let depth):
            // Tracked by the write (`toggle_issue_task`).
            Button {
                viewModel.toggleTask(index)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: isDone ? "checkmark.square.fill" : "square")
                        .foregroundStyle(isDone ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .accessibilityHidden(true)
                    Text(StackMarkdown.inline(text))
                        .foregroundStyle(isDone ? .secondary : .primary)
                        .strikethrough(isDone)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.leading, CGFloat(depth) * 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!state.canToggleTasks || state.isSavingTasks)
            .accessibilityAddTraits(isDone ? .isSelected : [])
            .accessibilityIdentifier("codeIssueDetail.task.\(index)")
        }
    }

    // MARK: - Sub-issues

    @ViewBuilder
    private func buildSubIssuesSection(_ issue: CodeIssue) -> some View {
        if !issue.subIssues.isEmpty {
            Section {
                ForEach(issue.subIssues) { sub in
                    StackTrackedButton(.codeIssue, on: .codeIssueDetail) {
                        coordinator.navigateToCodeIssueDetail(number: sub.number, repository: repository, account: state.account)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: sub.state == .open ? "smallcircle.filled.circle" : "checkmark.circle")
                                .foregroundStyle(sub.state == .open ? .green : .purple)
                                .accessibilityLabel(CodeIssuesCopy.stateAccessibility(sub.state))
                            Text(verbatim: "\(host == .azureDevOps ? "" : "#")\(sub.number) \(sub.title)")
                                .foregroundStyle(.primary)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                        .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("codeIssueDetail.subIssue.\(sub.number)")
                }
            } header: {
                HStack {
                    Text(CodeIssuesCopy.subIssues(host))
                    Spacer()
                    if let progress = issue.subIssueProgress {
                        Text(verbatim: "\(progress.completed)/\(progress.total)")
                    }
                }
            }
        }
    }

    // MARK: - Comments

    private func buildCommentsSection() -> some View {
        Section {
            if let comments = state.comments {
                if comments.isEmpty {
                    Text(CodeIssuesCopy.noComments)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("codeIssueDetail.noComments")
                }
                ForEach(comments) { item in
                    CodeReviewCommentView(author: item.author ?? CodeIssuesCopy.someone, date: item.createdAt, markdown: item.body,
                                          host: host)
                        .padding(.vertical, 2)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("codeIssueDetail.comment.\(item.id)")
                }
            } else if let error = state.commentsError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
            StackCommentComposer(text: $comment, placeholder: CodeIssuesCopy.commentPlaceholder, sendTitle: CodeIssuesCopy.send,
                                 isSending: state.isSendingComment, fieldIdentifier: "codeIssueDetail.commentField",
                                 sendIdentifier: "codeIssueDetail.sendComment") {
                let text = comment
                Task {
                    if await viewModel.sendComment(text) {
                        comment = ""
                        // Sent: the keyboard goes, Close / Reopen show again.
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                }
            }
        } header: {
            Text(CodeIssuesCopy.commentsHeader)
        }
    }

    // MARK: - State

    @ViewBuilder
    private func buildStateSection(_ issue: CodeIssue) -> some View {
        Section {
            if issue.isOpen {
                buildStateButton(host == .azureDevOps ? CodeIssuesCopy.closeWorkItem : CodeIssuesCopy.closeCompleted,
                                 color: .purple, identifier: "close") {
                    viewModel.close(.completed)
                }
                if state.offersNotPlanned {
                    buildStateButton(CodeIssuesCopy.closeNotPlanned, color: .gray, identifier: "closeNotPlanned") {
                        viewModel.close(.notPlanned)
                    }
                }
            } else {
                buildStateButton(CodeIssuesCopy.reopen(host), color: .green, identifier: "reopen") {
                    viewModel.reopen()
                }
            }
        } footer: {
            Text(CodeIssuesCopy.writeNote)
                .accessibilityIdentifier("codeIssueDetail.writeNote")
        }
    }

    /// Close / Reopen, tracked by the write (`close_issue`, `reopen_issue`).
    private func buildStateButton(_ title: String, color: Color, identifier: String,
                                  action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Spacer()
                if state.isChangingState {
                    ProgressView()
                } else {
                    Text(title)
                        .fontWeight(.semibold)
                        .foregroundStyle(color)
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .disabled(state.isChangingState)
        .accessibilityIdentifier("codeIssueDetail.\(identifier)")
    }

    // MARK: - Open

    @ViewBuilder
    private func buildOpenSection(_ issue: CodeIssue) -> some View {
        if let url = CodeHostWebURL.sanitized(issue.webURL) {
            Section {
                StackExternalLink(
                    title: CodeBrowsingCopy.openOn(host),
                    systemImage: "safari",
                    destination: url,
                    button: .openRepository,
                    screen: .codeIssueDetail
                )
                .accessibilityIdentifier("codeIssueDetail.openOnHost")
            }
        }
    }
}
