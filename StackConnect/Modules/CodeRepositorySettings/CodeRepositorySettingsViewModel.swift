import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol CodeRepositorySettingsViewModelProtocol: ObservableObject {
    var uiState: CodeRepositorySettingsUiState { get }
    var toastMessage: ToastMessage? { get set }
    /// The settings; first call only.
    func load() async
    /// Pull to refresh, "Try Again" on the load error.
    func reload() async
    /// A toggle or picker: saved at once (optimistic, restored on failure).
    func change(_ change: CodeRepositorySettingChange) async
    /// A sheet's save (text, topics, default branch, merge methods,
    /// visibility, archive): applied once the host accepts it.
    func save(_ change: CodeRepositorySettingChange) async -> CodeRepositorySettingsSaveResult
    /// Danger Zone: archive / unarchive (GitHub, GitLab), disable / enable
    /// (Azure DevOps), after the confirmation; a refusal shows the alert.
    func toggleArchive() async
    /// "Try Again" on the error alert.
    func retry() async
    func dismissError()
    /// "Update Token" on the read-only banner.
    func updateToken()
    func tokenUpdateDidFinish()
    /// The branches, for the default branch and branch policy pickers.
    func loadBranches() async -> [String]
    /// A sheet saved or removed branch rules: the summaries follow.
    func branchRulesDidChange(_ rules: CodeBranchRules?, branch: String)
    /// A sheet learned the token only reads / the role can't.
    func accessDidChange(_ access: CodeRepositorySettingsAccess)
    /// Azure DevOps: the branch whose policies show (read again).
    func selectPolicyBranch(_ branch: String) async
    /// Azure DevOps: a policy toggle or the reviewer count, saved at once
    /// (optimistic, restored on failure). `key` names the row.
    func changePolicies(_ policies: AzureBranchPolicies, key: String) async
    /// Azure DevOps: the merge types sheet's Save.
    func savePolicies(_ policies: AzureBranchPolicies) async -> CodeRepositorySettingsSaveResult
    /// The runner the sheets write through.
    var runner: CodeRepositorySettingsRunner { get }
}

// MARK: - UiState

/// How a sheet's save ended.
enum CodeRepositorySettingsSaveResult: Equatable, Sendable {
    case saved
    /// The banner on the screen now explains it (read-only token, no admin).
    case blocked
    case failed(String)
}

/// How a row shows its value.
enum CodeRepositorySettingRowMode: Equatable, Sendable {
    /// A control that saves as it changes, a row that opens a sheet.
    case edit
    /// The control is shown but can't be used (the token only reads, the
    /// repository is archived).
    case locked
    /// The value as text with a lock (the role can't change settings).
    case text
}

/// What the alert's "Try Again" sends again.
enum CodeRepositorySettingsRetry: Equatable, Sendable {
    case change(CodeRepositorySettingChange)
    case policies(AzureBranchPolicies, key: String)
}

struct CodeRepositorySettingsUiState {
    let account: AccountModel
    var repository: CodeRepository

    var settings: CodeRepositorySettings?
    var isLoading = false
    var hasLoaded = false
    var loadError: String?

    /// Rows whose change is being saved ("Saving…").
    var savingRows: Set<String> = []
    /// Rows whose last change failed ("Didn't save. Value restored.").
    var failedRows: Set<String> = []
    /// The change the alert's "Try Again" sends again.
    var failedChange: CodeRepositorySettingsRetry?
    var errorMessage: String?

    /// Learned from a write this session (overrides the read's).
    var accessOverride: CodeRepositorySettingsAccess?
    var tokenFlow = CodeReadOnlyTokenFlow()

    /// Azure DevOps: the branch whose policies are shown, its policies,
    /// and the branches the picker offers.
    var policyBranch: String?
    var azurePolicies: AzureBranchPolicies?
    var isLoadingPolicies = false
    var policiesError: String?
    var branches: [String] = []

    init(repository: CodeRepository, account: AccountModel) {
        self.repository = repository
        self.account = account
    }

    var host: CodeHostKind { repository.host }

    var access: CodeRepositorySettingsAccess {
        accessOverride ?? settings?.access ?? .canEdit
    }

    var showsReadOnlyBanner: Bool { access == .readOnlyToken }
    /// The role can't change any setting, or (Azure DevOps) some of them:
    /// shown as soon as the settings load, before any write.
    var showsNotAdminBanner: Bool { access == .notAdmin || !deniedPermissions.isEmpty }

    /// Permissions the person lacks while the rest can be edited; empty once
    /// the whole screen is locked (the banner and locks already say so).
    var deniedPermissions: Set<CodeRepositorySettingsPermission> {
        access == .canEdit ? settings?.deniedPermissions ?? [] : []
    }

