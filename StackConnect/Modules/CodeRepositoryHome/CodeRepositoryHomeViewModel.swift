import Combine
import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol CodeRepositoryHomeViewModelProtocol: ObservableObject {
    var uiState: CodeRepositoryHomeUiState { get }
    /// The branch shown, shared with the Branches screen the branch row
    /// pushes (picking one there reloads the run and the commits here).
    var branchSelection: CodeBranchSelection { get }
    /// First appearance only: the cached summary first, then the host.
    func load() async
    /// Pull to refresh: everything again, tracked.
    func refresh() async
    /// CI write actions (flag `codeHostCIWrites`): the latest run's
    /// "Restart Failed".
    var ciActions: CodeCIActionCenter { get }
    /// "Restart Failed" on the latest run card: its confirmation (or the
    /// read-only sheet).
    func requestRestartFailed()
}

// MARK: - Menu

/// The repository home's menu rows (Main board), in order.
enum CodeRepositoryMenuItem: Hashable, CaseIterable {
    case commits
    case branches
    case pullRequests
    /// The CI runs ("Runs (Actions)" / "Pipelines").
    case runs
    /// Opens the host's tags page (no tags screen in the app).
    case tags
}

// MARK: - UiState

struct CodeRepositoryHomeUiState {
    let repository: CodeRepository
    let account: AccountModel
    /// Without `refs/heads/`; the default branch until another is picked,
    /// `nil` for an empty repository.
    var branch: String?

    var latestRun: CodePipelineRun?
    var isLoadingRun = false
    var hasLoadedRun = false
    /// Why the selected branch's latest run couldn't be read.
    var runError: String?

    /// The newest `CodeRepositoryHomeViewModel.recentCommitCount` commits of
    /// the selected branch.
    var recentCommits: [CodeCommit] = []
    /// The CI of `recentCommits`, by SHA; `nil` until looked up (or when the
    /// lookup failed: no marks then).
    var commitStatuses: [String: CodePipelineStatus]?
    var isLoadingCommits = false
    var hasLoadedCommits = false
    var commitsError: String?

    /// Open pull / merge requests; `nil` while unknown.
    var pullRequestCount: CodePullRequestCount?
    /// Runs running or queued, every branch (the Runs row's value); `nil`
    /// while unknown or when the lookup failed.
    var runningCount: Int?

    var isLoading = false
    var hasLoaded = false

    init(repository: CodeRepository, account: AccountModel) {
        self.repository = repository
        self.account = account
        self.branch = repository.defaultBranch
    }

    /// The menu rows: Tags only when the repository has a web page.
    var menuItems: [CodeRepositoryMenuItem] {
        CodeRepositoryMenuItem.allCases.filter { item in
            item != .tags || repository.tagsWebURL != nil
        }
    }

    /// The latest run failed: "Restart Failed" next to "View Run" (with
    /// `codeHostCIWrites`).
    var canRestartLatestRun: Bool {
        guard let run = latestRun else { return false }
        return run.state == .completed && run.conclusion == .failed
    }

    func ci(of commit: CodeCommit) -> CodeCommitCIState {
        guard let statuses = commitStatuses else { return .unknown }
        return statuses[commit.sha].map(CodeCommitCIState.status) ?? .none
    }
}

// MARK: - Implementation

/// A code host repository's home (plan `code-navigation.md`, phase 2, Main
/// board), shown in place of the repository detail while `codeBrowsing` is
/// ON: the selected branch (default first), its latest CI run, the menu
/// (Commits, Branches, Pull Requests, Tags) and its recent commits.
///
/// Offline-first like the list it's opened from: the account's repository
/// cache (`CodeRepositoryListCache`) gives the default branch's latest run and
/// the open pull request count at once; the host then answers. Each part
/// loads on its own, so a token without CI access still lists commits.
@MainActor
final class CodeRepositoryHomeViewModel: CodeRepositoryHomeViewModelProtocol {

    /// Recent commits shown on the home ("See All" opens Commits).
    nonisolated static let recentCommitCount = 3

