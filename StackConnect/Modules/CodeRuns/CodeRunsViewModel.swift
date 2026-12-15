import Combine
import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol CodeRunsViewModelProtocol: ObservableObject {
    var uiState: CodeRunsUiState { get }
    /// First appearance only: the first page.
    func load() async
    /// Every appearance: the first page on the first one (`load()`), then
    /// the first page again, silently, merged into what's shown (coming
    /// back from a run detail).
    func appear() async
    /// Pull to refresh (and Retry): the first page again, tracked.
    func refresh() async
    /// A filter chip was picked (tracked): the first page of that filter.
    func setFilter(_ filter: CodeRunsFilter) async
    /// The next page, when there is one and none is loading.
    func loadMore() async
    /// `run` appeared: the next page when it's the last one loaded.
    func loadMoreIfNeeded(after run: CodePipelineRun) async

    // MARK: CI write actions (flag `codeHostCIWrites`)

    var ciActions: CodeCIActionCenter { get }
    /// "Run": the run sheet, or the read-only sheet when the token is known
    /// to only read.
    func requestRunWorkflow()
    /// The run sheet ended: a run started (toast, list again) or the token
    /// only reads (that sheet once the run sheet is gone).
    func runSheetFinished(_ outcome: CodeCIActionOutcome, workflow: CodeWorkflow) async
    /// The run sheet's Cancel.
    func closeRunSheet()
    /// The run sheet is gone (any way).
    func runSheetDidDismiss()
}

// MARK: - Filters and scope

/// The Runs board's chips.
enum CodeRunsFilter: String, CaseIterable, Hashable, Sendable {
    case all
    case failed
    /// Running or queued.
    case running
    /// Triggered by the token's user.
    case mine
}

/// What the list is narrowed to by where it was opened from: a branch or a
/// tag (Commits' "Runs of This Branch / Tag") and / or a commit (the commit
/// detail's checks card with several runs). Empty from the repository home.
struct CodeRunsScope: Hashable, Sendable {
    /// A branch's name, or a tag's when `refKind` is `.tag`.
    var branch: String?
    var refKind: CodeRefKind = .branch
    var commitSHA: String?

    init(branch: String? = nil, refKind: CodeRefKind = .branch, commitSHA: String? = nil) {
        self.branch = branch
        self.refKind = refKind
        self.commitSHA = commitSHA
    }

    /// The runs of `ref`.
    init(ref: CodeRef) {
        self.init(branch: ref.name, refKind: ref.kind)
    }

    static let repository = CodeRunsScope()

    /// The branch or tag of the scope.
    var ref: CodeRef? {
        branch.map { CodeRef(name: $0, kind: refKind) }
    }

    var isEmpty: Bool { branch == nil && commitSHA == nil }
}

// MARK: - UiState

struct CodeRunsUiState {
    let repository: CodeRepository
    let account: AccountModel
    let scope: CodeRunsScope
    var filter: CodeRunsFilter = .all
    /// Every page loaded, newest first.
    var runs: [CodePipelineRun] = []
    /// The host's cursor for the next page; `nil` on the last page.
    var nextCursor: String?
    var isLoading = false
    var isLoadingMore = false
    var hasLoaded = false
    /// Why the first page couldn't be read.
    var error: String?
    /// Why the next page couldn't be read (the loaded ones stay).
    var loadMoreError: String?
    /// The token's user, for Mine; `nil` until known (or when unknown).
    var user: CodeHostUser?
    /// The run sheet is up.
    var isShowingRunSheet = false
    /// The run sheet learned the token only reads: that sheet follows once
    /// the run sheet is gone.
    var showsReadOnlyAfterRunSheet = false

    init(repository: CodeRepository, account: AccountModel, scope: CodeRunsScope) {
        self.repository = repository
        self.account = account
        self.scope = scope
    }

    var hasMore: Bool { nextCursor != nil }

    /// The host filter of the chip within the scope; `nil` for Mine while
    /// the token's user is unknown (nothing can match).
    var runFilter: CodeRunFilter? {
        var filter = CodeRunFilter(ref: scope.ref, commitSHA: scope.commitSHA)
        switch self.filter {
        case .all:     break
        case .failed:  filter.status = .failed
        case .running: filter.status = .inProgress
        case .mine:
            guard let user else { return nil }
            filter.requestedBy = user
        }
        return filter
    }

    /// The scope's commit, 7 characters.
    var shortSHA: String? {
        scope.commitSHA.map(CodeCommitRow.shortSHA)
    }

    /// The branch or tag the run sheet starts on: the scope's, else the
    /// default branch.
    var runRef: CodeRef? {
        scope.ref ?? repository.defaultBranch.map(CodeRef.branch)
    }
}

