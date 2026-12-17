import Combine
import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol CodeRepositoryListViewModelProtocol: ObservableObject {
    var uiState: CodeRepositoryListUiState { get set }
    /// Offline-first: the cached repositories, then a sync from the host.
    func load() async
    /// Pull-to-refresh: the same, tracked as `refresh`.
    func refresh() async
    /// A row appeared: its latest run and open pull request count, once
    /// (again after `summaryLifetime`).
    func loadSummaryIfNeeded(for repository: CodeRepository) async
    /// The reconnect wizard closed: re-reads the status, then syncs again.
    func reconnectDidFinish() async
    /// Favorites / unfavorites a repository (the Favorites section on top).
    func toggleFavorite(_ repository: CodeRepository) async
    /// Archives a repository (it leaves the list for the archived screen),
    /// or unarchives it.
    func toggleArchive(_ repository: CodeRepository) async
    /// Discovery: picks the Mine / Watching / Starred chip.
    func selectScope(_ scope: CodeRepositoryScope)
    /// The search text changed: the search on the whole host follows,
    /// debounced (the previous one cancelled).
    func searchQueryDidChange()
    /// Discovery: the order of the results on the whole host.
    func setSearchSort(_ sort: CodeRepositorySearchSort)
    /// `result`'s row appeared: the next page when it is the last one.
    func loadMoreSearchResultsIfNeeded(after result: CodeDiscoveredRepository) async
    /// Takes `repository` out of the account's scope (confirmed first): it
    /// leaves the list, nothing changes on the host.
    func stopImporting(_ repository: CodeRepository) async
}

// MARK: - Discovery

/// The account list's chips (plan `code-repositories-and-feed.md`), with
/// `FeatureFlags.allowsCodeDiscovery`. Raw values are the analytics `kind`.
enum CodeRepositoryScope: String, CaseIterable, Hashable {
    /// The account's own list (every host).
    case mine
    /// Watched on the host (GitHub; GitLab partial).
    case watching
    /// Starred on the host (GitHub, GitLab).
    case starred

    /// What the host must offer for the chip; `nil`: every host.
    var capability: CodeHostDiscoveryCapability? {
        switch self {
        case .mine:     return nil
        case .watching: return .watchedList
        case .starred:  return .starredList
        }
    }
}

/// The search on the whole host (GitHub, GitLab): the results of `query`
/// in `sort` order, paged up to `CodeRepositoryListViewModel.maxSearchResults`.
struct CodeRepositoryGlobalSearch: Equatable {
    /// The query `results` answer.
    var query = ""
    var sort: CodeRepositorySearchSort = .bestMatch
    var results: [CodeDiscoveredRepository] = []
    var nextCursor: String?
    var isLoading = false
    var hasLoaded = false
    var error: String?
}

// MARK: - UiState

struct CodeRepositoryListUiState {
    var account: AccountModel
    var repositories: [CodeRepository] = []
    /// Keyed by `CodeRepository.id`.
    var summaries: [String: CodeRepositorySummary] = [:]
    var loadingSummaryIds: Set<String> = []
    var isLoading = false
    var isSyncing = false
    var showSyncToast = false
    var error: String?
    var searchQuery = ""
    /// "gitlab.example.com", "dev.azure.com/northwind"; `nil` for GitHub.
    var locationLabel: String?
    var accountStatus: AccountStatus?
    /// "Update Token" when the token is gone or no longer accepted.
    var reconnectMethod: AccountWizardMethod?
    /// The user's favorite / archived flags, keyed by `CodeRepository.id`.
    var annotations: [String: RecordAnnotation] = [:]
    var toastMessage: ToastMessage?
    /// "Stop Importing" in flight, keyed by `CodeRepository.id`.
    var stoppingImportIds: Set<String> = []

    // Discovery (`FeatureFlags.allowsCodeDiscovery`); unused when OFF.
    var isDiscoveryEnabled = false
    var scope: CodeRepositoryScope = .mine
    /// `nil` until read (or when the host has no such list).
    var watched: [CodeDiscoveredRepository]?
    var starred: [CodeDiscoveredRepository]?
    var watchedError: String?
    var starredError: String?
    var loadingScopes: Set<CodeRepositoryScope> = []
    var globalSearch = CodeRepositoryGlobalSearch()

