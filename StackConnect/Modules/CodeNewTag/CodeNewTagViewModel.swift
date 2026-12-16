import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol CodeNewTagViewModelProtocol: ObservableObject {
    var uiState: CodeNewTagUiState { get }
    /// The tags (names taken, version chips) and branches; first call only.
    func load() async
    func setName(_ name: String)
    func pick(_ suggestion: CodeVersionSuggestion)
    func setSource(_ source: CodeTagSource) async
    func selectBranch(_ name: String) async
    func selectCommit(_ sha: String)
    func setKind(_ kind: CodeTagKind)
    func setMessage(_ message: String)
    func create() async
    /// "Update Token" on the read-only banner.
    func updateToken()
    func tokenUpdateDidFinish()
    func dismissError()
}

// MARK: - UiState

/// Where the tag points: a branch's latest commit, or one of its recent
/// commits.
enum CodeTagSource: String, CaseIterable, Hashable {
    case branch
    case commit
}

enum CodeTagKind: String, CaseIterable, Hashable {
    case lightweight
    case annotated
}

struct CodeNewTagUiState {
    let repository: CodeRepository
    let account: AccountModel

    var form = CodeTagNameForm()
    var branches: [CodeBranch] = []
    var branch: String
    var source: CodeTagSource = .branch
    /// The branch's recent commits (Commit source).
    var commits: [CodeCommit] = []
    var isLoadingCommits = false
    var selectedCommitSHA: String?
    var kind: CodeTagKind
    var message = ""
    /// The message follows the name ("Release v2.6.1") until it's typed.
    var messageIsAuto = true

    var hasLoaded = false
    var loadError: String?

    var isCreating = false
    var created: CodeTag?
    /// "main (e81c2d4)", what the created tag points to.
    var createdTarget: String?
    /// A rule refused the tag (ruleset, protected tag, Create tag
    /// permission): the warning under the name.
    var isBlocked = false
    /// The token only reads (known from this session or the call): the
    /// banner, and Create stays off.
    var isReadOnly = false
    var tokenFlow = CodeReadOnlyTokenFlow()
    var errorMessage: String?

    init(repository: CodeRepository, account: AccountModel, kind: CodeTagKind) {
        self.repository = repository
        self.account = account
        self.branch = repository.defaultBranch ?? "main"
        self.kind = kind
    }

    var host: CodeHostKind { repository.host }
    var nameIssue: CodeTagNameIssue? { form.issue }

    /// The selected branch's tip.
    var branchSHA: String? { branches.first { $0.name == branch }?.commitSHA }

    /// The commit the tag will point to.
    var targetSHA: String? {
        switch source {
        case .branch: return branchSHA
        case .commit: return selectedCommitSHA
        }
    }

    /// "main (e81c2d4)" for a branch, "a41c9e0" for a commit.
    var targetDescription: String {
        switch source {
        case .branch: return CodeTagSources.describe(branch: branch, sha: branchSHA)
        case .commit: return selectedCommitSHA.map { String($0.prefix(7)) } ?? branch
        }
    }

    var trimmedMessage: String { message.trimmingCharacters(in: .whitespacesAndNewlines) }

    var canCreate: Bool {
        hasLoaded && nameIssue == nil && targetSHA != nil && !isReadOnly && !isCreating && created == nil && !isBlocked
            && (kind == .lightweight || !trimmedMessage.isEmpty)
    }

    var draft: CodeTagDraft? {
        guard let sha = targetSHA else { return nil }
        return CodeTagDraft(name: form.name, commitSHA: sha, message: kind == .annotated ? trimmedMessage : nil)
    }

    /// "Create Release with This Tag" where releases exist.
    var offersRelease: Bool { host.supportsReleaseCreation }
}

// MARK: - Implementation

/// New Tag (Code › Tags "+", every host): the name with version chips and
/// git's rules, a branch's latest commit or one of its recent commits,
/// lightweight or annotated with a message. Then "Tag v2.6.1 Created" with
/// "Create Release with This Tag" (GitHub, GitLab). A token that only reads
/// shows the banner; a rule that forbids the tag shows its warning.
@MainActor
final class CodeNewTagViewModel: CodeNewTagViewModelProtocol {

    /// Recent commits offered as the Commit source.
    static let recentCommits = 10

