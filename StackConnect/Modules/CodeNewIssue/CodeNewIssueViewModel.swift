import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol CodeNewIssueViewModelProtocol: ObservableObject {
    var uiState: CodeNewIssueUiState { get }
    /// The labels to pick and the token's user (Assignee), best effort.
    func load() async
    func setTitle(_ title: String)
    func setBody(_ body: String)
    func setMode(_ mode: CodeNewIssueBodyMode)
    func insert(_ tool: CodeMarkdownTool)
    func toggleLabel(_ name: String)
    func setAssignToMe(_ assign: Bool)
    func setWorkItemType(_ type: String)
    func create() async
    /// "Update Token" on the read-only banner.
    func updateToken()
    func tokenUpdateDidFinish()
    func dismissError()
}

// MARK: - UiState

enum CodeNewIssueBodyMode: String, CaseIterable, Hashable {
    case write
    case preview
}

/// The New Issue toolbar's Markdown.
enum CodeMarkdownTool: CaseIterable, Hashable {
    case bold
    case code
    case taskList

    /// What it adds at the end of the body.
    var snippet: String {
        switch self {
        case .bold:     return "**\(CodeIssuesCopy.boldSample)**"
        case .code:     return "`\(CodeIssuesCopy.codeSample)`"
        case .taskList: return "- [ ] \(CodeIssuesCopy.taskSample)"
        }
    }

    /// Whether the snippet starts a line of its own.
    var startsLine: Bool { self == .taskList }

    /// `body` with the snippet: after a space (bold, code) or on a new line
    /// (a task).
    func applied(to body: String) -> String {
        guard !body.isEmpty else { return snippet }
        if startsLine {
            return body + (body.hasSuffix("\n") ? "" : "\n") + snippet
        }
        return body + (body.hasSuffix(" ") || body.hasSuffix("\n") ? "" : " ") + snippet
    }
}

struct CodeNewIssueUiState {
    let repository: CodeRepository
    let account: AccountModel

    var title = ""
    var body = ""
    var mode: CodeNewIssueBodyMode = .write
    var labelOptions: [CodeLabel] = []
    var selectedLabels: [String] = []
    var hasLoadedLabels = false
    /// The token's user, for "Me (login)".
    var viewer: CodeHostUser?
    var assignToMe = false
    /// Azure DevOps: Bug, User Story, Task, Feature.
    var workItemType = AzureDevOpsCodeHostProvider.defaultWorkItemType

    var isCreating = false
    var created: CodeIssue?
    /// The token only reads (known from this session or the call): the
    /// banner, and Create stays off.
    var isReadOnly = false
    var tokenFlow = CodeReadOnlyTokenFlow()
    var errorMessage: String?

    init(repository: CodeRepository, account: AccountModel) {
        self.repository = repository
        self.account = account
    }

    var host: CodeHostKind { repository.host }
    var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    var canCreate: Bool { !trimmedTitle.isEmpty && !isCreating && !isReadOnly && created == nil }
    var workItemTypes: [String] { AzureDevOpsCodeHostProvider.workItemTypes }
    /// Labels on GitHub and GitLab (Azure DevOps tags are free text).
    var offersLabels: Bool { host != .azureDevOps }

    /// "octocat", or the display name on Azure DevOps.
    var viewerName: String? {
        guard let viewer else { return nil }
        return host == .azureDevOps ? (viewer.displayName ?? viewer.login) : viewer.login
    }

    var draft: CodeIssueDraft {
        CodeIssueDraft(title: trimmedTitle, body: body.trimmingCharacters(in: .whitespacesAndNewlines), labels: selectedLabels,
                       assignees: assignToMe ? [viewerName].compactMap { $0 } : [],
                       workItemType: host == .azureDevOps ? workItemType : nil)
    }
}

// MARK: - Implementation

/// The New Issue / New Work Item sheet (New Issue board), plan
/// `code-repositories-and-feed.md` phase 5, flag `codeIssues`: the
/// repository, the title, the Markdown body with Write / Preview and a
/// toolbar (bold, code, task list), labels, "assign to me", the work item
/// type on Azure DevOps; "Issue #118 Created" with "Open Issue". A token
/// that only reads shows the banner with "Update Token".
@MainActor
final class CodeNewIssueViewModel: CodeNewIssueViewModelProtocol {

    @Published private(set) var uiState: CodeNewIssueUiState

    let runner: CodeIssueWriteRunner
    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let providers: any CodeHostProviderMaking
    private var hasLoaded = false

    init(
        repository: CodeRepository,
        account: AccountModel,
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        accessCache: CodeHostWriteAccessCache? = nil,
        notificationCenter: NotificationCenter = .default
    ) {
        self.storage = storage ?? SwiftDataStorable.shared
        self.keychain = keychain
        let providers = providers ?? BackendEnvironment.codeHostProviders
        self.providers = providers
        self.runner = CodeIssueWriteRunner(account: account, repository: repository, keychain: keychain, analytics: analytics,
                                           providers: providers, accessCache: accessCache, notificationCenter: notificationCenter)
        var state = CodeNewIssueUiState(repository: repository, account: account)
        state.isReadOnly = runner.isKnownReadOnly
        self.uiState = state
    }

    func load() async {
        guard !hasLoaded else { return }
        hasLoaded = true
        uiState.viewer = await CodeHostTokenUser.load(account: uiState.account, storage: storage, keychain: keychain,
                                                      providers: providers)
        guard uiState.offersLabels, let writer = runner.writer() else {
            uiState.hasLoadedLabels = true
            return
        }
        do {
            uiState.labelOptions = try await writer.issueLabels(in: uiState.repository)
        } catch {
            Log.print.notice("[CodeNewIssue] Labels unread: \(CodeHostError.from(error).category, privacy: .public)")
        }
        uiState.hasLoadedLabels = true
    }

    func setTitle(_ title: String) {
        uiState.title = title
    }

    func setBody(_ body: String) {
        uiState.body = body
    }

    func setMode(_ mode: CodeNewIssueBodyMode) {
        uiState.mode = mode
    }

    func insert(_ tool: CodeMarkdownTool) {
        uiState.body = tool.applied(to: uiState.body)
        uiState.mode = .write
    }

    func toggleLabel(_ name: String) {
        if let index = uiState.selectedLabels.firstIndex(of: name) {
            uiState.selectedLabels.remove(at: index)
        } else {
            uiState.selectedLabels.append(name)
        }
    }

    func setAssignToMe(_ assign: Bool) {
        uiState.assignToMe = assign && uiState.viewerName != nil
    }

    func setWorkItemType(_ type: String) {
        guard uiState.workItemTypes.contains(type) else { return }
        uiState.workItemType = type
    }

    func create() async {
        guard uiState.canCreate else { return }
        uiState.isCreating = true
        defer { uiState.isCreating = false }
        let draft = uiState.draft
        let repository = uiState.repository
        let outcome = await runner.perform(.create, screen: .codeNewIssue) { writer in
            try await writer.createIssue(draft, in: repository)
        }
        switch outcome {
        case .succeeded(let issue):
            uiState.created = issue
        case .needsWriteAccess:
            uiState.isReadOnly = true
        case .failed(let error):
            uiState.errorMessage = error.message(host: repository.host)
        }
    }

    func updateToken() {
        uiState.tokenFlow.updateToken()
    }

    /// The wizard closed: try again with the new token.
    func tokenUpdateDidFinish() {
        uiState.tokenFlow.tokenUpdateDidFinish()
        runner.tokenChanged()
        uiState.isReadOnly = false
    }

    func dismissError() {
        uiState.errorMessage = nil
    }
}
