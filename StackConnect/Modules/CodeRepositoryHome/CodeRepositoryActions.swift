import Combine
import Foundation
import StackProtocols

// The repository home's actions (plan `code-repositories-and-feed.md`,
// phase 4, flag `codeDiscovery`): Star, Watch, Fork and Project.
//
// - `CodeDiscoveryWriteRunner` performs one write (the read-only check, the
//   call, analytics, the 403 → read-only rule), like `CodeCIActionRunner`;
// - `CodeRepositoryActionCenter` is the home's state around it: the
//   optimistic star / watch (rolled back on failure), the fork sheet
//   (`CodeForkViewModel`), the Add to Project sheet, the shared "This token
//   only reads" flow (`CodeReadOnlyTokenFlow`), the error alert.

extension Notification.Name {
    /// A repository was starred / unstarred, watched / unwatched or forked
    /// from its home: the account's repository list reads its Starred and
    /// Watching lists again. `object` is the account id.
    static let codeRepositoryDiscoveryDidChange = Notification.Name("CodeRepositoryDiscoveryDidChange")
}

// MARK: - Runner

/// One discovery write.
enum CodeDiscoveryWrite: Sendable {
    case star(Bool)
    case watch(Bool)
    case fork(defaultBranchOnly: Bool?)

    var analyticsAction: AnalyticsAction {
        switch self {
        case .star:  return .starRepository
        case .watch: return .watchRepository
        case .fork:  return .forkRepository
        }
    }

    var analyticsParameters: [String: AnalyticsValue] {
        switch self {
        case .star(let on), .watch(let on):
            return [AnalyticsParameterKey.enabled: .bool(on)]
        case .fork(let defaultBranchOnly):
            return defaultBranchOnly.map { [AnalyticsParameterKey.defaultBranchOnly: .bool($0)] } ?? [:]
        }
    }
}

/// How a discovery write ended.
enum CodeDiscoveryWriteOutcome<Value: Sendable>: Sendable {
    case succeeded(Value)
    /// The token only reads: the "This token only reads" sheet.
    case needsWriteAccess
    case failed(CodeHostError)
}

/// Performs star, watch and fork for one account and repository: refuses at
/// once when the token is known to only read (`CodeHostWriteAccessCache
/// .discovery`), sends the call, learns read-only from a 403, tracks the
/// write (`kind`, result, error category).
@MainActor
final class CodeDiscoveryWriteRunner {

    let account: AccountModel
    let repository: CodeRepository

    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking
    private let accessCache: CodeHostWriteAccessCache
    private var cachedWriter: (any CodeRepositoryDiscoveryWriting)?

    init(
        account: AccountModel,
        repository: CodeRepository,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        accessCache: CodeHostWriteAccessCache? = nil
    ) {
        self.account = account
        self.repository = repository
        self.keychain = keychain
        self.analytics = analytics
        self.providers = providers ?? BackendEnvironment.codeHostProviders
        self.accessCache = accessCache ?? .discovery
    }

    var host: CodeHostKind { repository.host }

    /// Without a call: a write already answered 403 this session.
    var isKnownReadOnly: Bool {
        accessCache.access(accountId: account.id, repositoryId: repository.id) == .readOnly
    }

    /// The account's writer; `nil` when its credentials are gone.
    func writer() -> (any CodeRepositoryDiscoveryWriting)? {
        if let cachedWriter { return cachedWriter }
        cachedWriter = providers.makeCapability((any CodeRepositoryDiscoveryWriting).self, for: account, keychain: keychain)
        return cachedWriter
    }

    /// The token was replaced: forget the read-only mark and the writer.
    func tokenChanged() {
        accessCache.remove(accountId: account.id)
        cachedWriter = nil
    }