    @Published private(set) var uiState: CodeRepositoryHomeUiState
    let branchSelection: CodeBranchSelection
    let ciActions: CodeCIActionCenter

    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking
    private var provider: (any CodeHostProviding)?
    private var browser: (any CodeHostBrowsing)?
    /// The reload after a branch was picked (tests await it).
    private(set) var branchTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    init(
        repository: CodeRepository,
        account: AccountModel,
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        featureFlags: FeatureFlags = .shared,
        accessCache: CodeHostWriteAccessCache? = nil
    ) {
        let state = CodeRepositoryHomeUiState(repository: repository, account: account)
        self.uiState = state
        self.branchSelection = CodeBranchSelection(branch: state.branch)
        self.storage = storage ?? SwiftDataStorable.shared
        self.keychain = keychain
        self.analytics = analytics
        let providers = providers ?? BackendEnvironment.codeHostProviders
        self.providers = providers
        let runner = CodeCIActionRunner(account: account, repository: repository, featureFlags: featureFlags, keychain: keychain,
                                        analytics: analytics, providers: providers, accessCache: accessCache)
        self.ciActions = CodeCIActionCenter(runner: runner, screen: .codeRepositoryHome)
        branchSelection.observe { [weak self] branch in
            self?.didSelectBranch(branch)
        }
        ciActions.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    func load() async {
        guard !uiState.hasLoaded, !uiState.isLoading else { return }
        await seedFromCache()
        async let access: Void = ciActions.loadWriteAccess()
        await performLoad()
        await access
    }

    // MARK: - Write actions

    func requestRestartFailed() {
        guard uiState.canRestartLatestRun, let run = uiState.latestRun else { return }
        let title = CodeCIActionsCopy.runTitle(run)
        let isAzure = uiState.repository.host == .azureDevOps
        let confirmation = CodeCIConfirmation(
            kind: .restartFailed,
            title: isAzure ? CodeCIActionsCopy.restartFailedStagesTitle : CodeCIActionsCopy.restartFailedTitle,
            message: isAzure ? CodeCIActionsCopy.failedStagesOfRunAgain(title) : CodeCIActionsCopy.failedJobsOfRunAgain(title),
            confirmTitle: isAzure ? CodeCIActionsCopy.restartFailedStagesButton : CodeCIActionsCopy.restartFailedJobsButton
        )
        ciActions.request(.restartFailed(run), confirmation: confirmation) { [weak self] _ in
            guard let self else { return }
            ciActions.showToast(CodeCIActionsCopy.restartingFailed(title))
            await loadBranchContent()
        }
    }

    func refresh() async {
        await performLoad()
        let failed = uiState.runError != nil || uiState.commitsError != nil
        analytics.track(.action(.refresh, on: .codeRepositoryHome, result: failed ? .failure : .success))
    }

    // MARK: - Loading

    /// The default branch's run and the pull request count the repository
    /// list already read, shown until the host answers.
    private func seedFromCache() async {
        let repository = uiState.repository
        let id = CodeRepositoryListCache.storageId(accountId: uiState.account.id)
        guard let cache = try? await storage.fetch(CodeRepositoryListCache.self, id: id),
              let summary = cache.summaries[repository.id] else { return }
        if uiState.branch == repository.defaultBranch, uiState.latestRun == nil, let run = summary.latestRun {
            uiState.latestRun = run
        }
        if uiState.pullRequestCount == nil, let count = summary.openPullRequestCount {
            uiState.pullRequestCount = CodePullRequestCount(count: count, isLowerBound: summary.openPullRequestCountIsLowerBound ?? false)
        }
    }

    private func performLoad() async {
        guard let provider = makeProvider() else {
            uiState.runError = CodeBrowsingCopy.noCredentials
            uiState.commitsError = CodeBrowsingCopy.noCredentials
            uiState.hasLoadedRun = true
            uiState.hasLoadedCommits = true
            uiState.hasLoaded = true
            return
        }
        uiState.isLoading = true
        defer {
            uiState.isLoading = false
            uiState.hasLoaded = true
        }
        let repository = uiState.repository
        async let count = Self.pullRequestCount(provider: provider, repository: repository)
        let browser = makeBrowser()
        async let running = Self.runningCount(browser: browser, repository: repository)
        await loadBranchContent()
        if let count = await count {
            uiState.pullRequestCount = count
        }
        if let running = await running {
            uiState.runningCount = running
        }
    }

    /// The selected branch's latest run and recent commits (with their CI),
    /// read side by side. Answers for a branch no longer selected are
    /// dropped.
    private func loadBranchContent() async {
        guard let provider = makeProvider() else { return }
        let repository = uiState.repository
        guard let branch = uiState.branch else {
            uiState.latestRun = nil
            uiState.recentCommits = []
            uiState.commitStatuses = [:]
            uiState.hasLoadedRun = true
            uiState.hasLoadedCommits = true
            return
        }
        uiState.isLoadingRun = true
        uiState.isLoadingCommits = true
        let browser = makeBrowser()

        async let run = Self.latestRun(provider: provider, repository: repository, branch: branch)
        async let commits = Self.recentCommits(browser: browser, repository: repository, branch: branch)
        let runResult = await run
        let commitsResult = await commits
        guard uiState.branch == branch, !Task.isCancelled else { return }

        uiState.isLoadingRun = false
        uiState.hasLoadedRun = true
        switch runResult {
        case .success(let latest):
            uiState.latestRun = latest
            uiState.runError = nil
        case .failure(let error):
            Log.print.error("[CodeRepositoryHome] Latest run failed: \(error.category, privacy: .public)")
            uiState.runError = error.message(host: repository.host)
        }

        uiState.isLoadingCommits = false
        uiState.hasLoadedCommits = true
        switch commitsResult {
        case .success(let page):
            uiState.recentCommits = page.commits
            uiState.commitStatuses = page.statuses
            uiState.commitsError = nil
        case .failure(let error):
            Log.print.error("[CodeRepositoryHome] Commits failed: \(error.category, privacy: .public)")
            uiState.commitsError = error.message(host: repository.host)
        }
    }

    /// The Branches screen picked `branch`: show it, then read it.
    private func didSelectBranch(_ branch: String) {
        guard branch != uiState.branch else { return }
        uiState.branch = branch
        uiState.latestRun = nil
        uiState.runError = nil
        uiState.hasLoadedRun = false
        uiState.recentCommits = []
        uiState.commitStatuses = nil
        uiState.commitsError = nil
        uiState.hasLoadedCommits = false
        branchTask?.cancel()
        branchTask = Task { [weak self] in
            await self?.loadBranchContent()
        }
    }

    private func makeProvider() -> (any CodeHostProviding)? {
        if let provider { return provider }
        provider = providers.makeProvider(for: uiState.account, keychain: keychain)
        return provider
    }

    private func makeBrowser() -> (any CodeHostBrowsing)? {
        if let browser { return browser }
        browser = providers.makeBrowser(for: uiState.account, keychain: keychain)
        return browser
    }

    // MARK: - Host calls (off the main actor)

    private nonisolated static func latestRun(provider: any CodeHostProviding, repository: CodeRepository,
                                              branch: String) async -> Result<CodePipelineRun?, CodeHostError> {
        do {
            return .success(try await provider.latestPipelineRun(in: repository, branch: branch))
        } catch {
            return .failure(CodeHostError.from(error))
        }
    }

    /// The newest commits of `branch` and, best effort, their CI (`nil`
    /// when that lookup failed: the rows then show no mark).
    private nonisolated static func recentCommits(
        browser: (any CodeHostBrowsing)?, repository: CodeRepository, branch: String
    ) async -> Result<(commits: [CodeCommit], statuses: [String: CodePipelineStatus]?), CodeHostError> {
        guard let browser else { return .failure(.invalidResponse) }
        do {
            let page = try await browser.commits(in: repository, branch: branch, cursor: nil)
            let commits = Array(page.items.prefix(recentCommitCount))
            guard !commits.isEmpty else { return .success((commits, [:])) }
            let statuses = try? await browser.commitStatuses(for: commits.map(\.sha), branch: branch, in: repository)
            return .success((commits, statuses))
        } catch {
            return .failure(CodeHostError.from(error))
        }
    }

    /// The live runs of every branch, one listing (best effort, silent).
    private nonisolated static func runningCount(browser: (any CodeHostBrowsing)?, repository: CodeRepository) async -> Int? {
        guard let browser else { return nil }
        do {
            let page = try await browser.pipelineRuns(in: repository, filter: CodeRunFilter(status: .inProgress), cursor: nil)
            return page.items.count
        } catch {
            Log.print.notice("[CodeRepositoryHome] Running count failed: \(CodeHostError.from(error).category, privacy: .public)")
            return nil
        }
    }

    private nonisolated static func pullRequestCount(provider: any CodeHostProviding, repository: CodeRepository) async -> CodePullRequestCount? {
        do {
            return try await provider.openPullRequestCount(in: repository)
        } catch {
            Log.print.notice("[CodeRepositoryHome] Pull request count failed: \(CodeHostError.from(error).category, privacy: .public)")
            return nil
        }
    }
}
