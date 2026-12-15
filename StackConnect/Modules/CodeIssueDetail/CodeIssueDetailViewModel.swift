import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol CodeIssueDetailViewModelProtocol: ObservableObject {
    var uiState: CodeIssueDetailUiState { get }
    /// First appearance only: the issue in full, its comments.
    func load() async
    /// Pull to refresh, tracked.
    func refresh() async
    /// Checks or unchecks the `index`-th task of the body at once, then
    /// saves the body; a refusal puts it back.
    func toggleTask(_ index: Int)
    func close(_ reason: CodeIssueCloseReason)
    func reopen()
    /// `true` once sent (the field empties).
    func sendComment(_ text: String) async -> Bool
    func closeReadOnlySheet(updateToken: Bool)
    func readOnlySheetDidDismiss()
    func tokenUpdateDidFinish()
    func dismissError()
    func dismissToast()
}

// MARK: - UiState

struct CodeIssueDetailUiState {
    let repository: CodeRepository
    let account: AccountModel
    let number: Int
    /// The row it was opened from until the detail answers.
    var issue: CodeIssue?
    var isLoading = false
    var hasLoaded = false
    var error: String?
    /// `nil` until read.
    var comments: [CodeIssueComment]?
    var commentsError: String?
    /// The StackConnect project the repository belongs to (`projects` flag).
    var projectName: String?
    var showsProject = false

    /// A task toggle is being saved: the checkboxes wait for it.
    var isSavingTasks = false
    var isChangingState = false
    var isSendingComment = false

    /// "This token only reads" → "Update Token" → the wizard.
    var tokenFlow = CodeReadOnlyTokenFlow()
    var errorMessage: String?
    var toast: ToastMessage?

    init(repository: CodeRepository, account: AccountModel, number: Int, issue: CodeIssue?) {
        self.repository = repository
        self.account = account
        self.number = number
        self.issue = issue
    }

    var host: CodeHostKind { repository.host }

    /// The body as Markdown runs and task items.
    var bodySegments: [CodeTaskList.Segment] {
        guard let body = issue?.body, !body.isEmpty else { return [] }
        return CodeTaskList.segments(of: body)
    }

    /// The task checkboxes toggle (GitHub, GitLab: the body is Markdown;
    /// Azure DevOps keeps HTML, shown read-only).
    var canToggleTasks: Bool { host != .azureDevOps && issue != nil }

    /// "Close as Not Planned" (GitHub only).
    var offersNotPlanned: Bool { host == .github }

    var isOpen: Bool { issue?.isOpen ?? true }
}

// MARK: - Implementation

/// One issue / work item (Issue detail board), plan
/// `code-repositories-and-feed.md` phase 5, flag `codeIssues`: the state,
/// the task progress with checkboxes that edit the body (optimistic, rolled
/// back when the host refuses), labels / assignee / project (Azure DevOps:
/// type, area, iteration, tags), the body, sub-issues, comments with a
/// composer, Close as Completed / Not Planned and Reopen. Writes go through
/// `CodeIssueWriteRunner` (read-only sheet after a 403).
@MainActor
final class CodeIssueDetailViewModel: CodeIssueDetailViewModelProtocol {

    @Published private(set) var uiState: CodeIssueDetailUiState

    let runner: CodeIssueWriteRunner
    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking
    private let featureFlags: FeatureFlags
    private let projectStore: (any StackProjectStoring)?
    /// The write in flight (tests await it).
    private(set) var writeTask: Task<Void, Never>?

    init(
        repository: CodeRepository,
        account: AccountModel,
        number: Int,
        issue: CodeIssue? = nil,
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        featureFlags: FeatureFlags = .shared,
        accessCache: CodeHostWriteAccessCache? = nil,
        projectStore: (any StackProjectStoring)? = nil,
        notificationCenter: NotificationCenter = .default
    ) {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.storage = storage
        self.keychain = keychain
        self.analytics = analytics
        let providers = providers ?? BackendEnvironment.codeHostProviders
        self.providers = providers
        self.featureFlags = featureFlags
        self.projectStore = projectStore ?? (featureFlags.isEnabled(.projects)
            ? StackProjectStore.store(for: storage, notificationCenter: notificationCenter) : nil)
        self.runner = CodeIssueWriteRunner(account: account, repository: repository, keychain: keychain, analytics: analytics,
                                           providers: providers, accessCache: accessCache, notificationCenter: notificationCenter)
        self.uiState = CodeIssueDetailUiState(repository: repository, account: account, number: number, issue: issue)
    }

