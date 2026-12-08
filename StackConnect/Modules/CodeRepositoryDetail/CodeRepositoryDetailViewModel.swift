import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol CodeRepositoryDetailViewModelProtocol: ObservableObject {
    var uiState: CodeRepositoryDetailUiState { get set }
    func load() async
    func refresh() async
}

// MARK: - UiState

struct CodeRepositoryDetailUiState {
    let repository: CodeRepository
    let account: AccountModel
    var latestRun: CodePipelineRun?
    var pullRequests: [CodePullRequest] = []
    var isLoading = false
    var hasLoaded = false
    /// Why the latest run couldn't be read (the rest still shows).
    var runError: String?
    /// Why the pull / merge requests couldn't be read.
    var pullRequestsError: String?

    init(repository: CodeRepository, account: AccountModel) {
        self.repository = repository
        self.account = account
    }
}

// MARK: - Implementation

/// One repository, live: its latest CI run on the default branch and its open
/// pull / merge requests. Each part loads on its own, so a token without CI
/// access still lists pull requests. Details open on the host (Safari).
@MainActor
final class CodeRepositoryDetailViewModel: CodeRepositoryDetailViewModelProtocol {

    @Published var uiState: CodeRepositoryDetailUiState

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
        self.uiState = CodeRepositoryDetailUiState(repository: repository, account: account)
        self.keychain = keychain
        self.analytics = analytics
        self.providers = providers ?? BackendEnvironment.codeHostProviders
    }

    func load() async {
        await performLoad()
    }

    func refresh() async {
        await performLoad()
        let failed = uiState.runError != nil || uiState.pullRequestsError != nil
        analytics.track(.action(.refresh, on: .codeRepositoryDetail, result: failed ? .failure : .success))
    }

    private func performLoad() async {
        let repository = uiState.repository
        guard let provider = providers.makeProvider(for: uiState.account, keychain: keychain) else {
            let message = String(localized: "No credentials found for this account.")
            uiState.runError = message
            uiState.pullRequestsError = message
            uiState.hasLoaded = true
            return
        }
        uiState.isLoading = true
        defer {
            uiState.isLoading = false
            uiState.hasLoaded = true
        }

        async let run = provider.latestPipelineRun(in: repository, branch: nil)
        async let pulls = provider.openPullRequests(in: repository)

        do {
            uiState.latestRun = try await run
            uiState.runError = nil
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[CodeRepositoryDetail] Latest run failed: \(codeHostError.category, privacy: .public)")
            uiState.runError = codeHostError.message(host: repository.host)
        }
        do {
            uiState.pullRequests = try await pulls
            uiState.pullRequestsError = nil
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[CodeRepositoryDetail] Pull requests failed: \(codeHostError.category, privacy: .public)")
            uiState.pullRequestsError = codeHostError.message(host: repository.host)
        }
    }
}