    /// Runs `body` with the writer as `write`, on `screen`.
    func perform<Value: Sendable>(
        _ write: CodeDiscoveryWrite,
        screen: AnalyticsScreen,
        _ body: @Sendable (any CodeRepositoryDiscoveryWriting) async throws -> Value
    ) async -> CodeDiscoveryWriteOutcome<Value> {
        var parameters = write.analyticsParameters
        parameters[AnalyticsParameterKey.kind] = .string(host.providerType.rawValue)
        if isKnownReadOnly {
            track(write, screen: screen, failure: AnalyticsFailure(category: .forbidden, errorCode: "read_only"), parameters: parameters)
            return .needsWriteAccess
        }
        guard let writer = writer() else {
            track(write, screen: screen, failure: AnalyticsFailure(category: .invalidCredentials), parameters: parameters)
            return .failed(.invalidToken)
        }
        do {
            let value = try await body(writer)
            analytics.track(.action(write.analyticsAction, on: screen, result: .success, parameters: parameters))
            Log.print.info("[CodeRepositoryActions] \(write.analyticsAction.rawValue, privacy: .public) done on \(self.host.rawValue, privacy: .public)")
            return .succeeded(value)
        } catch {
            let codeHostError = CodeHostError.from(error)
            track(write, screen: screen, failure: codeHostError.analyticsFailure, parameters: parameters)
            Log.print.error("[CodeRepositoryActions] \(write.analyticsAction.rawValue, privacy: .public) failed: \(codeHostError.category, privacy: .public)")
            if codeHostError == .missingScope {
                accessCache.markReadOnly(accountId: account.id)
                return .needsWriteAccess
            }
            return .failed(codeHostError)
        }
    }

    private func track(_ write: CodeDiscoveryWrite, screen: AnalyticsScreen, failure: AnalyticsFailure,
                       parameters: [String: AnalyticsValue]) {
        analytics.track(.action(write.analyticsAction, on: screen, result: .failure,
                                parameters: parameters.merging(failure.parameters) { _, new in new }))
    }
}

// MARK: - State

/// A StackConnect project in the Add to Project sheet.
struct CodeRepositoryProjectChoice: Identifiable, Equatable {
    let id: UUID
    let name: String
    let color: StackProjectColor?
    var isLinked: Bool
    /// The project's tile, as the projects list draws it.
    var tile: StackProjectTile = .default
}

struct CodeRepositoryActionsState: Equatable {
    let host: CodeHostKind
    /// `codeDiscovery` is ON: the action row shows.
    var isEnabled = false
    /// The `projects` flag is ON: the Project button shows.
    var allowsProjects = false

    /// `nil` while unknown (GitLab until the Starred list tells): the
    /// button shows "Star".
    var isStarred: Bool?
    var stars: Int?
    var isWatching: Bool?
    var forks: Int?
    /// A star / watch call is in flight: that button is disabled.
    var isStarring = false
    var isTogglingWatch = false

    /// The repository is in at least one project.
    var isInProject = false
    var isShowingProjects = false
    var projects: [CodeRepositoryProjectChoice] = []
    var hasLoadedProjects = false

    /// "This token only reads" → "Update Token" → the wizard.
    var tokenFlow = CodeReadOnlyTokenFlow()
    /// Any other failure, in an alert.
    var errorMessage: String?

    init(host: CodeHostKind) {
        self.host = host
    }

    var canStar: Bool { isEnabled && host.supports(.star) }
    var canWatch: Bool { isEnabled && host.supports(.watch) }
    var canFork: Bool { isEnabled && host.supports(.fork) }
    var showsProject: Bool { isEnabled && allowsProjects }
    var showsRow: Bool { canStar || canWatch || canFork || showsProject }
    /// What watching changes, while watching.
    var showsWatchNote: Bool { canWatch && isWatching == true }

    /// `extras` with this session's star / watch / fork counts (the header
    /// stats follow the buttons).
    func applied(to extras: CodeRepositoryExtras?) -> CodeRepositoryExtras? {
        guard var extras else { return nil }
        if let stars { extras.stars = stars }
        if let isStarred { extras.isStarred = isStarred }
        if let isWatching { extras.isWatching = isWatching }
        if let forks { extras.forks = forks }
        return extras
    }
}

// MARK: - Center

