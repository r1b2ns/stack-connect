import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol NotImportedCodeRepositoriesViewModelProtocol: ObservableObject {
    var uiState: NotImportedCodeRepositoriesUiState { get set }
    /// The repositories the token reaches, read from the host, minus the
    /// account's scope.
    func load() async
    /// Adds `repository` to the account's scope; it leaves this list.
    func importRepository(_ repository: CodeRepository) async
}

// MARK: - UiState

struct NotImportedCodeRepositoriesUiState {
    var account: AccountModel
    /// Every repository the token reaches (the scope math needs them all).
    var reachable: [CodeRepository] = []
    /// The reachable repositories the scope leaves out, in the host's order.
    var repositories: [CodeRepository] = []
    var isLoading = false
    var hasLoaded = false
    var error: String?
    /// Imports in flight, keyed by `CodeRepository.id`.
    var importingIds: Set<String> = []
    var searchQuery = ""
    var toastMessage: ToastMessage?

    init(account: AccountModel) {
        self.account = account
    }

    var host: CodeHostKind? { account.providerType.codeHost }

    /// Search applied, as on the repository list (path or default branch).
    var filteredRepositories: [CodeRepository] {
        CodeRepositorySearch.filter(repositories, query: searchQuery)
    }

    /// Loaded, no error, nothing left out: every repository is imported.
    var isEverythingImported: Bool {
        hasLoaded && error == nil && repositories.isEmpty
    }
}

// MARK: - Implementation

/// "Not Imported Repositories": what the account's token reaches that the
/// wizard (or a later "Stop Importing") left out of its scope, read live from
/// the host (`CodeRepositoryImporting.reachableRepositories`, the wizard's
/// call). "Import" adds one to the scope through `CodeRepositoryImporting`.
@MainActor
final class NotImportedCodeRepositoriesViewModel: NotImportedCodeRepositoriesViewModelProtocol {

    @Published var uiState: NotImportedCodeRepositoriesUiState

    private let importer: any CodeRepositoryImporting
    private let analytics: AnalyticsTracking

    init(
        account: AccountModel,
        importer: (any CodeRepositoryImporting)? = nil,
        analytics: AnalyticsTracking = AnalyticsService.shared
    ) {
        self.uiState = NotImportedCodeRepositoriesUiState(account: account)
        self.importer = importer ?? CodeRepositoryImportService.live()
        self.analytics = analytics
    }

    func load() async {
        uiState.isLoading = true
        uiState.error = nil
        defer { uiState.isLoading = false }
        do {
            let reachable = try await importer.reachableRepositories(of: uiState.account)
            uiState.reachable = reachable
            uiState.repositories = CodeRepositoryImportScope.notImported(reachable, scope: uiState.account.appsBundles)
            uiState.hasLoaded = true
            Log.print.info("[NotImportedCodeRepositories] \(self.uiState.repositories.count) of \(reachable.count) repositories not imported")
        } catch {
            uiState.error = message(for: error)
            Log.print.error("[NotImportedCodeRepositories] Load failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func importRepository(_ repository: CodeRepository) async {
        guard !uiState.importingIds.contains(repository.id) else { return }
        uiState.importingIds.insert(repository.id)
        defer { uiState.importingIds.remove(repository.id) }
        do {
            let account = try await importer.importRepository(repository, account: uiState.account, reachable: uiState.reachable)
            uiState.account = account
            uiState.repositories.removeAll { $0.id == repository.id }
            uiState.toastMessage = ToastMessage(NotImportedCodeRepositoriesCopy.importedToast, icon: "checkmark.circle.fill")
            analytics.track(.action(.importRepository, on: .notImportedCodeRepositories, result: .success))
        } catch {
            uiState.toastMessage = ToastMessage(message(for: error), icon: "exclamationmark.triangle.fill")
            analytics.track(.action(.importRepository, on: .notImportedCodeRepositories, result: .failure))
        }
    }

    private func message(for error: Error) -> String {
        let host = uiState.host ?? .github
        if let importError = error as? CodeRepositoryImportError {
            return importError.message(host: host)
        }
        return CodeHostError.from(error).message(host: host)
    }
}
