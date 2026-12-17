import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol CodeFilesViewModelProtocol: ObservableObject {
    var uiState: CodeFilesUiState { get }
    /// First appearance only.
    func load() async
    /// Pull to refresh and Retry, tracked.
    func refresh() async
}

// MARK: - UiState

struct CodeFilesUiState {
    let repository: CodeRepository
    let account: AccountModel
    let ref: CodeRef
    /// "" for the root.
    let path: String
    /// Folders first.
    var entries: [CodeTreeEntry] = []
    var isLoading = false
    var hasLoaded = false
    var error: String?

    init(repository: CodeRepository, account: AccountModel, ref: CodeRef, path: String) {
        self.repository = repository
        self.account = account
        self.ref = ref
        self.path = CodeTreeEntry.normalized(path)
    }

    /// The folder's name; "Code" at the root.
    var title: String { path.isEmpty ? CodeFilesCopy.code : CodeTreeEntry.name(of: path) }

    var isEmpty: Bool { hasLoaded && error == nil && entries.isEmpty }
}

// MARK: - Implementation

/// One directory of a repository at a branch or tag (code browser): its
/// folders, then its files. Loaded on demand, in memory only.
@MainActor
final class CodeFilesViewModel: CodeFilesViewModelProtocol {

    @Published private(set) var uiState: CodeFilesUiState

    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking

    init(
        repository: CodeRepository,
        account: AccountModel,
        ref: CodeRef,
        path: String,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil
    ) {
        self.keychain = keychain
        self.analytics = analytics
        self.providers = providers ?? BackendEnvironment.codeHostProviders
        self.uiState = CodeFilesUiState(repository: repository, account: account, ref: ref, path: path)
    }

    func load() async {
        guard !uiState.hasLoaded, !uiState.isLoading else { return }
        await performLoad()
    }

    func refresh() async {
        await performLoad()
        analytics.track(.action(.refresh, on: .codeFiles, result: uiState.error == nil ? .success : .failure))
    }

    private func performLoad() async {
        guard let reader = providers.makeCapability((any CodeRepositoryContentReading).self, for: uiState.account, keychain: keychain) else {
            uiState.error = CodeBrowsingCopy.noCredentials
            uiState.hasLoaded = true
            return
        }
        uiState.isLoading = true
        defer {
            uiState.isLoading = false
            uiState.hasLoaded = true
        }
        do {
            uiState.entries = try await reader.directory(at: uiState.path, ref: uiState.ref, in: uiState.repository)
            uiState.error = nil
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[CodeFiles] Directory failed: \(codeHostError.category, privacy: .public)")
            uiState.error = codeHostError.message(host: uiState.repository.host)
        }
    }
}