    func load() async {
        guard !uiState.hasLoaded, !uiState.isLoading else { return }
        await performLoad()
    }

    func refresh() async {
        await performLoad()
        analytics.track(.action(.refresh, on: .codeIssueDetail, result: uiState.error == nil ? .success : .failure))
    }

    // MARK: - Loading

    private func performLoad() async {
        let repository = uiState.repository
        guard let reader = providers.makeCapability((any CodeIssueReading).self, for: uiState.account, keychain: keychain) else {
            uiState.error = CodeBrowsingCopy.noCredentials
            uiState.hasLoaded = true
            return
        }
        uiState.isLoading = true
        defer {
            uiState.isLoading = false
            uiState.hasLoaded = true
        }
        let number = uiState.number
        async let detail = Self.detail(reader, number: number, repository: repository)
        async let comments = Self.comments(reader, number: number, repository: repository)
        async let project: Void = loadProject()

        switch await detail {
        case .success(let issue):
            uiState.issue = issue
            uiState.error = nil
        case .failure(let error):
            Log.print.error("[CodeIssueDetail] Issue failed: \(error.category, privacy: .public)")
            uiState.error = error.message(host: repository.host)
        }
        switch await comments {
        case .success(let list):
            uiState.comments = list
            uiState.commentsError = nil
        case .failure(let error):
            Log.print.error("[CodeIssueDetail] Comments failed: \(error.category, privacy: .public)")
            uiState.commentsError = error.message(host: repository.host)
        }
        await project
    }

    /// The project the repository is in, when projects are on.
    private func loadProject() async {
        guard let projectStore else { return }
        uiState.showsProject = true
        let repository = uiState.repository
        let accountId = uiState.account.id
        do {
            let projects = try await projectStore.projects()
            let linked = projects.first { project in
                project.items.contains { item in
                    guard case .repository(let id, let host, let path) = item, id == accountId, host == repository.host else { return false }
                    return CodeRepository.isSameId("\(host.rawValue):\(path)", repository.id)
                }
            }
            uiState.projectName = linked?.name
        } catch {
            Log.print.notice("[CodeIssueDetail] Projects unread: \(error.localizedDescription, privacy: .public)")
        }
    }

    private nonisolated static func detail(_ reader: any CodeIssueReading, number: Int,
                                           repository: CodeRepository) async -> Result<CodeIssue, CodeHostError> {
        do {
            return .success(try await reader.issueDetail(number: number, in: repository))
        } catch {
            return .failure(CodeHostError.from(error))
        }
    }

    private nonisolated static func comments(_ reader: any CodeIssueReading, number: Int,
                                             repository: CodeRepository) async -> Result<[CodeIssueComment], CodeHostError> {
        do {
            return .success(try await reader.issueComments(number: number, in: repository))
        } catch {
            return .failure(CodeHostError.from(error))
        }
    }

    // MARK: - Tasks

    func toggleTask(_ index: Int) {
        guard uiState.canToggleTasks, !uiState.isSavingTasks, var issue = uiState.issue,
              let body = issue.body, let toggled = CodeTaskList.toggling(index, in: body) else { return }
        guard !runner.isKnownReadOnly else { return showReadOnlySheet() }
        let before = issue
        let checked = (CodeTaskProgress.parse(toggled)?.completed ?? 0) > (CodeTaskProgress.parse(body)?.completed ?? 0)
        issue.body = toggled
        // The host's count is stale until it answers: count the new body.
        issue.hostTaskProgress = nil
        uiState.issue = issue
        uiState.isSavingTasks = true
        let repository = uiState.repository
        let number = uiState.number
        writeTask = Task { [weak self] in
            guard let self else { return }
            let outcome = await runner.perform(.toggleTask(checked: checked), screen: .codeIssueDetail) { writer in
                try await writer.editIssue(number: number, CodeIssueEdit(body: toggled), in: repository)
            }
            uiState.isSavingTasks = false
            switch outcome {
            case .succeeded(let updated):
                apply(updated)
            case .needsWriteAccess:
                uiState.issue = before
                showReadOnlySheet()
            case .failed(let error):
                uiState.issue = before
                uiState.errorMessage = error.message(host: repository.host)
            }
        }
    }

