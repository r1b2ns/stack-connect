import Combine
import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol CodeRepositoryHomeViewModelProtocol: ObservableObject {
    var uiState: CodeRepositoryHomeUiState { get }
    /// The branch or tag shown, shared with the Branches and Tags screens
    /// the home pushes (picking one there reloads the run and the commits
    /// here).
    var refSelection: CodeRefSelection { get }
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
    /// Star / Watch / Fork / Project (flag `codeDiscovery`, plan
    /// `code-repositories-and-feed.md` phase 4).
    var repositoryActions: CodeRepositoryActionCenter { get }
    /// The toast after pinning or hiding from the toolbar.
    var toastMessage: ToastMessage? { get set }
    /// The toolbar's pin: StackConnect's own flag (the repository list's
    /// Pinned section), not the host's star of the action row.
    func toggleFavorite() async
    /// The "…" menu's Show / Hide: hides the repository from its list (or
    /// brings it back).
    func toggleArchive() async
    /// "Fork of owner/name" tapped: the parent (original) repository, to
    /// open in the app with the same account. Taken from the extras when
    /// the host described it, else read by its path; `nil` (with a toast)
    /// when it can't be read, e.g. a private parent the token can't see.
    func openParentRepository() async -> CodeRepository?
}

// MARK: - Menu

/// The repository home's menu rows (Main board), in the board's order:
/// Pull requests, Issues, Actions / Pipelines, Releases, Branches, Tags,
/// Contributors. Commits (and Code) live in the branch card above, scoped
/// to the selected ref.
enum CodeRepositoryMenuItem: Hashable, CaseIterable {
    case pullRequests
    /// Issues / Work items (flag `codeIssues`, plan
    /// `code-repositories-and-feed.md` phase 5).
    case issues
    /// The CI runs ("Runs (Actions)" / "Pipelines").
    case runs
    /// The releases (GitHub, GitLab; plan `code-repositories-and-feed.md`).
    case releases
    case branches
    /// The tags (pick one, or its commits).
    case tags
    /// The contributors (GitHub, GitLab).
    case contributors

    /// The host capability the row needs, `nil` when every host has it.
    var capability: CodeHostDiscoveryCapability? {
        switch self {
        case .issues:       return .issues
        case .releases:     return .releases
        case .contributors: return .contributors
        case .branches, .pullRequests, .runs, .tags: return nil
        }
    }

    /// Added by plan `code-repositories-and-feed.md`: the NEW badge.
    var isNew: Bool { capability != nil }
}

// MARK: - UiState

struct CodeRepositoryHomeUiState {
    let repository: CodeRepository
    let account: AccountModel
    /// The branch or tag shown: the default branch until another ref is
    /// picked (Branches, Tags), `nil` for an empty repository.
    var ref: CodeRef?

    var latestRun: CodePipelineRun?
    var isLoadingRun = false
    var hasLoadedRun = false
    /// Why the selected ref's latest run couldn't be read.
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

    // Extras (plan `code-repositories-and-feed.md`, phase 2), best effort:
    // a failure only hides what it would have shown.

    /// Stars, forks, license, website; `nil` until read (or unsupported).
    var extras: CodeRepositoryExtras?
    /// The account's provider can read a repository by its path
    /// (`CodeRepositoryLookup`): a fork's parent the extras only named can
    /// still be opened.
    var canLookUpRepositories = false
    /// The fork's parent is being read after a tap on "Fork of …".
    var isOpeningParent = false
    /// The latest release (the Releases row's value); `nil` while unknown
    /// or when there's none.
    var latestRelease: CodeRelease?
    /// The contributors read (the Contributors row's value); `nil` while
    /// unknown.
    var contributorCount: Int?
    /// `codeIssues` is ON: the Issues / Work items row shows.
    var showsIssues = false
    /// Open issues / work items (the Issues row's value: one page, "30+"
    /// when there are more); `nil` while unknown or when unreadable.
    var openIssueCount: CodePullRequestCount?
    /// The default branch's README; `nil` while loading, when there's none
    /// or when it couldn't be read (`hasLoadedReadme` tells).
    var readme: CodeReadme?
    var hasLoadedReadme = false

    var isLoading = false
    var hasLoaded = false

    /// The user's pin / hidden flags of the repository
    /// (`CodeRepositoryAnnotationStore`); `nil` until read or when it has none.
    var annotation: RecordAnnotation?

