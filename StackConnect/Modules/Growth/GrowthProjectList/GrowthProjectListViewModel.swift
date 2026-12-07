import Combine
import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol GrowthProjectListViewModelProtocol: ObservableObject {
    var uiState: GrowthProjectListUiState { get set }
    /// Cached projects first, then a refresh from the service.
    func load() async
    /// Pull-to-refresh: same refresh, tracked with its outcome.
    func refresh() async
    /// "Sign in again" of `uiState.googleAccessPrompt`, then a refresh.
    func resolveGoogleAccess() async
    /// The reconnect wizard closed: re-reads the account and its status.
    func reconnectDidFinish() async
    func toggleFavorite(_ project: GrowthProject) async
    func toggleArchive(_ project: GrowthProject) async
}

// MARK: - UiState

struct GrowthProjectListUiState {
    var account: AccountModel
    var projects: [GrowthProject] = []
    /// The user's annotations, keyed by `GrowthProject.id`.
    var annotations: [String: RecordAnnotation] = [:]
    /// Nothing cached yet and the first refresh runs.
    var isLoading = false
    /// A refresh runs over the cached projects.
    var showSyncToast = false
    var error: String?
    var searchQuery = ""
    var toastMessage: ToastMessage?
    /// Archived projects are listed too.
    var showsArchived = false
    /// Set when the account's Google sign-in expired or was revoked.
    var googleAccessPrompt: GoogleAccessPrompt?
    /// The account's problem, shown above the list; `nil` when it has none.
    var accountStatus: AccountStatus?
    /// How the status banner reconnects the account; `nil` when it can't.
    var reconnectMethod: AccountWizardMethod?

    func isFavorite(_ project: GrowthProject) -> Bool {
        annotations[project.id]?.isFavorite ?? false
    }

    func isArchived(_ project: GrowthProject) -> Bool {
        annotations[project.id]?.isArchived ?? false
    }

    var archivedCount: Int {
        projects.filter(isArchived).count
    }

    /// Search applied, archived ones hidden unless `showsArchived`, favorites
    /// first, then by name.
    var visibleProjects: [GrowthProject] {
        let query = searchQuery.trimmingCharacters(in: .whitespaces).lowercased()
        return projects
            .filter { showsArchived || !isArchived($0) }
            .filter { query.isEmpty || $0.name.lowercased().contains(query) || $0.origin.externalId.lowercased().contains(query) }
            .sorted { lhs, rhs in
                let left = isFavorite(lhs), right = isFavorite(rhs)
                if left != right { return left }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
    }
}

// MARK: - Implementation

@MainActor
final class GrowthProjectListViewModel: GrowthProjectListViewModelProtocol {

    @Published var uiState: GrowthProjectListUiState

    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let adapterFactory: any GrowthAdapterMaking
    private let repository: GrowthRepository
    private let googleAccess: GoogleAccessRecovery
    private let statusProvider: AccountStatusProviding
    private let storage: PersistentStorable
    private var cancellables = Set<AnyCancellable>()

    init(
        account: AccountModel,
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        googleAuth: (any GoogleAuthServicing)? = nil,
        adapterFactory: (any GrowthAdapterMaking)? = nil,
        statusProvider: AccountStatusProviding? = nil,
        notificationCenter: NotificationCenter = .default
    ) {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        let googleAuth = googleAuth ?? GoogleAuthService.shared
        self.uiState = GrowthProjectListUiState(account: account)
        self.storage = storage
        self.keychain = keychain
        self.analytics = analytics
        self.adapterFactory = adapterFactory ?? LiveGrowthAdapterFactory(keychain: keychain, googleAuth: googleAuth)
        self.repository = GrowthRepository(storage: storage)
        self.googleAccess = GoogleAccessRecovery(account: account, keychain: keychain, auth: googleAuth, analytics: analytics, screen: .growthProjectList)
        self.statusProvider = statusProvider ?? AccountStatusService(keychain: keychain)

        self.statusProvider.changes
            .sink { [weak self] in self?.reloadAccountStatus() }
            .store(in: &cancellables)
        notificationCenter.publisher(for: .accountsDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { await self?.reloadAccount() }
            }
            .store(in: &cancellables)
    }

    // MARK: - Load

    func load() async {
        reloadAccountStatus()
        await loadCache()
        await sync()
        reloadAccountStatus()
    }

    func refresh() async {
        let succeeded = await sync()
        reloadAccountStatus()
        analytics.track(.action(.refresh, on: .growthProjectList, result: succeeded ? .success : .failure))
    }