    /// `change` needs a permission the person lacks.
    func isDenied(_ change: CodeRepositorySettingChange) -> Bool {
        change.requiredPermission.map(deniedPermissions.contains) ?? false
    }

    /// Values shown as text with a lock (no admin role).
    var showsValuesAsText: Bool { access == .notAdmin }

    /// Controls can't be used: the token only reads, the role can't.
    var isLocked: Bool { access != .canEdit }

    var isArchived: Bool { settings?.isArchived ?? false }

    /// A control other than unarchive can't be used.
    var isEditingLocked: Bool { isLocked || isArchived }

    var canToggleArchive: Bool {
        !isLocked && !deniedPermissions.contains(.disable) && (settings?.canArchive ?? false)
    }

    /// How every row but archive shows.
    var rowMode: CodeRepositorySettingRowMode {
        if showsValuesAsText { return .text }
        return isEditingLocked ? .locked : .edit
    }

    /// How a row that needs `permission` shows: as text with a lock when
    /// the person lacks it, else like every other row.
    func rowMode(needing permission: CodeRepositorySettingsPermission) -> CodeRepositorySettingRowMode {
        deniedPermissions.contains(permission) ? .text : rowMode
    }

    func isSaving(_ key: String) -> Bool { savingRows.contains(key) }
    func hasFailed(_ key: String) -> Bool { failedRows.contains(key) }

    /// A row's "Saving…" / "Didn't save" state.
    func saveState(_ key: String) -> StackSaveState {
        if isSaving(key) { return .saving(CodeRepositorySettingsCopy.saving) }
        if hasFailed(key) { return .failed(CodeRepositorySettingsCopy.notSaved) }
        return .idle
    }

    /// Azure DevOps: the branches the policy picker offers (the default
    /// branch first, then those with policies, then the others).
    var policyBranchOptions: [String] {
        var seen: [String] = []
        let candidates = [settings?.defaultBranch, policyBranch].compactMap { $0 }
            + (settings?.azure?.branchesWithPolicies ?? []) + branches
        for branch in candidates where !branch.isEmpty && !seen.contains(branch) { seen.append(branch) }
        return seen
    }
}

// MARK: - Implementation

/// Repository Settings (repository home "…" › Repository Settings, every
/// host with code browsing): the host's settings in sections, toggles and
/// pickers saved as they change, sheets for the rest. A token that only
/// reads shows the orange banner and locks the controls; a role that can't
/// shows the values as text.
@MainActor
final class CodeRepositorySettingsViewModel: CodeRepositorySettingsViewModelProtocol {

    @Published private(set) var uiState: CodeRepositorySettingsUiState
    @Published var toastMessage: ToastMessage?

    let runner: CodeRepositorySettingsRunner
    private var hasStartedLoading = false
    private var branchNames: [String]?

    init(
        repository: CodeRepository,
        account: AccountModel,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        accessCache: CodeHostWriteAccessCache? = nil
    ) {
        self.runner = CodeRepositorySettingsRunner(account: account, repository: repository, keychain: keychain, analytics: analytics,
                                                   providers: providers, accessCache: accessCache)
        var state = CodeRepositorySettingsUiState(repository: repository, account: account)
        if runner.isKnownReadOnly { state.accessOverride = .readOnlyToken }
        self.uiState = state
    }

    func load() async {
        guard !hasStartedLoading else { return }
        hasStartedLoading = true
        await reload()
    }

    func reload() async {
        guard !uiState.isLoading else { return }
        guard let manager = runner.manager() else {
            uiState.loadError = CodeBrowsingCopy.noCredentials
            uiState.hasLoaded = true
            return
        }
        uiState.isLoading = true
        do {
            let settings = try await manager.repositorySettings(of: runner.repository)
            uiState.settings = settings
            uiState.loadError = nil
            if uiState.policyBranch == nil { uiState.policyBranch = settings.defaultBranch }
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[RepositorySettings] Load failed: \(codeHostError.category, privacy: .public)")
            uiState.loadError = codeHostError.message(host: uiState.host)
        }
        uiState.isLoading = false
        uiState.hasLoaded = true
        if uiState.host == .azureDevOps, uiState.settings != nil {
            await loadPolicies()
        }
    }