// MARK: - Implementation

/// The CI runs of a repository (plan `code-navigation.md`, phase 4, Runs
/// board): All / Failed / Running (queued included) / Mine, optionally
/// scoped to a branch and a commit, paged with the host's cursor (more as the
/// list reaches its end). A tap opens the run detail. In memory only.
@MainActor
final class CodeRunsViewModel: CodeRunsViewModelProtocol {

    @Published private(set) var uiState: CodeRunsUiState
    let ciActions: CodeCIActionCenter

    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking
    private var browser: (any CodeHostBrowsing)?
    /// Bumped by every first-page load: answers of an older one are dropped.
    private var generation = 0
    private var cancellables = Set<AnyCancellable>()

    init(
        repository: CodeRepository,
        account: AccountModel,
        scope: CodeRunsScope = .repository,
        initialFilter: CodeRunsFilter = .all,
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        featureFlags: FeatureFlags = .shared,
        accessCache: CodeHostWriteAccessCache? = nil
    ) {
        var uiState = CodeRunsUiState(repository: repository, account: account, scope: scope)
        // The Feed's "CI failed" without a run id opens on Failed.
        uiState.filter = initialFilter
        self.uiState = uiState
        self.storage = storage ?? SwiftDataStorable.shared
        self.keychain = keychain
        self.analytics = analytics
        let providers = providers ?? BackendEnvironment.codeHostProviders
        self.providers = providers
        let runner = CodeCIActionRunner(account: account, repository: repository, featureFlags: featureFlags, keychain: keychain,
                                        analytics: analytics, providers: providers, accessCache: accessCache)
        self.ciActions = CodeCIActionCenter(runner: runner, screen: .codeRuns)
        ciActions.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    func load() async {
        guard !uiState.hasLoaded, !uiState.isLoading else { return }
        async let access: Void = ciActions.loadWriteAccess()
        await loadFirstPage()
        await access
    }

    func appear() async {
        guard uiState.hasLoaded else {
            await load()
            return
        }
        await reloadFirstPageSilently()
    }

    // MARK: - Run sheet

    func requestRunWorkflow() {
        guard ciActions.state.isEnabled, uiState.runRef != nil else { return }
        if ciActions.runner.isKnownReadOnly || ciActions.state.writeAccess == .readOnly {
            ciActions.showReadOnlySheet()
            return
        }
        uiState.isShowingRunSheet = true
    }

    func closeRunSheet() {
        uiState.isShowingRunSheet = false
    }

    func runSheetFinished(_ outcome: CodeCIActionOutcome, workflow: CodeWorkflow) async {
        uiState.isShowingRunSheet = false
        switch outcome {
        case .succeeded(let run):
            ciActions.showToast(CodeCIActionsCopy.queued(run.map(CodeCIActionsCopy.runTitle) ?? workflow.name))
            await loadFirstPage()
            // GitHub may not list it yet: on top until it does.
            if let run, !uiState.runs.contains(where: { $0.id == run.id }), uiState.runFilter?.matches(run) == true {
                uiState.runs.insert(run, at: 0)
            }
        case .needsWriteAccess:
            uiState.showsReadOnlyAfterRunSheet = true
        case .failed:
            break
        }
    }

    func runSheetDidDismiss() {
        uiState.isShowingRunSheet = false
        if uiState.showsReadOnlyAfterRunSheet {
            uiState.showsReadOnlyAfterRunSheet = false
            ciActions.showReadOnlySheet()
        }
    }

    func refresh() async {
        await loadFirstPage()
        analytics.track(.action(.refresh, on: .codeRuns, result: uiState.error == nil ? .success : .failure))
    }

    func setFilter(_ filter: CodeRunsFilter) async {
        guard filter != uiState.filter else { return }
        uiState.filter = filter
        uiState.runs = []
        uiState.nextCursor = nil
        analytics.track(.buttonTap(.runFilter, on: .codeRuns, parameters: [AnalyticsParameterKey.kind: .string(filter.rawValue)]))
        await loadFirstPage()
    }

    func loadMore() async {
        guard let cursor = uiState.nextCursor, !uiState.isLoadingMore, !uiState.isLoading,
              let filter = uiState.runFilter, let browser = makeBrowser() else { return }
        let repository = uiState.repository
        let generation = generation
        uiState.isLoadingMore = true
        uiState.loadMoreError = nil
        defer { uiState.isLoadingMore = false }
        do {
            let page = try await browser.pipelineRuns(in: repository, filter: filter, cursor: cursor)
            // A refresh or another filter meanwhile started over.
            guard generation == self.generation, uiState.nextCursor == cursor else { return }
            let known = Set(uiState.runs.map(\.id))
            uiState.runs += page.items.filter { !known.contains($0.id) }
            uiState.nextCursor = page.nextCursor
        } catch {
            guard generation == self.generation else { return }
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[CodeRuns] Next page failed: \(codeHostError.category, privacy: .public)")
            uiState.loadMoreError = codeHostError.message(host: repository.host)
        }
    }

    func loadMoreIfNeeded(after run: CodePipelineRun) async {
        guard run.id == uiState.runs.last?.id, uiState.loadMoreError == nil else { return }
        await loadMore()
    }

    // MARK: - Loading

    private func loadFirstPage() async {
        let repository = uiState.repository
        generation += 1
        let generation = generation
        guard let browser = makeBrowser() else {
            uiState.error = CodeBrowsingCopy.noCredentials
            uiState.hasLoaded = true
            return
        }
        uiState.isLoading = true
        uiState.loadMoreError = nil
        defer {
            if generation == self.generation {
                uiState.isLoading = false
                uiState.hasLoaded = true
            }
        }
        if uiState.filter == .mine, uiState.user == nil {
            uiState.user = await tokenUser()
        }
        guard generation == self.generation else { return }
        guard let filter = uiState.runFilter else {
            // Mine without a known user: nothing can match.
            uiState.runs = []
            uiState.nextCursor = nil
            uiState.error = nil
            return
        }
        do {
            let page = try await browser.pipelineRuns(in: repository, filter: filter, cursor: nil)
            guard generation == self.generation else { return }
            uiState.runs = page.items
            uiState.nextCursor = page.nextCursor
            uiState.error = nil
        } catch {
            guard generation == self.generation else { return }
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[CodeRuns] Runs failed: \(codeHostError.category, privacy: .public)")
            uiState.runs = []
            uiState.nextCursor = nil
            uiState.error = codeHostError.message(host: repository.host)
        }
    }

    /// The first page again without a loading state (coming back from a run
    /// detail): its runs replace the shown ones they cover, newer runs go on
    /// top, runs that no longer match the filter leave, and the pages loaded
    /// past it stay (with their cursor). A failure keeps what's shown.
    private func reloadFirstPageSilently() async {
        guard !uiState.isLoading, !uiState.isLoadingMore, uiState.error == nil,
              let filter = uiState.runFilter, let browser = makeBrowser() else { return }
        let repository = uiState.repository
        let generation = generation
        do {
            let page = try await browser.pipelineRuns(in: repository, filter: filter, cursor: nil)
            // A refresh, another filter or a next page meanwhile.
            guard generation == self.generation, !uiState.isLoadingMore else { return }
            let merged = Self.merge(firstPage: page.items, isLastPage: page.nextCursor == nil, into: uiState.runs)
            uiState.runs = merged.runs
            if !merged.keepsLaterPages {
                uiState.nextCursor = page.nextCursor
            }
        } catch {
            guard !(error is CancellationError) else { return }
            Log.print.error("[CodeRuns] Silent reload failed: \(CodeHostError.from(error).category, privacy: .public)")
        }
    }

    /// `firstPage` read again, laid over `shown`: the shown runs up to the
    /// last one the new page still has are replaced by the page (so the
    /// ones that left the filter go), the shown runs after it are kept
    /// (`keepsLaterPages`: the cursor of the next page stays valid, a
    /// repeated run is dropped when it comes). A first page that is also the
    /// last one is the whole list.
    static func merge(firstPage: [CodePipelineRun], isLastPage: Bool,
                      into shown: [CodePipelineRun]) -> (runs: [CodePipelineRun], keepsLaterPages: Bool) {
        let ids = Set(firstPage.map(\.id))
        guard !isLastPage, let lastShared = shown.lastIndex(where: { ids.contains($0.id) }) else {
            return (firstPage, false)
        }
        let later = shown[(lastShared + 1)...].filter { !ids.contains($0.id) }
        return (firstPage + later, !later.isEmpty)
    }

    /// Stored by the sync (`CodeHostAccountSnapshot`), else asked to the
    /// host; `nil` when neither answers.
    private func tokenUser() async -> CodeHostUser? {
        let id = CodeHostAccountSnapshot.storageId(accountId: uiState.account.id)
        if let stored = try? await storage.fetch(CodeHostAccountSnapshot.self, id: id), let user = stored.user {
            return user
        }
        guard let provider = providers.makeProvider(for: uiState.account, keychain: keychain) else { return nil }
        return try? await provider.currentUser()
    }

    private func makeBrowser() -> (any CodeHostBrowsing)? {
        if let browser { return browser }
        browser = providers.makeBrowser(for: uiState.account, keychain: keychain)
        return browser
    }
}