    func resolveGoogleAccess() async {
        guard let prompt = uiState.googleAccessPrompt, !prompt.isWorking else { return }
        guard await googleAccess.resolve(prompt, update: { uiState.googleAccessPrompt = $0 }) else { return }
        uiState.googleAccessPrompt = nil
        await sync()
    }

    func reconnectDidFinish() async {
        await reloadAccount()
        Log.print.info("[GrowthProjectList] Reconnect closed; account status: \(String(describing: self.uiState.accountStatus?.level))")
    }

    private func loadCache() async {
        do {
            uiState.projects = try await repository.projects(accountId: uiState.account.id)
            await loadAnnotations()
        } catch {
            Log.print.error("[GrowthProjectList] Cache read failed: \(error.localizedDescription)")
        }
    }

    private func loadAnnotations() async {
        uiState.annotations = (try? await repository.annotations(for: GrowthProject.self, accountId: uiState.account.id)) ?? [:]
    }

    /// Refreshes the projects from the service into the cache.
    /// - Returns: `true` when it succeeded.
    @discardableResult
    private func sync() async -> Bool {
        uiState.error = nil
        uiState.googleAccessPrompt = nil
        let hasCache = !uiState.projects.isEmpty
        if hasCache { uiState.showSyncToast = true } else { uiState.isLoading = true }
        defer {
            uiState.isLoading = false
            uiState.showSyncToast = false
        }

        guard let adapter = adapterFactory.makeAdapter(for: uiState.account) else {
            fail(String(localized: "No credentials found for this account."))
            return false
        }
        do {
            let fetched = try await adapter.projects.fetchProjects()
            let saved = try await repository.saveProjects(fetched, scope: GrowthScope(account: uiState.account))
            uiState.projects = saved.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            await loadAnnotations()
            Log.print.info("[GrowthProjectList] Synced \(saved.count) project(s)")
            return true
        } catch {
            if let prompt = googleAccess.prompt(for: error) {
                uiState.googleAccessPrompt = prompt
            } else {
                fail(googleAccess.unavailableMessage(for: error) ?? error.userFacingMessage)
            }
            Log.print.error("[GrowthProjectList] Refresh failed: \(error.localizedDescription)")
            return false
        }
    }

    /// Without a cache the error replaces the list; over cached projects it
    /// is a toast, and the cache stays on screen.
    private func fail(_ message: String) {
        if uiState.projects.isEmpty {
            uiState.error = message
        } else {
            uiState.toastMessage = ToastMessage(message, icon: "exclamationmark.triangle.fill")
        }
    }

    // MARK: - Annotations

    func toggleFavorite(_ project: GrowthProject) async {
        let enabled = !uiState.isFavorite(project)
        do {
            uiState.annotations[project.id] = try await repository.annotate(project) { $0.isFavorite = enabled }
            analytics.track(.action(.toggleFavorite, on: .growthProjectList, result: .success, parameters: [AnalyticsParameterKey.enabled: .bool(enabled)]))
        } catch {
            analytics.track(.action(.toggleFavorite, on: .growthProjectList, result: .failure, parameters: [AnalyticsParameterKey.enabled: .bool(enabled)]))
            Log.print.error("[GrowthProjectList] Favorite failed: \(error.localizedDescription)")
        }
    }

    func toggleArchive(_ project: GrowthProject) async {
        let enabled = !uiState.isArchived(project)
        do {
            uiState.annotations[project.id] = try await repository.annotate(project) { $0.isArchived = enabled }
            analytics.track(.action(.toggleArchive, on: .growthProjectList, result: .success, parameters: [AnalyticsParameterKey.enabled: .bool(enabled)]))
        } catch {
            analytics.track(.action(.toggleArchive, on: .growthProjectList, result: .failure, parameters: [AnalyticsParameterKey.enabled: .bool(enabled)]))
            Log.print.error("[GrowthProjectList] Archive failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Account status

    func reloadAccountStatus() {
        let status = statusProvider.statuses(for: [uiState.account])[uiState.account.id]
        uiState.accountStatus = status
        uiState.reconnectMethod = AccountReconnect.method(for: uiState.account, status: status, keychain: keychain)
    }

    private func reloadAccount() async {
        if var stored: AccountModel = try? await storage.fetch(AccountModel.self, id: uiState.account.id) {
            stored.fillMissingRules()
            uiState.account = stored
        }
        reloadAccountStatus()
    }
}