    func change(_ change: CodeRepositorySettingChange) async {
        guard var settings = uiState.settings, !uiState.isLocked, !uiState.isDenied(change),
              !uiState.isArchived || change == .archived(false) else { return }
        if case .gitHubMerge(let merge) = change, !merge.hasAnyMethod { return }
        let key = change.rowKey
        guard !uiState.isSaving(key) else { return }
        let previous = settings.reverting(change)
        settings.apply(change)
        uiState.settings = settings
        uiState.savingRows.insert(key)
        uiState.failedRows.remove(key)

        let outcome = await runner.perform(.change(change), screen: .codeRepositorySettings) { manager, repository in
            try await manager.apply(change, to: repository)
        }
        uiState.savingRows.remove(key)
        switch outcome {
        case .succeeded:
            toastMessage = ToastMessage(CodeRepositorySettingsCopy.saved(uiState.host))
        case .needsWriteAccess:
            uiState.settings?.apply(previous)
            uiState.accessOverride = .readOnlyToken
        case .notAdmin:
            uiState.settings?.apply(previous)
            uiState.accessOverride = .notAdmin
        case .failed(let message):
            uiState.settings?.apply(previous)
            uiState.failedRows.insert(key)
            uiState.failedChange = .change(change)
            uiState.errorMessage = message
        }
    }

    func save(_ change: CodeRepositorySettingChange) async -> CodeRepositorySettingsSaveResult {
        guard uiState.settings != nil else { return .blocked }
        // Unarchive is the one write an archived repository takes.
        let isUnarchive = change == .archived(false)
        guard !uiState.isLocked, !uiState.isDenied(change), !uiState.isArchived || isUnarchive else { return .blocked }
        if case .gitHubMerge(let merge) = change, !merge.hasAnyMethod {
            return .failed(CodeRepositorySettingsCopy.atLeastOneMethod)
        }
        let key = change.rowKey
        uiState.savingRows.insert(key)
        defer { uiState.savingRows.remove(key) }
        let outcome = await runner.perform(.change(change), screen: .codeRepositorySettingsSheet) { manager, repository in
            try await manager.apply(change, to: repository)
        }
        switch outcome {
        case .succeeded:
            uiState.settings?.apply(change)
            uiState.failedRows.remove(key)
            if case .name(let name) = change {
                runner.repositoryRenamed(to: name)
                uiState.repository = runner.repository
            }
            if case .defaultBranch(let branch) = change, uiState.host == .azureDevOps {
                await selectPolicyBranch(branch)
            }
            toastMessage = ToastMessage(CodeRepositorySettingsCopy.saved(uiState.host))
            return .saved
        case .needsWriteAccess:
            uiState.accessOverride = .readOnlyToken
            return .blocked
        case .notAdmin:
            uiState.accessOverride = .notAdmin
            return .blocked
        case .failed(let message):
            return .failed(message)
        }
    }

    func toggleArchive() async {
        guard let settings = uiState.settings else { return }
        let change = CodeRepositorySettingChange.archived(!settings.isArchived)
        if case .failed(let message) = await save(change) {
            uiState.failedChange = .change(change)
            uiState.errorMessage = message
        }
    }

    func retry() async {
        guard let failed = uiState.failedChange else { return }
        uiState.failedChange = nil
        uiState.errorMessage = nil
        switch failed {
        case .change(let change):
            await self.change(change)
        case .policies(let policies, let key):
            await changePolicies(policies, key: key)
        }
    }

    func dismissError() {
        uiState.errorMessage = nil
        uiState.failedChange = nil
    }

    func updateToken() {
        uiState.tokenFlow.updateToken()
    }

    /// The wizard closed: read again with the new token.
    func tokenUpdateDidFinish() {
        uiState.tokenFlow.tokenUpdateDidFinish()
        runner.tokenChanged()
        uiState.accessOverride = nil
        Task { await reload() }
    }

    func loadBranches() async -> [String] {
        if let branchNames { return branchNames }
        guard let browser = runner.browser() else { return [] }
        do {
            let names = try await browser.branches(in: runner.repository).map(\.name)
            branchNames = names
            uiState.branches = names
            return names
        } catch {
            Log.print.notice("[RepositorySettings] Branches unread: \(CodeHostError.from(error).category, privacy: .public)")
            return []
        }
    }

    func branchRulesDidChange(_ rules: CodeBranchRules?, branch: String) {
        guard var settings = uiState.settings else { return }
        switch settings.host {
        case .github:
            if branch == settings.defaultBranch, var github = settings.github {
                if case .github(let protection)? = rules {
                    github.defaultBranchProtection = protection
                } else {
                    github.defaultBranchProtection = nil
                }
                settings.github = github
            }
        case .gitlab:
            settings.gitlab?.protectedBranches.removeAll { $0.name == branch }
            if case .gitlab(let protected)? = rules {
                settings.gitlab?.protectedBranches.append(protected)
            }
        case .azureDevOps:
            if case .azure(let policies)? = rules, branch == uiState.policyBranch {
                uiState.azurePolicies = policies
            }
        }
        uiState.settings = settings
        toastMessage = ToastMessage(CodeRepositorySettingsCopy.saved(uiState.host))
    }