    /// Pinned to the top of the repository list (the toolbar's pin).
    var isPinned: Bool { annotation?.isFavorite ?? false }
    /// Hidden from the repository list (the "…" menu's Show / Hide).
    var isHidden: Bool { annotation?.isArchived ?? false }

    init(repository: CodeRepository, account: AccountModel) {
        self.repository = repository
        self.account = account
        self.ref = repository.defaultBranch.map(CodeRef.branch)
    }

    /// The selected branch's or tag's name.
    var refName: String? { ref?.name }

    /// The menu rows the host offers (Azure DevOps: no Releases, no
    /// Contributors), Issues only with `codeIssues`.
    var menuItems: [CodeRepositoryMenuItem] {
        CodeRepositoryMenuItem.allCases.filter { item in
            if item == .issues, !showsIssues { return false }
            return item.capability.map(repository.host.supports) ?? true
        }
    }

    /// The README section: while it loads, then only when there is one.
    var showsReadme: Bool {
        repository.host.supports(.readme) && (!hasLoadedReadme || readme != nil)
    }

    /// The path of the repository this one is a fork of ("owner/name").
    var parentPath: String? {
        extras?.forkedFrom.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// "Fork of …" opens the parent: the host described it, or it can be
    /// read by its path.
    var canOpenParent: Bool {
        guard parentPath != nil else { return false }
        return extras?.parent != nil || canLookUpRepositories
    }

    /// "v2.6.0", the Releases row's value.
    var latestReleaseTag: String? { latestRelease?.tagName }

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
/// ON: the selected branch or tag (the default branch first), its latest CI
/// run, the menu (Commits, Branches, Pull Requests, Runs, Tags) and its
/// recent commits.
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
    @Published var toastMessage: ToastMessage?
    let refSelection: CodeRefSelection
    let ciActions: CodeCIActionCenter
    let repositoryActions: CodeRepositoryActionCenter

    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking
    private let featureFlags: FeatureFlags
    private let notificationCenter: NotificationCenter
    private let annotationStore: CodeRepositoryAnnotationStore
    private var provider: (any CodeHostProviding)?
    private var browser: (any CodeHostBrowsing)?
    /// The reload after a branch or tag was picked (tests await it).
    private(set) var branchTask: Task<Void, Never>?
    /// The open issue count read again after a change (tests await it).
    private(set) var issueCountTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    init(
        repository: CodeRepository,
        account: AccountModel,
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        featureFlags: FeatureFlags = .shared,
        accessCache: CodeHostWriteAccessCache? = nil,
        discoveryAccessCache: CodeHostWriteAccessCache? = nil,
        projectStore: (any StackProjectStoring)? = nil,
        forkWaiter: CodeForkWaiter = CodeForkWaiter(),
        notificationCenter: NotificationCenter = .default,
        flagChanges: AnyPublisher<Void, Never>? = nil
    ) {
        var state = CodeRepositoryHomeUiState(repository: repository, account: account)
        state.showsIssues = featureFlags.allowsCodeIssues
        self.uiState = state
        self.featureFlags = featureFlags
        self.refSelection = CodeRefSelection(ref: state.ref)
        self.storage = storage ?? SwiftDataStorable.shared
        self.keychain = keychain
        self.analytics = analytics
        self.notificationCenter = notificationCenter
        self.annotationStore = CodeRepositoryAnnotationStore(storage: self.storage)
        let providers = providers ?? BackendEnvironment.codeHostProviders
        self.providers = providers
        let runner = CodeCIActionRunner(account: account, repository: repository, featureFlags: featureFlags, keychain: keychain,
                                        analytics: analytics, providers: providers, accessCache: accessCache)
        self.ciActions = CodeCIActionCenter(runner: runner, screen: .codeRepositoryHome)
        let discoveryRunner = CodeDiscoveryWriteRunner(account: account, repository: repository, keychain: keychain,
                                                       analytics: analytics, providers: providers, accessCache: discoveryAccessCache)
        self.repositoryActions = CodeRepositoryActionCenter(
            runner: discoveryRunner, featureFlags: featureFlags,
            projectStore: projectStore ?? StackProjectStore.store(for: self.storage, notificationCenter: notificationCenter),
            projectInventory: StackProjectInventoryLoader(storage: self.storage),
            notificationCenter: notificationCenter, analytics: analytics, forkWaiter: forkWaiter
        )
        refSelection.observe { [weak self] ref in
            self?.didSelect(ref)
        }
        ciActions.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        repositoryActions.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        // Remote Config changed `codeIssues`: the Issues row follows.
        (flagChanges ?? FeatureFlagsStore.shared.changes)
            .sink { [weak self] in self?.applyFeatureFlags() }
            .store(in: &cancellables)
        // An issue created, closed or reopened: the Issues row counts again.
        notificationCenter.publisher(for: .codeIssuesDidChange)
            .compactMap { $0.object as? String }
            .filter { $0 == repository.id }
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.uiState.showsIssues else { return }
                    self.issueCountTask = Task { await self.loadOpenIssueCount() }
                }
            }
            .store(in: &cancellables)
        // The list (or another screen) pinned or hid repositories of this
        // account: the toolbar follows.
        notificationCenter.publisher(for: .codeRepositoryAnnotationsDidChange)
            .compactMap { $0.object as? String }
            .filter { $0 == account.id }
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    Task { await self.loadAnnotation() }
                }
            }
            .store(in: &cancellables)
        // A pull request merged from its detail: one less open.
        notificationCenter.publisher(for: .codePullRequestMerged)
            .compactMap(CodePullRequestMergedEvent.init)
            .receive(on: RunLoop.main)
            .sink { [weak self] event in
                MainActor.assumeIsolated { self?.didMerge(event) }
            }
            .store(in: &cancellables)
    }

    /// `codeIssues` turned on or off: the row (and its count) follows.
    func applyFeatureFlags() {
        let shows = featureFlags.allowsCodeIssues
        guard shows != uiState.showsIssues else { return }
        uiState.showsIssues = shows
        if shows, uiState.hasLoaded {
            issueCountTask = Task { await loadOpenIssueCount() }
        }
    }

    /// `event`'s pull request, if it's this repository's, no longer counts
    /// as open (a lower bound like "100+" stays as it is).
    func didMerge(_ event: CodePullRequestMergedEvent) {
        guard event.accountId == uiState.account.id, event.repositoryId == uiState.repository.id,
              let count = uiState.pullRequestCount, !count.isLowerBound, count.count > 0 else { return }
        uiState.pullRequestCount = CodePullRequestCount(count: count.count - 1, isLowerBound: false)
    }

    func load() async {
        guard !uiState.hasLoaded, !uiState.isLoading else { return }
        await seedFromCache()
        await loadAnnotation()
        async let access: Void = ciActions.loadWriteAccess()
        async let projects: Void = repositoryActions.load()
        await performLoad()
        await access
        await projects
    }

    // MARK: - Pin / Hide

    /// Re-reads the repository's pin / hidden flags (kept when the read fails).
    func loadAnnotation() async {
        do {
            uiState.annotation = try await annotationStore.annotations(accountId: uiState.account.id)[uiState.repository.id]
        } catch {
            Log.print.error("[CodeRepositoryHome] Reading the annotation failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func toggleFavorite() async {
        analytics.track(.buttonTap(.favorite, on: .codeRepositoryHome))
        let value = !uiState.isPinned
        let parameters = [AnalyticsParameterKey.enabled: AnalyticsValue.bool(value)]
        do {
            guard await accountExists() else { return }
            uiState.annotation = try await annotationStore.setFavorite(value, repository: uiState.repository, accountId: uiState.account.id)
            toastMessage = ToastMessage(StackPinAction.toast(isPinned: value),
                                        icon: StackPinAction.toastSystemImage(isPinned: value))
            notificationCenter.post(name: .codeRepositoryAnnotationsDidChange, object: uiState.account.id)
            analytics.track(.action(.toggleFavorite, on: .codeRepositoryHome, result: .success, parameters: parameters))
        } catch {
            Log.print.error("[CodeRepositoryHome] Pin failed: \(error.localizedDescription, privacy: .public)")
            analytics.track(.action(.toggleFavorite, on: .codeRepositoryHome, result: .failure, parameters: parameters))
        }
    }

    func toggleArchive() async {
        analytics.track(.buttonTap(uiState.isHidden ? .unarchive : .archive, on: .codeRepositoryHome))
        let value = !uiState.isHidden
        let parameters = [AnalyticsParameterKey.enabled: AnalyticsValue.bool(value)]
        do {
            guard await accountExists() else { return }
            uiState.annotation = try await annotationStore.setArchived(value, repository: uiState.repository, accountId: uiState.account.id)
            toastMessage = ToastMessage(StackHideAction.repositoryToast(isHidden: value),
                                        icon: StackHideAction.toastSystemImage(isHidden: value))
            notificationCenter.post(name: .codeRepositoryAnnotationsDidChange, object: uiState.account.id)
            analytics.track(.action(.toggleArchive, on: .codeRepositoryHome, result: .success, parameters: parameters))
        } catch {
            Log.print.error("[CodeRepositoryHome] Hide failed: \(error.localizedDescription, privacy: .public)")
            analytics.track(.action(.toggleArchive, on: .codeRepositoryHome, result: .failure, parameters: parameters))
        }
    }

    /// `false` once the account was removed: no flag is written for it, so
    /// `AccountCascadeDeleter` leaves no orphan annotation behind (like the
    /// repository list).
    private func accountExists() async -> Bool {
        guard (try? await storage.fetch(AccountModel.self, id: uiState.account.id)) != nil else {
            Log.print.notice("[CodeRepositoryHome] Flag not saved: the account is gone")
            return false
        }
        return true
    }

    // MARK: - Fork parent

    func openParentRepository() async -> CodeRepository? {
        guard let path = uiState.parentPath, !uiState.isOpeningParent else { return nil }
        if let parent = uiState.extras?.parent {
            return parent
        }
        guard let lookup = capability((any CodeRepositoryLookup).self) else {
            Log.print.notice("[CodeRepositoryHome] Fork parent not opened: no repository lookup")
            toastMessage = ToastMessage(CodeDiscoveryCopy.parentUnavailable(path), icon: "exclamationmark.triangle.fill")
            return nil
        }
        uiState.isOpeningParent = true
        defer { uiState.isOpeningParent = false }
        switch await Self.lookUp(path, lookup: lookup) {
        case .success(let parent):
            return parent
        case .failure(let error):
            Log.print.error("[CodeRepositoryHome] Fork parent lookup failed: \(error.category, privacy: .public)")
            let message: String
            switch error {
            case .notFound, .missingScope: message = CodeDiscoveryCopy.parentUnavailable(path)
            default:                       message = error.message(host: uiState.repository.host)
            }
            toastMessage = ToastMessage(message, icon: "exclamationmark.triangle.fill")
            return nil
        }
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
        if uiState.ref == repository.defaultBranch.map(CodeRef.branch), uiState.latestRun == nil, let run = summary.latestRun {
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
        async let extras: Void = loadExtras()
        await loadBranchContent()
        if let count = await count {
            uiState.pullRequestCount = count
        }
        if let running = await running {
            uiState.runningCount = running
        }
        await extras
    }

    /// The header stats, the latest release, the contributor count and the
    /// README, side by side, each only where the host has it.
    private func loadExtras() async {
        let repository = uiState.repository
        let host = repository.host
        let insights = host.supports(.repositoryExtras) ? capability((any CodeRepositoryInsightsReading).self) : nil
        let releases = host.supports(.releases) ? capability((any CodeReleaseReading).self) : nil
        let contributors = host.supports(.contributors) ? capability((any CodeContributorReading).self) : nil
        let readmes = host.supports(.readme) ? capability((any CodeReadmeReading).self) : nil

        async let extras = Self.extras(insights, repository: repository)
        async let latest = Self.latestRelease(releases, repository: repository)
        async let people = Self.contributorCount(contributors, repository: repository)
        async let readme = Self.readme(readmes, repository: repository)
        async let issues: Void = loadOpenIssueCount()

        if let extras = await extras {
            if extras.parent == nil, extras.forkedFrom != nil {
                uiState.canLookUpRepositories = capability((any CodeRepositoryLookup).self) != nil
            }
            uiState.extras = extras
            await repositoryActions.apply(extras)
        }
        if let latest = await latest { uiState.latestRelease = latest }
        if let people = await people { uiState.contributorCount = people }
        // A failed read keeps what an earlier load showed.
        if case .success(let found) = await readme {
            uiState.readme = found
        }
        uiState.hasLoadedReadme = true
        await issues
    }

    /// The Issues row's value: the open chip's first page (best effort,
    /// silent), only with `codeIssues`.
    func loadOpenIssueCount() async {
        guard uiState.showsIssues, uiState.repository.host.supports(.issues),
              let reader = capability((any CodeIssueReading).self) else { return }
        if let count = await Self.openIssueCount(reader, repository: uiState.repository) {
            uiState.openIssueCount = count
        }
    }

    /// The selected ref's latest run and recent commits (with their CI),
    /// read side by side. Answers for a ref no longer selected are dropped.
    private func loadBranchContent() async {
        guard let provider = makeProvider() else { return }
        let repository = uiState.repository
        guard let ref = uiState.ref else {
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

        async let run = Self.latestRun(provider: provider, repository: repository, ref: ref)
        async let commits = Self.recentCommits(browser: browser, repository: repository, ref: ref)
        let runResult = await run
        let commitsResult = await commits
        guard uiState.ref == ref, !Task.isCancelled else { return }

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

    /// Branches or Tags picked `ref`: show it, then read it.
    private func didSelect(_ ref: CodeRef) {
        guard ref != uiState.ref else { return }
        uiState.ref = ref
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

    /// The account's provider as `type`, `nil` when it doesn't offer it.
    private func capability<Capability>(_ type: Capability.Type) -> Capability? {
        providers.makeCapability(type, for: uiState.account, keychain: keychain)
    }

    // MARK: - Host calls (off the main actor)

    private nonisolated static func lookUp(_ path: String, lookup: any CodeRepositoryLookup) async -> Result<CodeRepository, CodeHostError> {
        do {
            return .success(try await lookup.repository(path: path))
        } catch {
            return .failure(CodeHostError.from(error))
        }
    }

    private nonisolated static func latestRun(provider: any CodeHostProviding, repository: CodeRepository,
                                              ref: CodeRef) async -> Result<CodePipelineRun?, CodeHostError> {
        do {
            return .success(try await provider.latestPipelineRun(in: repository, ref: ref))
        } catch {
            return .failure(CodeHostError.from(error))
        }
    }

    /// The newest commits of `ref` and, best effort, their CI (`nil` when
    /// that lookup failed: the rows then show no mark).
    private nonisolated static func recentCommits(
        browser: (any CodeHostBrowsing)?, repository: CodeRepository, ref: CodeRef
    ) async -> Result<(commits: [CodeCommit], statuses: [String: CodePipelineStatus]?), CodeHostError> {
        guard let browser else { return .failure(.invalidResponse) }
        do {
            let page = try await browser.commits(in: repository, ref: ref, cursor: nil)
            let commits = Array(page.items.prefix(recentCommitCount))
            guard !commits.isEmpty else { return .success((commits, [:])) }
            let statuses = try? await browser.commitStatuses(for: commits.map(\.sha), ref: ref, in: repository)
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

    private nonisolated static func extras(_ reader: (any CodeRepositoryInsightsReading)?,
                                           repository: CodeRepository) async -> CodeRepositoryExtras? {
        guard let reader else { return nil }
        do {
            return try await reader.repositoryExtras(of: repository)
        } catch {
            Log.print.notice("[CodeRepositoryHome] Extras failed: \(CodeHostError.from(error).category, privacy: .public)")
            return nil
        }
    }

    /// The release marked latest on the first page, else the newest.
    private nonisolated static func latestRelease(_ reader: (any CodeReleaseReading)?,
                                                  repository: CodeRepository) async -> CodeRelease? {
        guard let reader else { return nil }
        do {
            let page = try await reader.releases(in: repository, cursor: nil)
            return page.items.first(where: \.isLatest) ?? page.items.first
        } catch {
            Log.print.notice("[CodeRepositoryHome] Releases failed: \(CodeHostError.from(error).category, privacy: .public)")
            return nil
        }
    }

    private nonisolated static func openIssueCount(_ reader: any CodeIssueReading,
                                                   repository: CodeRepository) async -> CodePullRequestCount? {
        do {
            let page = try await reader.issues(in: repository, filter: .open, viewer: nil, cursor: nil)
            return CodePullRequestCount(count: page.items.count, isLowerBound: page.nextCursor != nil)
        } catch {
            Log.print.notice("[CodeRepositoryHome] Issue count failed: \(CodeHostError.from(error).category, privacy: .public)")
            return nil
        }
    }

    private nonisolated static func contributorCount(_ reader: (any CodeContributorReading)?,
                                                     repository: CodeRepository) async -> Int? {
        guard let reader else { return nil }
        do {
            return try await reader.contributors(in: repository).count
        } catch {
            Log.print.notice("[CodeRepositoryHome] Contributors failed: \(CodeHostError.from(error).category, privacy: .public)")
            return nil
        }
    }

    /// `.success(nil)`: no README (or no reader).
    private nonisolated static func readme(_ reader: (any CodeReadmeReading)?,
                                           repository: CodeRepository) async -> Result<CodeReadme?, CodeHostError> {
        guard let reader else { return .success(nil) }
        do {
            return .success(try await reader.readme(of: repository, ref: nil))
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.notice("[CodeRepositoryHome] README failed: \(codeHostError.category, privacy: .public)")
            return .failure(codeHostError)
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
