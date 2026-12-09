import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol CodeBranchesViewModelProtocol: ObservableObject {
    var uiState: CodeBranchesUiState { get set }
    /// First appearance only.
    func load() async
    /// Pull to refresh, tracked.
    func refresh() async
    /// A segment was picked (tracked).
    func setFilter(_ filter: CodeBranchFilter)
    /// A branch was tapped: it becomes the repository home's branch.
    func select(_ branch: CodeBranch)
}

// MARK: - Filter

/// The Branches segments (Branches board).
enum CodeBranchFilter: String, CaseIterable, Hashable {
    /// The tip commit is the account's own (`CodeBranch.isAuthored(by:)`).
    case yours
    /// A tip commit in the last `CodeBranchesViewModel.activeWindow`.
    case active
    case all
}

// MARK: - UiState

struct CodeBranchesUiState {
    let repository: CodeRepository
    let account: AccountModel
    /// The repository home's branch (checked in the list); `nil` while the
    /// home shows a tag (no branch is checked).
    var selectedBranch: String?
    /// Every branch, the default one first (`CodeBranch.sorted`).
    var branches: [CodeBranch] = []
    /// The CI of the branch tips looked up, by branch name (best effort,
    /// capped): branches left out show no dot.
    var statuses: [String: CodePipelineStatus] = [:]
    /// Branch names whose tip's CI was looked up (no run ⇒ a grey dot).
    var checkedBranches: Set<String> = []
    /// Who the token belongs to, for Yours; `nil` when unknown.
    var user: CodeHostUser?
    var filter: CodeBranchFilter = .yours
    var query = ""
    /// Tip commits since this date are Active.
    var activeSince: Date
    var isLoading = false
    var hasLoaded = false
    var error: String?

    init(repository: CodeRepository, account: AccountModel, selectedBranch: String?, activeSince: Date) {
        self.repository = repository
        self.account = account
        self.selectedBranch = selectedBranch
        self.activeSince = activeSince
    }

    /// What the list shows: while searching, every branch whose name (or
    /// tip author) matches, whatever the segment; else the segment's. The
    /// default branch is in every segment (the way back).
    var visibleBranches: [CodeBranch] {
        if StackSearch.isActive(query) {
            return StackSearch.filter(branches, query: query) { [$0.name, $0.lastCommitAuthor] }
        }
        return branches.filter { includes($0, in: filter) }
    }

    func includes(_ branch: CodeBranch, in filter: CodeBranchFilter) -> Bool {
        if branch.isDefault { return true }
        switch filter {
        case .yours:  return user.map(branch.isAuthored(by:)) ?? false
        case .active: return (branch.lastCommitDate ?? .distantPast) >= activeSince
        case .all:    return true
        }
    }

    /// The CI of `branch`'s tip: `nil` when unknown (no dot).
    func ci(of branch: CodeBranch) -> CodeCommitCIState {
        if let status = statuses[branch.name] { return .status(status) }
        return checkedBranches.contains(branch.name) ? .none : .unknown
    }
}

// MARK: - Implementation

/// A repository's branches (plan `code-navigation.md`, phase 2, Branches
/// board): searchable, in three segments (Yours, Active, All), with the
/// default / protected badges, the tip's author and date, and a CI dot for
/// the first tips (`CodeHostBrowsingLimits.commitStatusLookups`). Picking a
/// branch sets the repository home's ref (`CodeRefSelection`). Loaded on
/// demand, in memory only.
@MainActor
final class CodeBranchesViewModel: CodeBranchesViewModelProtocol {

    /// How recent a tip commit makes a branch Active.
    static let activeWindow: TimeInterval = 14 * 24 * 3600

    @Published var uiState: CodeBranchesUiState

    private let selection: CodeRefSelection
    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking
    private let now: () -> Date
    /// The user picked a segment: no automatic fallback any more.
    private var userPickedFilter = false