    init(account: AccountModel) {
        self.account = account
    }

    var host: CodeHostKind? { account.providerType.codeHost }

    func isFavorite(_ repository: CodeRepository) -> Bool {
        annotations[repository.id]?.isFavorite ?? false
    }

    func isArchived(_ repository: CodeRepository) -> Bool {
        annotations[repository.id]?.isArchived ?? false
    }

    /// Archived repositories of the list (they show on the archived screen).
    var archivedCount: Int {
        repositories.filter(isArchived).count
    }

    /// Search applied (path or default branch), archived repositories left
    /// out: what the two sections show.
    var filteredRepositories: [CodeRepository] {
        CodeRepositorySearch.filter(repositories.filter { !isArchived($0) }, query: searchQuery)
    }

    /// The Favorites section, on top. Discovery: every known favorite
    /// (watched and starred ones too), hidden while searching (the search
    /// section lists them).
    var favoriteRepositories: [CodeRepository] {
        guard isDiscoveryEnabled else { return filteredRepositories.filter(isFavorite) }
        guard !isSearchActive else { return [] }
        return knownRepositories.filter { isFavorite($0) && !isArchived($0) }
    }

    /// The repositories section, below the favorites. Discovery: the
    /// selected scope's, favorites included while searching.
    var regularRepositories: [CodeRepository] {
        guard isDiscoveryEnabled else { return filteredRepositories.filter { !isFavorite($0) } }
        let rows = scopeRepositories(scope) ?? []
        if isSearchActive {
            return CodeRepositorySearch.filter(rows, query: searchQuery)
        }
        return rows.filter { !isFavorite($0) }
    }

    /// "Not Imported Repositories" shows only for a narrowed scope: with
    /// none (`nil`) every repository the token reaches is imported.
    var showsNotImportedRepositories: Bool {
        account.appsBundles?.isEmpty == false
    }

    /// Every repository is archived: the empty state offers the archived
    /// screen (its only way in, with no list to sit under).
    var isEveryRepositoryArchived: Bool {
        !repositories.isEmpty && archivedCount == repositories.count
    }

    // MARK: Discovery

    var trimmedQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var isSearchActive: Bool { !trimmedQuery.isEmpty }

    /// The chips the host offers: Mine, then Watching and Starred where the
    /// host has them (none on Azure DevOps).
    var availableScopes: [CodeRepositoryScope] {
        guard isDiscoveryEnabled, let host else { return [] }
        return CodeRepositoryScope.allCases.filter { scope in
            scope.capability.map(host.supports) ?? true
        }
    }

    /// A lone "Mine" chip says nothing: no strip (Azure DevOps).
    var showsScopes: Bool { availableScopes.count > 1 }

    /// The "On GitHub" / "On GitLab" section.
    var showsGlobalSearch: Bool {
        isDiscoveryEnabled && isSearchActive && host?.supports(.globalSearch) == true
    }

    /// `scope`'s repositories, archived ones left out; `nil` while unknown.
    func scopeRepositories(_ scope: CodeRepositoryScope) -> [CodeRepository]? {
        let rows: [CodeRepository]?
        switch scope {
        case .mine:     rows = repositories
        case .watching: rows = watched?.map(\.repository)
        case .starred:  rows = starred?.map(\.repository)
        }
        return rows?.filter { !isArchived($0) }
    }

    /// The chip's count; `nil` while unknown.
    func count(of scope: CodeRepositoryScope) -> Int? {
        scopeRepositories(scope)?.count
    }

    var isScopeLoading: Bool {
        loadingScopes.contains(scope) && scopeRepositories(scope) == nil
    }

    var scopeError: String? {
        switch scope {
        case .mine:     return nil
        case .watching: return watchedError
        case .starred:  return starredError
        }
    }

    /// The account's list, then the watched and starred ones (once each).
    var knownRepositories: [CodeRepository] {
        var seen = Set<String>()
        let all = repositories + (watched ?? []).map(\.repository) + (starred ?? []).map(\.repository)
        return all.filter { seen.insert(CodeRepository.comparableId($0.id)).inserted }
    }

