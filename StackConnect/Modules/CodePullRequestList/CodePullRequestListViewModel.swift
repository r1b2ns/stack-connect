import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol CodePullRequestListViewModelProtocol: ObservableObject {
    var uiState: CodePullRequestListUiState { get }
    /// First appearance only.
    func load() async
    /// Pull to refresh (and Retry), tracked.
    func refresh() async
}

// MARK: - UiState

struct CodePullRequestListUiState {
    let repository: CodeRepository
    let account: AccountModel
    /// Newest first.
    var pullRequests: [CodePullRequest] = []
    var isLoading = false
    var hasLoaded = false
    var error: String?

    init(repository: CodeRepository, account: AccountModel) {
        self.repository = repository
        self.account = account
    }
}

// MARK: - Implementation

/// A repository's open pull / merge requests (plan `code-navigation.md`,
/// phase 2), the repository home's Pull Requests row: the list the
/// repository detail showed in a section, each opening on its host.
@MainActor
final class CodePullRequestListViewModel: CodePullRequestListViewModelProtocol {

    @Published private(set) var uiState: CodePullRequestListUiState

    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking

    init(
        repository: CodeRepository,
        account: AccountModel,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil
    ) {
        self.uiState = CodePullRequestListUiState(repository: repository, account: account)
        self.keychain = keychain
        self.analytics = analytics
        self.providers = providers ?? BackendEnvironment.codeHostProviders
    }

    func load() async {
        guard !uiState.hasLoaded, !uiState.isLoading else { return }
        await performLoad()
    }

    func refresh() async {
        await performLoad()
        analytics.track(.action(.refresh, on: .codePullRequests, result: uiState.error == nil ? .success : .failure))
    }

    private func performLoad() async {
        let repository = uiState.repository
        guard let provider = providers.makeProvider(for: uiState.account, keychain: keychain) else {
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
            uiState.pullRequests = try await provider.openPullRequests(in: repository)
            uiState.error = nil
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[CodePullRequestList] Pull requests failed: \(codeHostError.category, privacy: .public)")
            uiState.error = codeHostError.message(host: repository.host)
        }
    }
}