    func accessDidChange(_ access: CodeRepositorySettingsAccess) {
        uiState.accessOverride = access
    }

    // MARK: - Azure DevOps branch policies

    func selectPolicyBranch(_ branch: String) async {
        guard branch != uiState.policyBranch || uiState.azurePolicies == nil else { return }
        uiState.policyBranch = branch
        uiState.azurePolicies = nil
        await loadPolicies()
    }

    func changePolicies(_ policies: AzureBranchPolicies, key: String) async {
        guard let previous = uiState.azurePolicies, previous.branch == policies.branch,
              !uiState.isEditingLocked, !uiState.deniedPermissions.contains(.editPolicies), !uiState.isSaving(key) else { return }
        if policies.limitMergeTypes, !policies.hasAnyMergeType { return }
        uiState.azurePolicies = policies
        uiState.savingRows.insert(key)
        uiState.failedRows.remove(key)

        let outcome = await runner.perform(.saveBranchRules, screen: .codeRepositorySettings) { manager, repository in
            try await manager.saveBranchRules(.azure(policies), in: repository)
        }
        uiState.savingRows.remove(key)
        switch outcome {
        case .succeeded(let rules):
            if case .azure(let saved) = rules, saved.branch == uiState.policyBranch { uiState.azurePolicies = saved }
            toastMessage = ToastMessage(CodeRepositorySettingsCopy.saved(uiState.host))
        case .needsWriteAccess:
            uiState.azurePolicies = previous
            uiState.accessOverride = .readOnlyToken
        case .notAdmin:
            uiState.azurePolicies = previous
            uiState.accessOverride = .notAdmin
        case .failed(let message):
            uiState.azurePolicies = previous
            uiState.failedRows.insert(key)
            uiState.failedChange = .policies(policies, key: key)
            uiState.errorMessage = message
        }
    }

    func savePolicies(_ policies: AzureBranchPolicies) async -> CodeRepositorySettingsSaveResult {
        guard !uiState.isEditingLocked, !uiState.deniedPermissions.contains(.editPolicies) else { return .blocked }
        if policies.limitMergeTypes, !policies.hasAnyMergeType {
            return .failed(CodeRepositorySettingsCopy.atLeastOneMergeType)
        }
        let key = CodeRepositorySettingsRowKey.azureMergeTypes
        uiState.savingRows.insert(key)
        defer { uiState.savingRows.remove(key) }
        let outcome = await runner.perform(.saveBranchRules, screen: .codeRepositorySettingsSheet) { manager, repository in
            try await manager.saveBranchRules(.azure(policies), in: repository)
        }
        switch outcome {
        case .succeeded(let rules):
            if case .azure(let saved) = rules, saved.branch == uiState.policyBranch { uiState.azurePolicies = saved }
            toastMessage = ToastMessage(CodeRepositorySettingsCopy.saved(uiState.host))
            return .saved
        case .needsWriteAccess:
            uiState.accessOverride = .readOnlyToken
            return .blocked
        case .notAdmin:
            uiState.accessOverride = .notAdmin
            return .blocked
        case .failed(let message):
            return .failed(message)
        }
    }

    private func loadPolicies() async {
        guard let branch = uiState.policyBranch ?? uiState.settings?.defaultBranch, let manager = runner.manager() else { return }
        uiState.isLoadingPolicies = true
        defer { uiState.isLoadingPolicies = false }
        do {
            let rules = try await manager.branchRules(for: branch, in: runner.repository)
            guard branch == (uiState.policyBranch ?? uiState.settings?.defaultBranch) else { return }
            if case .azure(let policies)? = rules {
                uiState.azurePolicies = policies
            } else {
                uiState.azurePolicies = AzureBranchPolicies(branch: branch)
            }
            uiState.policiesError = nil
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[RepositorySettings] Policies unread: \(codeHostError.category, privacy: .public)")
            uiState.policiesError = codeHostError.message(host: uiState.host)
        }
        if branchNames == nil { _ = await loadBranches() }
    }
}

/// Row keys of rows that aren't a `CodeRepositorySettingChange`.
enum CodeRepositorySettingsRowKey {
    static let azureMinimumReviewers = "azure.minimum_reviewers"
    static let azureReviewerCount = "azure.reviewer_count"
    static let azureCreatorVote = "azure.creator_vote"
    static let azureResetOnPush = "azure.reset_on_push"
    static let azureWorkItems = "azure.work_items"
    static let azureComments = "azure.comments"
    static let azureMergeTypes = "azure.merge_types"

    static func azureBuild(_ id: Int) -> String { "azure.build.\(id)" }
}