    @Published private(set) var uiState: CodeNewTagUiState

    let runner: CodeReleaseWriteRunner
    private var hasStartedLoading = false

    init(
        repository: CodeRepository,
        account: AccountModel,
        kind: CodeTagKind = .annotated,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        accessCache: CodeHostWriteAccessCache? = nil,
        notificationCenter: NotificationCenter = .default
    ) {
        self.runner = CodeReleaseWriteRunner(account: account, repository: repository, keychain: keychain, analytics: analytics,
                                             providers: providers, accessCache: accessCache, notificationCenter: notificationCenter)
        var state = CodeNewTagUiState(repository: repository, account: account, kind: kind)
        state.isReadOnly = runner.isKnownReadOnly
        self.uiState = state
    }

    func load() async {
        guard !hasStartedLoading else { return }
        hasStartedLoading = true
        guard let browser = runner.browser() else {
            uiState.loadError = CodeBrowsingCopy.noCredentials
            uiState.hasLoaded = true
            return
        }
        let loaded = await CodeTagSources.load(browser: browser, repository: uiState.repository)
        uiState.form.setTags(loaded.tags.map(\.name))
        uiState.branches = loaded.branches
        if !loaded.branches.contains(where: { $0.name == uiState.branch }),
           let first = loaded.branches.first(where: \.isDefault) ?? loaded.branches.first {
            uiState.branch = first.name
        }
        uiState.loadError = loaded.error?.message(host: uiState.host)
        updateAutoMessage()
        uiState.hasLoaded = true
    }

    func setName(_ name: String) {
        uiState.form.setName(name)
        uiState.isBlocked = false
        updateAutoMessage()
    }

    func pick(_ suggestion: CodeVersionSuggestion) {
        setName(suggestion.name)
    }

    func setSource(_ source: CodeTagSource) async {
        uiState.source = source
        if source == .commit {
            await loadCommits()
        }
    }

    func selectBranch(_ name: String) async {
        guard uiState.branch != name else { return }
        uiState.branch = name
        uiState.commits = []
        uiState.selectedCommitSHA = nil
        if uiState.source == .commit {
            await loadCommits()
        }
    }

    func selectCommit(_ sha: String) {
        uiState.selectedCommitSHA = sha
    }

    func setKind(_ kind: CodeTagKind) {
        uiState.kind = kind
    }

    func setMessage(_ message: String) {
        uiState.message = message
        uiState.messageIsAuto = false
    }

    func create() async {
        guard uiState.canCreate, let draft = uiState.draft else { return }
        uiState.isCreating = true
        defer { uiState.isCreating = false }
        let repository = uiState.repository
        let target = uiState.targetDescription
        let outcome = await runner.perform(.createTag(annotated: draft.isAnnotated), as: (any CodeTagCreating).self,
                                           screen: .codeNewTag) { writer in
            try await writer.createTag(draft, in: repository)
        }
        switch outcome {
        case .succeeded(let tag):
            uiState.created = tag
            uiState.createdTarget = target
        case .needsWriteAccess:
            uiState.isReadOnly = true
        case .failed(let failure):
            if failure.isBlocked {
                uiState.isBlocked = true
            } else {
                uiState.errorMessage = failure.message(host: repository.host)
            }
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

    // MARK: - Private

    /// "Release v2.6.1" while the message wasn't typed.
    private func updateAutoMessage() {
        guard uiState.messageIsAuto else { return }
        uiState.message = uiState.form.name.isEmpty ? "" : "Release \(uiState.form.name)"
    }

    private func loadCommits() async {
        guard uiState.commits.isEmpty, !uiState.isLoadingCommits, let browser = runner.browser() else { return }
        uiState.isLoadingCommits = true
        defer { uiState.isLoadingCommits = false }
        let branch = uiState.branch
        do {
            let page = try await browser.commits(in: uiState.repository, branch: branch, cursor: nil)
            guard uiState.branch == branch else { return }
            uiState.commits = Array(page.items.prefix(Self.recentCommits))
            if uiState.selectedCommitSHA == nil {
                uiState.selectedCommitSHA = uiState.commits.first?.sha
            }
        } catch {
            Log.print.notice("[CodeNewTag] Commits unread: \(CodeHostError.from(error).category, privacy: .public)")
        }
    }
}