/// The repository home's Star / Watch / Fork / Project.
@MainActor
final class CodeRepositoryActionCenter: ObservableObject {

    @Published private(set) var state: CodeRepositoryActionsState
    /// The fork sheet on screen.
    @Published private(set) var fork: CodeForkViewModel?
    /// "Open Fork" was tapped: the home opens it once the sheet is gone.
    @Published private(set) var forkToOpen: CodeRepository?

    let runner: CodeDiscoveryWriteRunner
    var account: AccountModel { runner.account }
    var repository: CodeRepository { runner.repository }

    private let featureFlags: FeatureFlags
    private let projectStore: (any StackProjectStoring)?
    /// Reads the apps' icons for projects whose icon is an app's (`nil`:
    /// those projects show the default tile).
    private let projectInventory: (any StackProjectInventoryLoading)?
    private let notificationCenter: NotificationCenter
    private let analytics: AnalyticsTracking
    private let forkWaiter: CodeForkWaiter
    /// The write in flight (tests await it).
    private(set) var writeTask: Task<Void, Never>?
    /// The last project link write queued: the next one waits for it, so
    /// two quick taps read-modify-write the project in order.
    private var projectWriteTask: Task<Void, Never>?
    /// Project link writes queued and not finished: their optimistic state
    /// is newer than anything a reload can read.
    private var pendingProjectWrites = 0
    /// Bumped by every project tap: a reload that read the store before it
    /// is stale.
    private var projectTapGeneration = 0
    private var cancellables = Set<AnyCancellable>()

