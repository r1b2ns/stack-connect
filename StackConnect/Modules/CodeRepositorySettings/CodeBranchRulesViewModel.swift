import Foundation

// MARK: - Protocol

@MainActor
protocol CodeBranchRulesViewModelProtocol: ObservableObject {
    var uiState: CodeBranchRulesUiState { get }
    /// The branch's rules; first call only.
    func load() async
    /// An edit in the sheet (nothing is sent until Save).
    func update(_ rules: CodeBranchRules)
    /// Save: every rule in one call.
    func save() async -> CodeRepositorySettingsSaveResult
    /// "Remove Protection" / "Unprotect".
    func remove() async -> CodeRepositorySettingsSaveResult
}

// MARK: - UiState

struct CodeBranchRulesUiState: Equatable {
    let host: CodeHostKind
    /// `nil`: a new GitLab protected branch, named in the sheet.
    let branch: String?
    /// GitLab: the branches already protected (a new one can't repeat them).
    let protectedNames: [String]

    var rules: CodeBranchRules?
    /// As read; Save is enabled once `rules` differ (or the branch had none).
    var original: CodeBranchRules?
    /// The branch had rules when the sheet opened ("Remove Protection").
    var existed = false
    var isLoading = false
    var hasLoaded = false
    var loadError: String?
    /// GitHub: protection needs a paid plan (a private repository on the
    /// Free plan): the notice with "See GitHub Plans" instead of the rules.
    var needsPaidPlan = false

    var isNew: Bool { branch == nil }

    /// The branch named by the rules (typed for a new GitLab one).
    var branchName: String { rules?.branch ?? branch ?? "" }

    var isValid: Bool {
        guard let rules else { return false }
        if case .gitlab(let protected) = rules {
            let name = protected.name.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !name.contains(" ") else { return false }
            if isNew, protectedNames.contains(name) { return false }
        }
        return true
    }

    var canSave: Bool { isValid && (rules != original || !existed) }
    var canRemove: Bool { existed && !isNew }
}

// MARK: - Implementation

/// A branch's protection (GitHub), protected branch (GitLab): read when
/// the sheet opens, edited locally, saved in one call through the settings
/// runner; the screen hears about the result through `onChange` and about a
/// read-only token or a missing role through `onAccess`.
@MainActor
final class CodeBranchRulesViewModel: CodeBranchRulesViewModelProtocol {

    @Published private(set) var uiState: CodeBranchRulesUiState

    private let runner: CodeRepositorySettingsRunner
    private let onChange: (CodeBranchRules?, String) -> Void
    private let onAccess: (CodeRepositorySettingsAccess) -> Void
    private var hasStartedLoading = false

    init(branch: String?, protectedNames: [String] = [], runner: CodeRepositorySettingsRunner,
         onChange: @escaping (CodeBranchRules?, String) -> Void,
         onAccess: @escaping (CodeRepositorySettingsAccess) -> Void) {
        self.runner = runner
        self.onChange = onChange
        self.onAccess = onAccess
        self.uiState = CodeBranchRulesUiState(host: runner.host, branch: branch, protectedNames: protectedNames)
    }

    func load() async {
        guard !hasStartedLoading else { return }
        hasStartedLoading = true
        guard let branch = uiState.branch else {
            // A new GitLab protected branch: Maintainers push and merge.
            uiState.rules = .gitlab(GitLabProtectedBranch(name: ""))
            uiState.hasLoaded = true
            return
        }
        guard let manager = runner.manager() else {
            uiState.loadError = CodeBrowsingCopy.noCredentials
            uiState.hasLoaded = true
            return
        }
        uiState.isLoading = true
        defer {
            uiState.isLoading = false
            uiState.hasLoaded = true
        }
        do {
            let rules = try await manager.branchRules(for: branch, in: runner.repository)
            uiState.existed = rules != nil
            let shown = rules ?? Self.newRules(host: uiState.host, branch: branch)
            uiState.rules = shown
            uiState.original = shown
        } catch CodeRepositorySettingsError.planRequired {
            // A plan limit, not the token or the role: no banner, no lock.
            Log.print.notice("[RepositorySettings] Branch rules need a paid plan")
            uiState.needsPaidPlan = true
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[RepositorySettings] Branch rules unread: \(codeHostError.category, privacy: .public)")
            uiState.loadError = codeHostError.message(host: uiState.host)
        }
    }

    func update(_ rules: CodeBranchRules) {
        uiState.rules = rules
    }

    func save() async -> CodeRepositorySettingsSaveResult {
        guard uiState.canSave, var rules = uiState.rules else { return .failed(CodeRepositorySettingsCopy.cantSaveRules) }
        if case .gitlab(var protected) = rules {
            protected.name = protected.name.trimmingCharacters(in: .whitespaces)
            rules = .gitlab(protected)
        }
        let outcome = await runner.perform(.saveBranchRules, screen: .codeRepositorySettingsSheet) { manager, repository in
            try await manager.saveBranchRules(rules, in: repository)
        }
        switch outcome {
        case .succeeded(let saved):
            uiState.rules = saved
            uiState.original = saved
            uiState.existed = true
            onChange(saved, saved.branch)
            return .saved
        case .needsWriteAccess:
            onAccess(.readOnlyToken)
            return .blocked
        case .notAdmin:
            onAccess(.notAdmin)
            return .blocked
        case .failed(let message):
            return .failed(message)
        }
    }

    func remove() async -> CodeRepositorySettingsSaveResult {
        guard uiState.canRemove else { return .blocked }
        let branch = uiState.branchName
        let outcome = await runner.perform(.removeBranchRules, screen: .codeRepositorySettingsSheet) { manager, repository in
            try await manager.removeBranchRules(for: branch, in: repository)
        }
        switch outcome {
        case .succeeded:
            uiState.existed = false
            onChange(nil, branch)
            return .saved
        case .needsWriteAccess:
            onAccess(.readOnlyToken)
            return .blocked
        case .notAdmin:
            onAccess(.notAdmin)
            return .blocked
        case .failed(let message):
            return .failed(message)
        }
    }

    /// What an unprotected branch starts with in the sheet.
    static func newRules(host: CodeHostKind, branch: String) -> CodeBranchRules {
        switch host {
        case .github:      return .github(GitHubBranchProtection(branch: branch))
        case .gitlab:      return .gitlab(GitLabProtectedBranch(name: branch))
        case .azureDevOps: return .azure(AzureBranchPolicies(branch: branch))
        }
    }
}