    /// Whether the token's user watches `repository` (the eye icon).
    func isWatched(_ repository: CodeRepository) -> Bool {
        guard isDiscoveryEnabled, let watched else { return false }
        let id = CodeRepository.comparableId(repository.id)
        return watched.contains { CodeRepository.comparableId($0.id) == id }
    }

    func isWatched(_ result: CodeDiscoveredRepository) -> Bool {
        result.extras.isWatching == true || isWatched(result.repository)
    }

    /// One of the account's own repositories (archive is offered only for
    /// those: the archived screen lists the account's).
    func isAccountRepository(_ repository: CodeRepository) -> Bool {
        let id = CodeRepository.comparableId(repository.id)
        return repositories.contains { CodeRepository.comparableId($0.id) == id }
    }

    /// The classic empty state (no list). Discovery keeps the list (and
    /// its chips) on screen whenever there is something to switch to or
    /// search.
    var showsEmptyState: Bool {
        guard filteredRepositories.isEmpty else { return false }
        guard isDiscoveryEnabled else { return true }
        return !showsScopes && !isSearchActive
    }
}

/// The repository search of the list and the archived screen: the full path
/// ("owner/name") or the default branch, case insensitive.
enum CodeRepositorySearch {
    static func filter(_ repositories: [CodeRepository], query: String) -> [CodeRepository] {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return repositories }
        return repositories.filter {
            $0.fullPath.localizedCaseInsensitiveContains(query)
                || ($0.defaultBranch?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }
}

// MARK: - Implementation

/// A code host account's repositories (GitHub, GitLab, Azure DevOps):
/// offline-first from `CodeRepositoryListCache`, refreshed on open with the
/// sync toast, filtered by the account's scope (`allowsRepository`). Row
/// extras (latest run on the default branch, open pull request count) load
/// lazily as rows appear and are cached with the list. Favorite and archived
/// flags live apart from the cache (`CodeRepositoryAnnotationStore`), so a
/// sync never wipes them.
@MainActor
final class CodeRepositoryListViewModel: CodeRepositoryListViewModelProtocol {

    /// Summaries older than this load again when their row appears.
    static let summaryLifetime: TimeInterval = 10 * 60
    /// Rows loading their summary at once (two requests each); the others
    /// wait for a slot, so a fast scroll doesn't burst the host's rate limit.
    static let maxConcurrentSummaryLoads = 4
    /// The pause after the last keystroke before searching the whole host.
    static let defaultSearchDebounce: Duration = .milliseconds(400)
    /// Results on the whole host kept at most (pages of
    /// `CodeDiscoveryLimits.pageSize`; GitHub allows 30 searches a minute).
    static let maxSearchResults = 90

    @Published var uiState: CodeRepositoryListUiState

    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking
    private let statusProvider: AccountStatusProviding
    private let annotationStore: CodeRepositoryAnnotationStore
    private let notificationCenter: NotificationCenter
    private let now: () -> Date
    private let featureFlags: FeatureFlags
    private let searchDebounce: Duration
    private let importer: any CodeRepositoryImporting
    private var cancellables = Set<AnyCancellable>()
    /// The pending / running search on the whole host (tests await it).
    private(set) var searchTask: Task<Void, Never>?
    /// Summary loads holding a slot, and those waiting for one.
    private var activeSummaryLoads = 0
    private var summarySlotWaiters: [CheckedContinuation<Void, Never>] = []
    /// The host answered "slow down" to a row: no more row requests for the
    /// rest of this screen's life.
    private(set) var isSummaryRateLimited = false