    init(
        runner: CodeDiscoveryWriteRunner,
        featureFlags: FeatureFlags = .shared,
        projectStore: (any StackProjectStoring)? = nil,
        projectInventory: (any StackProjectInventoryLoading)? = nil,
        notificationCenter: NotificationCenter = .default,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        forkWaiter: CodeForkWaiter = CodeForkWaiter(),
        flagChanges: AnyPublisher<Void, Never>? = nil
    ) {
        self.runner = runner
        self.featureFlags = featureFlags
        self.projectStore = projectStore
        self.projectInventory = projectInventory
        self.notificationCenter = notificationCenter
        self.analytics = analytics
        self.forkWaiter = forkWaiter
        self.state = CodeRepositoryActionsState(host: runner.host)
        applyFeatureFlags()
        // Remote Config changed `codeDiscovery` / `projects`: the row follows.
        (flagChanges ?? FeatureFlagsStore.shared.changes)
            .sink { [weak self] in self?.applyFeatureFlags() }
            .store(in: &cancellables)
        notificationCenter.publisher(for: .stackProjectsDidChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.state.showsProject else { return }
                    Task { await self.loadProjects() }
                }
            }
            .store(in: &cancellables)
    }

    func applyFeatureFlags() {
        state.isEnabled = featureFlags.allowsCodeDiscovery
        state.allowsProjects = featureFlags.isEnabled(.projects)
    }

    /// The home read its extras: the buttons start from them (unless a
    /// write is in flight). GitLab can't say whether the user starred it:
    /// the Starred list tells.
    func apply(_ extras: CodeRepositoryExtras?) async {
        guard let extras else { return }
        if !state.isStarring {
            state.stars = extras.stars
            state.isStarred = extras.isStarred ?? state.isStarred
        }
        if !state.isTogglingWatch {
            state.isWatching = extras.isWatching ?? state.isWatching
        }
        state.forks = extras.forks
        if state.canStar, extras.isStarred == nil, state.isStarred == nil {
            await resolveStarredFromList()
        }
    }

    /// Whether the Starred list has this repository (best effort: unknown
    /// stays neutral).
    private func resolveStarredFromList() async {
        guard let starring = runner.writer() as? any CodeRepositoryStarring else { return }
        do {
            let starred = try await starring.starredRepositories()
            guard !state.isStarring, state.isStarred == nil else { return }
            state.isStarred = starred.contains { CodeRepository.isSameId($0.repository.id, repository.id) }
        } catch {
            Log.print.notice("[CodeRepositoryActions] Starred list unread: \(CodeHostError.from(error).category, privacy: .public)")
        }
    }

    /// First appearance: whether the repository is in a project.
    func load() async {
        if state.showsProject {
            await loadProjects()
        }
    }

    // MARK: Star / watch

    /// Stars or unstars at once (the count follows), then asks the host;
    /// a refusal puts it back.
    func toggleStar() {
        guard state.canStar, !state.isStarring else { return }
        guard !runner.isKnownReadOnly else { return showReadOnlySheet() }
        let before = (state.isStarred, state.stars)
        let starring = !(state.isStarred ?? false)
        state.isStarred = starring
        if let stars = state.stars { state.stars = max(0, stars + (starring ? 1 : -1)) }
        state.isStarring = true
        let repository = repository
        writeTask = Task { [weak self] in
            guard let self else { return }
            let outcome = await runner.perform(.star(starring), screen: .codeRepositoryHome) { writer in
                try await writer.setStarred(starring, repository: repository)
            }
            state.isStarring = false
            if !finish(outcome) {
                state.isStarred = before.0
                state.stars = before.1
            }
        }
    }

    /// Watches or stops at once, then asks the host; a refusal puts it back.
    func toggleWatch() {
        guard state.canWatch, !state.isTogglingWatch else { return }
        guard !runner.isKnownReadOnly else { return showReadOnlySheet() }
        let before = state.isWatching
        let watching = !(state.isWatching ?? false)
        state.isWatching = watching
        state.isTogglingWatch = true
        let repository = repository
        writeTask = Task { [weak self] in
            guard let self else { return }
            let outcome = await runner.perform(.watch(watching), screen: .codeRepositoryHome) { writer in
                try await writer.setWatching(watching, repository: repository)
            }
            state.isTogglingWatch = false
            if !finish(outcome) {
                state.isWatching = before
            }
        }
    }

    /// `true` when it worked (the list reloads its scopes); otherwise the
    /// read-only sheet or the error alert.
    private func finish(_ outcome: CodeDiscoveryWriteOutcome<Void>) -> Bool {
        switch outcome {
        case .succeeded:
            notificationCenter.post(name: .codeRepositoryDiscoveryDidChange, object: account.id)
            return true
        case .needsWriteAccess:
            showReadOnlySheet()
        case .failed(let error):
            state.errorMessage = error.message(host: state.host)
        }
        return false
    }

    // MARK: Fork

    /// The fork sheet, or the read-only sheet when the token is known to
    /// only read.
    func requestFork() {
        guard state.canFork, fork == nil else { return }
        guard !runner.isKnownReadOnly else { return showReadOnlySheet() }
        fork = CodeForkViewModel(runner: runner, analytics: analytics, waiter: forkWaiter) { [weak self] created in
            self?.didFork(created)
        }
    }

    private func didFork(_ created: CodeRepository) {
        if let forks = state.forks { state.forks = forks + 1 }
        notificationCenter.post(name: .codeRepositoryDiscoveryDidChange, object: account.id)
    }

    /// "Open Fork": the sheet closes, then the home opens the fork.
    func openFork(_ created: CodeRepository) {
        forkToOpen = created
        fork = nil
    }

    /// The sheet is gone (any way).
    func dismissFork() {
        fork = nil
    }

    /// The home opened `forkToOpen`.
    func didOpenFork() {
        forkToOpen = nil
    }

    // MARK: Projects

    func showProjects() {
        guard state.showsProject else { return }
        state.isShowingProjects = true
        Task { await loadProjects() }
    }

    func dismissProjects() {
        state.isShowingProjects = false
    }

    private var projectItem: StackProjectItem {
        .repository(accountId: account.id, host: repository.host, path: repository.fullPath)
    }

    private func isThisRepository(_ item: StackProjectItem) -> Bool {
        guard case .repository(let accountId, let host, let path) = item, accountId == account.id, host == repository.host else { return false }
        return CodeRepository.isSameId("\(host.rawValue):\(path)", repository.id)
    }

    /// Reads the projects. A result read before the latest tap, or while a
    /// link write is still queued, is dropped: applying it would undo the
    /// optimistic state (and the next tap would flip it the wrong way). The
    /// write queue reloads once it drains.
    func loadProjects() async {
        guard let projectStore else { return }
        let generation = projectTapGeneration
        defer { state.hasLoadedProjects = true }
        do {
            let projects = try await projectStore.projects()
            // The caches are read only when a project wears an app's icon.
            let usesAppIcons = projects.contains { if case .some(.app) = $0.effectiveIcon { return true } else { return false } }
            let inventory = usesAppIcons ? await projectInventory?.load() : nil
            guard pendingProjectWrites == 0, generation == projectTapGeneration else {
                Log.print.debug("[CodeRepositoryActions] Stale projects reload dropped")
                return
            }
            state.projects = projects.map { project in
                CodeRepositoryProjectChoice(id: project.id, name: project.name, color: project.color,
                                            isLinked: project.items.contains(where: isThisRepository),
                                            tile: StackProjectTile(project: project, inventory: inventory))
            }
            state.isInProject = state.projects.contains(where: \.isLinked)
        } catch {
            Log.print.error("[CodeRepositoryActions] Projects unread: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Links the repository to `project`, or unlinks it, at once; the
    /// store write queues behind the previous one. Once the queue drains the
    /// projects are read again (a failed write comes back as stored).
    func toggleProject(_ id: UUID) {
        guard let projectStore, let index = state.projects.firstIndex(where: { $0.id == id }) else { return }
        let linking = !state.projects[index].isLinked
        state.projects[index].isLinked = linking
        state.isInProject = state.projects.contains(where: \.isLinked)
        projectTapGeneration += 1
        pendingProjectWrites += 1
        let item = projectItem
        let previous = projectWriteTask
        let task = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            let succeeded = await writeProjectLink(linking, item: item, projectId: id, store: projectStore)
            pendingProjectWrites -= 1
            if pendingProjectWrites == 0 {
                await loadProjects()
            }
            if !succeeded {
                state.errorMessage = CodeRepositoryActionsCopy.projectUpdateFailed
            }
        }
        projectWriteTask = task
        writeTask = task
    }

    /// Reads the project, sets this repository's link, saves it.
    private func writeProjectLink(_ linking: Bool, item: StackProjectItem, projectId id: UUID,
                                  store projectStore: any StackProjectStoring) async -> Bool {
        do {
            guard let project = try await projectStore.project(id: id) else { throw StackProjectStoreError.notFound }
            var items = project.knownItems.filter { !isThisRepository($0) }
            if linking { items.append(item) }
            try await projectStore.updateItems(id: id, items: items)
            analytics.track(.action(.linkRepositoryProject, on: .codeRepositoryProjects, result: .success,
                                    parameters: [AnalyticsParameterKey.enabled: .bool(linking)]))
            return true
        } catch {
            Log.print.error("[CodeRepositoryActions] Project link failed: \(error.localizedDescription, privacy: .public)")
            analytics.track(.action(.linkRepositoryProject, on: .codeRepositoryProjects, result: .failure,
                                    parameters: [AnalyticsParameterKey.enabled: .bool(linking)]))
            return false
        }
    }

    // MARK: Read-only token

    func showReadOnlySheet() {
        state.tokenFlow.showSheet()
    }

    /// The sheet's buttons: "Update Token" (`updateToken`) or "Not Now".
    func closeReadOnlySheet(updateToken: Bool) {
        state.tokenFlow.closeSheet(updateToken: updateToken)
    }

    func readOnlySheetDidDismiss() {
        state.tokenFlow.sheetDidDismiss()
    }

    /// The wizard closed: the next write asks the host again.
    func tokenUpdateDidFinish() {
        state.tokenFlow.tokenUpdateDidFinish()
        runner.tokenChanged()
    }

    func dismissError() {
        state.errorMessage = nil
    }
}