    init(
        repository: CodeRepository,
        account: AccountModel,
        selection: CodeRefSelection,
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        now: @escaping () -> Date = Date.init
    ) {
        self.selection = selection
        self.storage = storage ?? SwiftDataStorable.shared
        self.keychain = keychain
        self.analytics = analytics
        self.providers = providers ?? BackendEnvironment.codeHostProviders
        self.now = now
        self.uiState = CodeBranchesUiState(repository: repository, account: account, selectedBranch: selection.branch,
                                           activeSince: now().addingTimeInterval(-Self.activeWindow))
    }

    func load() async {
        guard !uiState.hasLoaded, !uiState.isLoading else { return }
        await performLoad()
    }

    func refresh() async {
        await performLoad()
        analytics.track(.action(.refresh, on: .codeBranches, result: uiState.error == nil ? .success : .failure))
    }

    func setFilter(_ filter: CodeBranchFilter) {
        userPickedFilter = true
        guard filter != uiState.filter else { return }
        uiState.filter = filter
        analytics.track(.buttonTap(.branchFilter, on: .codeBranches,
                                   parameters: [AnalyticsParameterKey.kind: .string(filter.rawValue)]))
    }

    func select(_ branch: CodeBranch) {
        uiState.selectedBranch = branch.name
        selection.select(.branch(branch.name))
    }

    // MARK: - Loading

    private func performLoad() async {
        let repository = uiState.repository
        guard let browser = providers.makeBrowser(for: uiState.account, keychain: keychain) else {
            uiState.error = CodeBrowsingCopy.noCredentials
            uiState.hasLoaded = true
            return
        }
        uiState.isLoading = true
        defer {
            uiState.isLoading = false
            uiState.hasLoaded = true
        }
        uiState.activeSince = now().addingTimeInterval(-Self.activeWindow)
        if uiState.user == nil {
            uiState.user = await tokenUser()
        }

        let branches: [CodeBranch]
        do {
            branches = CodeBranch.sorted(try await browser.branches(in: repository))
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[CodeBranches] Branches failed: \(codeHostError.category, privacy: .public)")
            uiState.error = codeHostError.message(host: repository.host)
            return
        }
        uiState.branches = branches
        uiState.error = nil
        if !userPickedFilter {
            uiState.filter = Self.initialFilter(for: uiState)
        }
        await loadStatuses(browser: browser, branches: branches)
    }

    /// Yours, unless none of the branches is (or the user is unknown): then
    /// Active, else All. The default branch alone doesn't count.
    static func initialFilter(for state: CodeBranchesUiState) -> CodeBranchFilter {
        for filter in [CodeBranchFilter.yours, .active] where state.branches.contains(where: { !$0.isDefault && state.includes($0, in: filter) }) {
            return filter
        }
        return .all
    }

    /// The CI of the first tips, from one best-effort lookup; a failure
    /// leaves the dots out.
    private func loadStatuses(browser: any CodeHostBrowsing, branches: [CodeBranch]) async {
        let looked = branches.filter { $0.commitSHA != nil }.prefix(CodeHostBrowsingLimits.commitStatusLookups)
        let shas = looked.compactMap(\.commitSHA)
        guard !shas.isEmpty else { return }
        let repository = uiState.repository
        guard let byCommit = try? await browser.commitStatuses(for: shas, branch: nil, in: repository) else { return }
        var statuses: [String: CodePipelineStatus] = [:]
        for branch in looked {
            if let sha = branch.commitSHA, let status = byCommit[sha] {
                statuses[branch.name] = status
            }
        }
        uiState.statuses = statuses
        uiState.checkedBranches = Set(looked.map(\.name))
    }

    /// Stored by the sync (`CodeHostAccountSnapshot`), else asked to the
    /// host; `nil` when neither answers (Yours is then the default branch
    /// only).
    private func tokenUser() async -> CodeHostUser? {
        let id = CodeHostAccountSnapshot.storageId(accountId: uiState.account.id)
        if let stored = try? await storage.fetch(CodeHostAccountSnapshot.self, id: id), let user = stored.user {
            return user
        }
        guard let provider = providers.makeProvider(for: uiState.account, keychain: keychain) else { return nil }
        return try? await provider.currentUser()
    }
}
