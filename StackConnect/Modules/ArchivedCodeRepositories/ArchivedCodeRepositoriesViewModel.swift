import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol ArchivedCodeRepositoriesViewModelProtocol: ObservableObject {
    var uiState: ArchivedCodeRepositoriesUiState { get set }
    /// The account's stored repositories the user archived.
    func load() async
    /// Puts `repository` back in the account's list.
    func unarchive(_ repository: CodeRepository) async
}

// MARK: - UiState

struct ArchivedCodeRepositoriesUiState {
    var account: AccountModel
    /// The archived repositories, in the list's order.
    var repositories: [CodeRepository] = []
    /// The list's row extras, keyed by `CodeRepository.id`.
    var summaries: [String: CodeRepositorySummary] = [:]
    var isLoading = false
    var searchQuery = ""
    var toastMessage: ToastMessage?

    init(account: AccountModel) {
        self.account = account
    }

    /// Search applied, as on the repository list (path or default branch).
    var filteredRepositories: [CodeRepository] {
        CodeRepositorySearch.filter(repositories, query: searchQuery)
    }
}

// MARK: - Implementation

/// A code host account's archived repositories, like an app list's archived
/// apps: read from storage only (the repository list's last sync,
/// `CodeRepositoryListCache`, and the flags of `CodeRepositoryAnnotationStore`),
/// never from the host. Unarchiving tells the repository list
/// (`codeRepositoryAnnotationsDidChange`), which puts it back.
@MainActor
final class ArchivedCodeRepositoriesViewModel: ArchivedCodeRepositoriesViewModelProtocol {

    @Published var uiState: ArchivedCodeRepositoriesUiState

    private let storage: PersistentStorable
    private let analytics: AnalyticsTracking
    private let annotationStore: CodeRepositoryAnnotationStore
    private let notificationCenter: NotificationCenter

    init(
        account: AccountModel,
        storage: PersistentStorable? = nil,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        notificationCenter: NotificationCenter = .default
    ) {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.uiState = ArchivedCodeRepositoriesUiState(account: account)
        self.storage = storage
        self.analytics = analytics
        self.annotationStore = CodeRepositoryAnnotationStore(storage: storage)
        self.notificationCenter = notificationCenter
    }

    func load() async {
        uiState.isLoading = uiState.repositories.isEmpty
        defer { uiState.isLoading = false }
        let account = uiState.account
        let cache = await ProjectRepositoryCatalog.cache(accountId: account.id, storage: storage)
        let archived = await annotationStore.archivedIds(accountId: account.id)
        uiState.repositories = (cache?.repositories ?? [])
            .filter { account.allowsRepository($0) && archived.contains($0.id) }
        uiState.summaries = cache?.summaries ?? [:]
        Log.print.info("[ArchivedCodeRepositories] \(self.uiState.repositories.count) archived repositories")
    }

    func unarchive(_ repository: CodeRepository) async {
        let parameters = [AnalyticsParameterKey.enabled: AnalyticsValue.bool(false)]
        let accountId = uiState.account.id
        // The account was removed meanwhile: write no orphan flag.
        guard (try? await storage.fetch(AccountModel.self, id: accountId)) != nil else {
            Log.print.notice("[ArchivedCodeRepositories] Not unarchived: the account is gone")
            return
        }
        do {
            try await annotationStore.setArchived(false, repository: repository, accountId: accountId)
            uiState.repositories.removeAll { $0.id == repository.id }
            uiState.toastMessage = ToastMessage(
                String(localized: "Repository unarchived", comment: "Code host account: toast after unarchiving a repository."),
                icon: "archivebox.fill"
            )
            notificationCenter.post(name: .codeRepositoryAnnotationsDidChange, object: accountId)
            analytics.track(.action(.toggleArchive, on: .archivedCodeRepositories, result: .success, parameters: parameters))
        } catch {
            Log.print.error("[ArchivedCodeRepositories] Unarchive failed: \(error.localizedDescription, privacy: .public)")
            analytics.track(.action(.toggleArchive, on: .archivedCodeRepositories, result: .failure, parameters: parameters))
        }
    }
}