    init(
        account: AccountModel,
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        statusProvider: AccountStatusProviding? = nil,
        notificationCenter: NotificationCenter = .default,
        featureFlags: FeatureFlags = .shared,
        flagChanges: AnyPublisher<Void, Never>? = nil,
        searchDebounce: Duration = CodeRepositoryListViewModel.defaultSearchDebounce,
        importer: (any CodeRepositoryImporting)? = nil,
        now: @escaping () -> Date = Date.init
    ) {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.uiState = CodeRepositoryListUiState(account: account)
        self.storage = storage
        self.keychain = keychain
        self.analytics = analytics
        self.providers = providers ?? BackendEnvironment.codeHostProviders
        self.statusProvider = statusProvider ?? AccountStatusService(storage: storage, keychain: keychain)
        self.annotationStore = CodeRepositoryAnnotationStore(storage: storage)
        self.notificationCenter = notificationCenter
        self.now = now
        self.featureFlags = featureFlags
        self.searchDebounce = searchDebounce
        self.importer = importer ?? CodeRepositoryImportService.live(
            storage: storage, keychain: keychain, providers: self.providers, notificationCenter: notificationCenter
        )
        uiState.locationLabel = CodeHostCredentials.load(accountId: account.id, keychain: keychain)?.locationLabel
        uiState.isDiscoveryEnabled = featureFlags.allowsCodeDiscovery

        // Remote Config changed a flag: the chips and the search follow.
        (flagChanges ?? FeatureFlagsStore.shared.changes)
            .sink { [weak self] in self?.discoveryFlagDidChange() }
            .store(in: &cancellables)

        self.statusProvider.changes
            .sink { [weak self] in self?.reloadAccountStatus() }
            .store(in: &cancellables)
        // The archived screen unarchived one: re-read the flags.
        let accountId = account.id
        notificationCenter.publisher(for: .codeRepositoryAnnotationsDidChange)
            .filter { ($0.object as? String) == accountId }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { await self?.loadAnnotations() }
            }
            .store(in: &cancellables)
        // A repository imported (Not Imported Repositories) or no longer
        // imported (a repository's settings): the account and its list
        // follow, from storage.
        notificationCenter.publisher(for: .codeRepositoryScopeDidChange)
            .filter { ($0.object as? String) == accountId }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { await self?.scopeDidChange() }
            }
            .store(in: &cancellables)
        // Starred / watched (or forked) from a repository home: the Starred
        // and Watching lists read again.
        notificationCenter.publisher(for: .codeRepositoryDiscoveryDidChange)
            .filter { ($0.object as? String) == accountId }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { await self?.loadScopes() }
            }
            .store(in: &cancellables)
        // A pull request merged from its detail: one less open on its row
        // (as on the repository home).
        notificationCenter.publisher(for: .codePullRequestMerged)
            .compactMap(CodePullRequestMergedEvent.init)
            .receive(on: RunLoop.main)
            .sink { [weak self] event in
                Task { @MainActor [weak self] in
                    await self?.didMerge(event)
                }
            }
            .store(in: &cancellables)
    }

    /// `event`'s repository row counts one open pull request less, and the
    /// cache keeps it (the next opening shows it too). A lower bound like
    /// "100+" stays as it is, as does an unknown or zero count.
    func didMerge(_ event: CodePullRequestMergedEvent) async {
        guard event.accountId == uiState.account.id,
              var summary = uiState.summaries[event.repositoryId],
              let count = summary.openPullRequestCount, count > 0,
              summary.openPullRequestCountIsLowerBound != true else { return }
        summary.openPullRequestCount = count - 1
        uiState.summaries[event.repositoryId] = summary
        await saveCache()
    }

    // MARK: - Load

    func load() async {
        reloadAccountStatus()
        await performLoad()
        await loadScopes()
    }

    func refresh() async {
        await performLoad()
        await loadScopes()
        analytics.track(.action(.refresh, on: .codeRepositoryList, result: uiState.error == nil ? .success : .failure))
    }

    func reconnectDidFinish() async {
        if let stored: AccountModel = try? await storage.fetch(AccountModel.self, id: uiState.account.id) {
            uiState.account = stored
        }
        uiState.locationLabel = CodeHostCredentials.load(accountId: uiState.account.id, keychain: keychain)?.locationLabel
        reloadAccountStatus()
        await performLoad()
        await loadScopes()
    }

    private func reloadAccountStatus() {
        let status = statusProvider.statuses(for: [uiState.account])[uiState.account.id]
        uiState.accountStatus = status
        uiState.reconnectMethod = AccountReconnect.method(for: uiState.account, status: status, keychain: keychain)
    }

    private func performLoad() async {
        uiState.error = nil
        let account = uiState.account

        // 1. The cached list first (offline-first), within the scope.
        if let cached = await loadCache() {
            uiState.repositories = cached.repositories.filter(account.allowsRepository)
            uiState.summaries = cached.summaries
        }
        await loadAnnotations()
        uiState.isLoading = uiState.repositories.isEmpty

        guard let provider = providers.makeProvider(for: account, keychain: keychain) else {
            Log.print.error("[CodeRepositoryList] No credentials found for a \(account.providerType.rawValue, privacy: .public) account")
            uiState.error = String(localized: "No credentials found for this account.")
            uiState.isLoading = false
            return
        }

        // 2. Sync from the host.
        uiState.isSyncing = true
        if !uiState.repositories.isEmpty { uiState.showSyncToast = true }
        defer {
            uiState.isSyncing = false
            uiState.isLoading = false
        }
        do {
            let remote = try await provider.repositories().filter(account.allowsRepository)
            uiState.repositories = remote
            let ids = Set(remote.map(\.id))
            uiState.summaries = uiState.summaries.filter { ids.contains($0.key) }
            await saveCache()
            if uiState.reconnectMethod == .accessToken, uiState.accountStatus == nil {
                // The new token works: no "Update Token" left.
                uiState.reconnectMethod = nil
            }
            Log.print.info("[CodeRepositoryList] Synced \(remote.count) repositories")
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[CodeRepositoryList] Sync failed: \(codeHostError.category, privacy: .public)")
            if codeHostError == .invalidToken {
                uiState.reconnectMethod = .accessToken
            }
            // Offline with a cached list: the global offline banner says so.
            if !(codeHostError == .offline && !uiState.repositories.isEmpty) {
                uiState.error = codeHostError.message(host: provider.host)
            }
        }
    }

    // MARK: - Discovery

    private func discoveryFlagDidChange() {
        let enabled = featureFlags.allowsCodeDiscovery
        guard enabled != uiState.isDiscoveryEnabled else { return }
        uiState.isDiscoveryEnabled = enabled
        if enabled {
            Task { await loadScopes() }
            searchQueryDidChange()
        } else {
            searchTask?.cancel()
            searchTask = nil
            uiState.scope = .mine
            uiState.watched = nil
            uiState.starred = nil
            uiState.watchedError = nil
            uiState.starredError = nil
            uiState.loadingScopes = []
            uiState.globalSearch = CodeRepositoryGlobalSearch()
        }
    }

    func selectScope(_ scope: CodeRepositoryScope) {
        guard scope != uiState.scope, uiState.availableScopes.contains(scope) else { return }
        uiState.scope = scope
        analytics.track(.buttonTap(.filter, on: .codeRepositoryList,
                                   parameters: [AnalyticsParameterKey.kind: .string(scope.rawValue)]))
    }

    /// The Starred, then the Watching list (GitLab checks the account's and
    /// the starred projects: it has no watched list). Only what the host
    /// offers; a failure keeps the previous list.
    func loadScopes() async {
        guard uiState.isDiscoveryEnabled, let host = uiState.host else { return }
        let account = uiState.account
        let starring = host.supports(.starredList)
            ? providers.makeCapability((any CodeRepositoryStarring).self, for: account, keychain: keychain) : nil
        let watching = host.supports(.watchedList)
            ? providers.makeCapability((any CodeRepositoryWatching).self, for: account, keychain: keychain) : nil

        if let starring {
            uiState.loadingScopes.insert(.starred)
            do {
                uiState.starred = try await starring.starredRepositories()
                uiState.starredError = nil
            } catch {
                let codeHostError = CodeHostError.from(error)
                Log.print.error("[CodeRepositoryList] Starred list failed: \(codeHostError.category, privacy: .public)")
                uiState.starredError = codeHostError.message(host: host)
            }
            uiState.loadingScopes.remove(.starred)
        }
        if let watching {
            uiState.loadingScopes.insert(.watching)
            var seen = Set<String>()
            let known = (uiState.repositories + (uiState.starred ?? []).map(\.repository))
                .filter { seen.insert(CodeRepository.comparableId($0.id)).inserted }
            do {
                uiState.watched = try await watching.watchedRepositories(among: known)
                uiState.watchedError = nil
            } catch {
                let codeHostError = CodeHostError.from(error)
                Log.print.error("[CodeRepositoryList] Watched list failed: \(codeHostError.category, privacy: .public)")
                uiState.watchedError = codeHostError.message(host: host)
            }
            uiState.loadingScopes.remove(.watching)
        }
    }

    func searchQueryDidChange() {
        let query = uiState.trimmedQuery
        guard uiState.isDiscoveryEnabled, uiState.host?.supports(.globalSearch) == true, !query.isEmpty else {
            searchTask?.cancel()
            searchTask = nil
            uiState.globalSearch = CodeRepositoryGlobalSearch(sort: uiState.globalSearch.sort)
            return
        }
        searchTask?.cancel()
        // Back to the words already answered (or a trailing space): nothing
        // new to ask.
        if query == uiState.globalSearch.query, uiState.globalSearch.hasLoaded {
            searchTask = nil
            uiState.globalSearch.isLoading = false
            return
        }
        uiState.globalSearch.isLoading = true
        uiState.globalSearch.error = nil
        let delay = searchDebounce
        searchTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.runSearch(query: query, cursor: nil)
        }
    }

    func setSearchSort(_ sort: CodeRepositorySearchSort) {
        guard sort != uiState.globalSearch.sort else { return }
        uiState.globalSearch.sort = sort
        analytics.track(.buttonTap(.sort, on: .codeRepositoryList,
                                   parameters: [AnalyticsParameterKey.kind: .string(sort.rawValue)]))
        let query = uiState.trimmedQuery
        guard uiState.showsGlobalSearch else { return }
        searchTask?.cancel()
        uiState.globalSearch.isLoading = true
        uiState.globalSearch.error = nil
        searchTask = Task { [weak self] in
            await self?.runSearch(query: query, cursor: nil)
        }
    }

    func loadMoreSearchResultsIfNeeded(after result: CodeDiscoveredRepository) async {
        let search = uiState.globalSearch
        guard result.id == search.results.last?.id, let cursor = search.nextCursor, !search.isLoading,
              search.query == uiState.trimmedQuery else { return }
        await runSearch(query: search.query, cursor: cursor)
    }

    /// One page of `query`; an answer for words or an order no longer
    /// asked is dropped.
    private func runSearch(query: String, cursor: String?) async {
        let host = uiState.account.providerType.codeHost
        guard let host, let searcher = providers.makeCapability((any CodeRepositorySearching).self, for: uiState.account, keychain: keychain) else {
            uiState.globalSearch.isLoading = false
            uiState.globalSearch.error = String(localized: "No credentials found for this account.")
            return
        }
        let sort = uiState.globalSearch.sort
        uiState.globalSearch.isLoading = true
        func isCurrent() -> Bool {
            !Task.isCancelled && uiState.trimmedQuery == query && uiState.globalSearch.sort == sort && uiState.showsGlobalSearch
        }
        do {
            let page = try await searcher.searchRepositories(query, sort: sort, cursor: cursor)
            guard isCurrent() else { return }
            var results = cursor == nil ? [] : uiState.globalSearch.results
            var seen = Set(results.map(\.id))
            results += page.items.filter { seen.insert($0.id).inserted }
            let isFull = results.count >= Self.maxSearchResults
            uiState.globalSearch.results = Array(results.prefix(Self.maxSearchResults))
            uiState.globalSearch.nextCursor = isFull ? nil : page.nextCursor
            uiState.globalSearch.query = query
            uiState.globalSearch.error = nil
            uiState.globalSearch.hasLoaded = true
            Log.print.info("[CodeRepositoryList] Search found \(page.items.count) repositories")
        } catch {
            guard isCurrent() else { return }
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[CodeRepositoryList] Search failed: \(codeHostError.category, privacy: .public)")
            uiState.globalSearch.query = query
            uiState.globalSearch.error = codeHostError.message(host: host)
            uiState.globalSearch.hasLoaded = true
        }
        uiState.globalSearch.isLoading = false
    }

    // MARK: - Favorite / archive

    /// Re-reads the favorite and archived flags (kept when the read fails).
    func loadAnnotations() async {
        do {
            uiState.annotations = try await annotationStore.annotations(accountId: uiState.account.id)
        } catch {
            Log.print.error("[CodeRepositoryList] Reading the annotations failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func toggleFavorite(_ repository: CodeRepository) async {
        let value = !uiState.isFavorite(repository)
        let parameters = [AnalyticsParameterKey.enabled: AnalyticsValue.bool(value)]
        do {
            guard await accountExists() else { return }
            uiState.annotations[repository.id] = try await annotationStore.setFavorite(value, repository: repository, accountId: uiState.account.id)
            uiState.toastMessage = ToastMessage(
                StackPinAction.toast(isPinned: value),
                icon: StackPinAction.toastSystemImage(isPinned: value)
            )
            notificationCenter.post(name: .codeRepositoryAnnotationsDidChange, object: uiState.account.id)
            analytics.track(.action(.toggleFavorite, on: .codeRepositoryList, result: .success, parameters: parameters))
        } catch {
            Log.print.error("[CodeRepositoryList] Favorite failed: \(error.localizedDescription, privacy: .public)")
            analytics.track(.action(.toggleFavorite, on: .codeRepositoryList, result: .failure, parameters: parameters))
        }
    }

    func toggleArchive(_ repository: CodeRepository) async {
        let value = !uiState.isArchived(repository)
        let parameters = [AnalyticsParameterKey.enabled: AnalyticsValue.bool(value)]
        do {
            guard await accountExists() else { return }
            uiState.annotations[repository.id] = try await annotationStore.setArchived(value, repository: repository, accountId: uiState.account.id)
            uiState.toastMessage = ToastMessage(
                StackHideAction.repositoryToast(isHidden: value),
                icon: StackHideAction.toastSystemImage(isHidden: value)
            )
            notificationCenter.post(name: .codeRepositoryAnnotationsDidChange, object: uiState.account.id)
            analytics.track(.action(.toggleArchive, on: .codeRepositoryList, result: .success, parameters: parameters))
        } catch {
            Log.print.error("[CodeRepositoryList] Archive failed: \(error.localizedDescription, privacy: .public)")
            analytics.track(.action(.toggleArchive, on: .codeRepositoryList, result: .failure, parameters: parameters))
        }
    }

    /// `false` once the account was removed (the screen may still be on
    /// screen): no flag is written for it, so `AccountCascadeDeleter` leaves
    /// no orphan annotation behind.
    private func accountExists() async -> Bool {
        guard (try? await storage.fetch(AccountModel.self, id: uiState.account.id)) != nil else {
            Log.print.notice("[CodeRepositoryList] Flag not saved: the account is gone")
            return false
        }
        return true
    }

    // MARK: - Scope

    func stopImporting(_ repository: CodeRepository) async {
        guard !uiState.stoppingImportIds.contains(repository.id) else { return }
        uiState.stoppingImportIds.insert(repository.id)
        defer { uiState.stoppingImportIds.remove(repository.id) }
        do {
            let account = try await importer.stopImporting(repository, account: uiState.account)
            uiState.account = account
            uiState.repositories.removeAll { CodeRepository.isSameId($0.id, repository.id) }
            uiState.summaries[repository.id] = nil
            uiState.toastMessage = ToastMessage(NotImportedCodeRepositoriesCopy.stoppedToast, icon: NotImportedCodeRepositoriesCopy.stopImportingSystemImage)
            analytics.track(.action(.stopImportingRepository, on: .codeRepositoryList, result: .success))
        } catch {
            let message = (error as? CodeRepositoryImportError)?.message(host: uiState.host ?? .github)
                ?? CodeHostError.from(error).message(host: uiState.host ?? .github)
            uiState.toastMessage = ToastMessage(message, icon: "exclamationmark.triangle.fill")
            analytics.track(.action(.stopImportingRepository, on: .codeRepositoryList, result: .failure))
        }
    }

    /// The scope changed elsewhere: the stored account, and the stored list
    /// within it (no host call).
    func scopeDidChange() async {
        guard let stored: AccountModel = try? await storage.fetch(AccountModel.self, id: uiState.account.id) else { return }
        uiState.account = stored
        if let cached = await loadCache() {
            uiState.repositories = cached.repositories.filter(stored.allowsRepository)
            uiState.summaries = cached.summaries
        } else {
            uiState.repositories = uiState.repositories.filter(stored.allowsRepository)
        }
    }

    // MARK: - Row extras

    func loadSummaryIfNeeded(for repository: CodeRepository) async {
        let id = repository.id
        if let summary = uiState.summaries[id], now().timeIntervalSince(summary.loadedAt) < Self.summaryLifetime { return }
        guard !isSummaryRateLimited,
              !uiState.loadingSummaryIds.contains(id),
              let provider = providers.makeProvider(for: uiState.account, keychain: keychain) else { return }
        uiState.loadingSummaryIds.insert(id)
        defer { uiState.loadingSummaryIds.remove(id) }

        await acquireSummarySlot()
        defer { releaseSummarySlot() }
        // While waiting: the row went away, or another row hit the limit.
        guard !Task.isCancelled, !isSummaryRateLimited else { return }

        async let run = provider.latestPipelineRun(in: repository, branch: nil)
        // The count only, from one page: never every pull request.
        async let pulls = provider.openPullRequestCount(in: repository)
        // Each part on its own: a token without CI access still shows its
        // pull requests, and the other way around.
        var runLoaded = true
        var latestRun: CodePipelineRun?
        var errors: [CodeHostError] = []
        do { latestRun = try await run } catch { runLoaded = false; errors.append(CodeHostError.from(error)) }
        var pullRequestCount: CodePullRequestCount?
        do { pullRequestCount = try await pulls } catch { errors.append(CodeHostError.from(error)) }
        if errors.contains(where: { if case .rateLimited = $0 { return true } else { return false } }) {
            isSummaryRateLimited = true
            Log.print.notice("[CodeRepositoryList] Rate limited: no more row summaries on this screen")
        }
        guard runLoaded || pullRequestCount != nil else { return }
        uiState.summaries[id] = CodeRepositorySummary(
            latestRun: latestRun,
            openPullRequestCount: pullRequestCount?.count,
            loadedAt: now(),
            openPullRequestCountIsLowerBound: pullRequestCount?.isLowerBound
        )
        await saveCache()
    }

    /// Waits for one of `maxConcurrentSummaryLoads` slots.
    private func acquireSummarySlot() async {
        if activeSummaryLoads < Self.maxConcurrentSummaryLoads {
            activeSummaryLoads += 1
            return
        }
        await withCheckedContinuation { summarySlotWaiters.append($0) }
    }

    /// Hands the slot to the next waiting row, or frees it.
    private func releaseSummarySlot() {
        if summarySlotWaiters.isEmpty {
            activeSummaryLoads -= 1
        } else {
            summarySlotWaiters.removeFirst().resume()
        }
    }

    // MARK: - Cache

    private func loadCache() async -> CodeRepositoryListCache? {
        try? await storage.fetch(CodeRepositoryListCache.self, id: CodeRepositoryListCache.storageId(accountId: uiState.account.id))
    }

    /// Saves the list and its summaries, unless the account was deleted
    /// meanwhile (or the screen's task was cancelled): a late answer must not
    /// recreate `coderepos.<id>` after `AccountCascadeDeleter` removed it.
    private func saveCache() async {
        guard !Task.isCancelled else { return }
        let accountId = uiState.account.id
        guard (try? await storage.fetch(AccountModel.self, id: accountId)) != nil else {
            Log.print.notice("[CodeRepositoryList] Cache not saved: the account is gone")
            return
        }
        let cache = CodeRepositoryListCache(
            accountId: uiState.account.id,
            repositories: uiState.repositories,
            summaries: uiState.summaries,
            fetchedAt: now()
        )
        do {
            try await storage.save(cache, id: CodeRepositoryListCache.storageId(accountId: uiState.account.id))
        } catch {
            Log.print.error("[CodeRepositoryList] Saving the cache failed: \(error.localizedDescription)")
        }
    }
}