    // MARK: - State

    func close(_ reason: CodeIssueCloseReason) {
        changeState(to: .closed, reason: reason)
    }

    func reopen() {
        changeState(to: .open, reason: nil)
    }

    private func changeState(to state: CodeIssueState, reason: CodeIssueCloseReason?) {
        guard uiState.issue != nil, !uiState.isChangingState else { return }
        guard !runner.isKnownReadOnly else { return showReadOnlySheet() }
        uiState.isChangingState = true
        let repository = uiState.repository
        let number = uiState.number
        let write: CodeIssueWrite = state == .closed ? .close(reason ?? .completed) : .reopen
        // GitHub and GitLab say why; Azure DevOps moves to its closed state.
        let closeReason = repository.host == .github ? reason : nil
        writeTask = Task { [weak self] in
            guard let self else { return }
            let outcome = await runner.perform(write, screen: .codeIssueDetail) { writer in
                try await writer.editIssue(number: number, CodeIssueEdit(state: state, closeReason: closeReason), in: repository)
            }
            uiState.isChangingState = false
            switch outcome {
            case .succeeded(let updated):
                apply(updated)
            case .needsWriteAccess:
                showReadOnlySheet()
            case .failed(let error):
                uiState.errorMessage = error.message(host: repository.host)
            }
        }
    }

    /// The host's answer, keeping what an edit doesn't return (sub-issues,
    /// the sub-issue counts).
    private func apply(_ updated: CodeIssue) {
        var merged = updated
        if let current = uiState.issue {
            if merged.subIssues.isEmpty { merged.subIssues = current.subIssues }
            if merged.subIssueProgress == nil { merged.subIssueProgress = current.subIssueProgress }
        }
        uiState.issue = merged
    }

    // MARK: - Comments

    func sendComment(_ text: String) async -> Bool {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, !uiState.isSendingComment else { return false }
        guard !runner.isKnownReadOnly else {
            showReadOnlySheet()
            return false
        }
        uiState.isSendingComment = true
        defer { uiState.isSendingComment = false }
        let repository = uiState.repository
        let number = uiState.number
        let outcome = await runner.perform(.comment, screen: .codeIssueDetail) { writer in
            try await writer.addIssueComment(body, number: number, in: repository)
        }
        switch outcome {
        case .succeeded(let comment):
            uiState.comments = (uiState.comments ?? []) + [comment]
            if var issue = uiState.issue {
                issue.commentCount = (issue.commentCount ?? 0) + 1
                uiState.issue = issue
            }
            uiState.toast = ToastMessage(CodeIssuesCopy.commentSent)
            return true
        case .needsWriteAccess:
            showReadOnlySheet()
        case .failed(let error):
            uiState.errorMessage = error.message(host: repository.host)
        }
        return false
    }

    // MARK: - Read-only token

    private func showReadOnlySheet() {
        uiState.tokenFlow.showSheet()
    }

    func closeReadOnlySheet(updateToken: Bool) {
        uiState.tokenFlow.closeSheet(updateToken: updateToken)
    }

    func readOnlySheetDidDismiss() {
        uiState.tokenFlow.sheetDidDismiss()
    }

    /// The wizard closed: the next write asks the host again.
    func tokenUpdateDidFinish() {
        uiState.tokenFlow.tokenUpdateDidFinish()
        runner.tokenChanged()
    }

    func dismissError() {
        uiState.errorMessage = nil
    }

    func dismissToast() {
        uiState.toast = nil
    }
}
