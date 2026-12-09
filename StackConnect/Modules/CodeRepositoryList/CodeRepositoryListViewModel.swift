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

    /// The Favorites section, on top.
    var favoriteRepositories: [CodeRepository] {
        filteredRepositories.filter(isFavorite)
    }

    /// The repositories section, below the favorites.
    var regularRepositories: [CodeRepository] {
        filteredRepositories.filter { !isFavorite($0) }
    }

    /// Every repository is archived: the empty state offers the archived
    /// screen (its only way in, with no list to sit under).
    var isEveryRepositoryArchived: Bool {
        !repositories.isEmpty && archivedCount == repositories.count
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

    @Published var uiState: CodeRepositoryListUiState

    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking
    private let statusProvider: AccountStatusProviding
    private let annotationStore: CodeRepositoryAnnotationStore
    private let notificationCenter: NotificationCenter
    private let now: () -> Date
    private var cancellables = Set<AnyCancellable>()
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
        uiState.locationLabel = CodeHostCredentials.load(accountId: account.id, keychain: keychain)?.locationLabel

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
    }

    func refresh() async {
        await performLoad()
        analytics.track(.action(.refresh, on: .codeRepositoryList, result: uiState.error == nil ? .success : .failure))
    }

    func reconnectDidFinish() async {
        if let stored: AccountModel = try? await storage.fetch(AccountModel.self, id: uiState.account.id) {
            uiState.account = stored
        }
        uiState.locationLabel = CodeHostCredentials.load(accountId: uiState.account.id, keychain: keychain)?.locationLabel
        reloadAccountStatus()
        await performLoad()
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
                value ? String(localized: "Added to favorites") : String(localized: "Removed from favorites"),
                icon: value ? "star.fill" : "star"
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
                value
                    ? String(localized: "Repository archived", comment: "Code host account: toast after archiving a repository.")
                    : String(localized: "Repository unarchived", comment: "Code host account: toast after unarchiving a repository."),
                icon: "archivebox.fill"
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
