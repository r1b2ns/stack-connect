import Combine
import Foundation
import StackProtocols

// MARK: - Protocol

/// Repository Settings' "This Account" section: whether the repository is
/// in the account's scope, "Stop Importing" and "Import".
@MainActor
protocol CodeRepositoryImportStatusViewModelProtocol: ObservableObject {
    var uiState: CodeRepositoryImportStatusUiState { get set }
    func load() async
    func stopImporting() async
    func importRepository() async
}

// MARK: - UiState

struct CodeRepositoryImportStatusUiState {

    enum Status: Equatable {
        /// Not known yet, or not one of the account's own repositories (a
        /// starred one from elsewhere): no section.
        case unknown
        case imported
        case notImported
    }

    let repository: CodeRepository
    var account: AccountModel
    var status: Status = .unknown
    var isBusy = false
    var toastMessage: ToastMessage?
    /// Every repository the token reaches, once read (the scope math of an
    /// import needs them).
    var reachable: [CodeRepository]?

    init(repository: CodeRepository, account: AccountModel) {
        self.repository = repository
        self.account = account
    }
}

// MARK: - Implementation

@MainActor
final class CodeRepositoryImportStatusViewModel: CodeRepositoryImportStatusViewModelProtocol {

    @Published var uiState: CodeRepositoryImportStatusUiState

    private let storage: PersistentStorable
    private let importer: any CodeRepositoryImporting
    private let analytics: AnalyticsTracking

    init(
        repository: CodeRepository,
        account: AccountModel,
        storage: PersistentStorable? = nil,
        importer: (any CodeRepositoryImporting)? = nil,
        analytics: AnalyticsTracking = AnalyticsService.shared
    ) {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.uiState = CodeRepositoryImportStatusUiState(repository: repository, account: account)
        self.storage = storage
        self.importer = importer ?? CodeRepositoryImportService.live(storage: storage)
        self.analytics = analytics
    }

    /// Imported: in the scope and in the account's stored list. Not
    /// imported: out of the scope, and the token reaches it (asked to the
    /// host). Anything else shows no section.
    func load() async {
        if let stored: AccountModel = try? await storage.fetch(AccountModel.self, id: uiState.account.id) {
            uiState.account = stored
        }
        let repository = uiState.repository
        if uiState.account.allowsRepository(repository) {
            let cache = await CodeRepositoryListCache.stored(accountId: uiState.account.id, storage: storage)
            let isListed = cache?.repositories.contains { CodeRepository.isSameId($0.id, repository.id) } ?? false
            uiState.status = isListed ? .imported : .unknown
            return
        }
        do {
            let reachable = try await importer.reachableRepositories(of: uiState.account)
            uiState.reachable = reachable
            uiState.status = reachable.contains { CodeRepository.isSameId($0.id, repository.id) } ? .notImported : .unknown
        } catch {
            uiState.status = .unknown
            Log.print.notice("[CodeRepositorySettings] Import status unknown: \(error.localizedDescription, privacy: .public)")
        }
    }

    func stopImporting() async {
        guard uiState.status == .imported, !uiState.isBusy else { return }
        uiState.isBusy = true
        defer { uiState.isBusy = false }
        do {
            uiState.account = try await importer.stopImporting(uiState.repository, account: uiState.account)
            uiState.status = .notImported
            uiState.toastMessage = ToastMessage(NotImportedCodeRepositoriesCopy.stoppedToast, icon: NotImportedCodeRepositoriesCopy.stopImportingSystemImage)
            analytics.track(.action(.stopImportingRepository, on: .codeRepositorySettings, result: .success))
        } catch {
            uiState.toastMessage = ToastMessage(message(for: error), icon: "exclamationmark.triangle.fill")
            analytics.track(.action(.stopImportingRepository, on: .codeRepositorySettings, result: .failure))
        }
    }

    func importRepository() async {
        guard uiState.status == .notImported, !uiState.isBusy else { return }
        uiState.isBusy = true
        defer { uiState.isBusy = false }
        do {
            let reachable: [CodeRepository]
            if let known = uiState.reachable {
                reachable = known
            } else {
                reachable = try await importer.reachableRepositories(of: uiState.account)
                uiState.reachable = reachable
            }
            uiState.account = try await importer.importRepository(uiState.repository, account: uiState.account, reachable: reachable)
            uiState.status = .imported
            uiState.toastMessage = ToastMessage(NotImportedCodeRepositoriesCopy.importedToast, icon: "checkmark.circle.fill")
            analytics.track(.action(.importRepository, on: .codeRepositorySettings, result: .success))
        } catch {
            uiState.toastMessage = ToastMessage(message(for: error), icon: "exclamationmark.triangle.fill")
            analytics.track(.action(.importRepository, on: .codeRepositorySettings, result: .failure))
        }
    }

    private func message(for error: Error) -> String {
        let host = uiState.repository.host
        if let importError = error as? CodeRepositoryImportError {
            return importError.message(host: host)
        }
        return CodeHostError.from(error).message(host: host)
    }
}
