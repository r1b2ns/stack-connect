import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol CodeContributorsViewModelProtocol: ObservableObject {
    var uiState: CodeContributorsUiState { get }
    /// First appearance only.
    func load() async
    /// Pull to refresh and Retry, tracked.
    func refresh() async
}

// MARK: - UiState

struct CodeContributorsUiState {
    let repository: CodeRepository
    let account: AccountModel
    /// Most commits first.
    var contributors: [CodeContributor] = []
    var isLoading = false
    var hasLoaded = false
    var error: String?

    init(repository: CodeRepository, account: AccountModel) {
        self.repository = repository
        self.account = account
    }
}

// MARK: - Implementation

/// A repository's contributors (plan `code-repositories-and-feed.md`,
/// phase 2): the host's top contributors by commits, one page (GitHub,
/// GitLab; the home hides the row on Azure DevOps). Loaded on demand, in
/// memory only.
@MainActor
final class CodeContributorsViewModel: CodeContributorsViewModelProtocol {

    @Published private(set) var uiState: CodeContributorsUiState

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
        self.keychain = keychain
        self.analytics = analytics
        self.providers = providers ?? BackendEnvironment.codeHostProviders
        self.uiState = CodeContributorsUiState(repository: repository, account: account)
    }

    func load() async {
        guard !uiState.hasLoaded, !uiState.isLoading else { return }
        await performLoad()
    }

    func refresh() async {
        await performLoad()
        analytics.track(.action(.refresh, on: .codeContributors, result: uiState.error == nil ? .success : .failure))
    }

    private func performLoad() async {
        let repository = uiState.repository
        guard repository.host.supports(.contributors) else {
            uiState.contributors = []
            uiState.hasLoaded = true
            return
        }
        guard let reader = providers.makeCapability((any CodeContributorReading).self, for: uiState.account, keychain: keychain) else {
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
            let contributors = try await reader.contributors(in: repository)
            uiState.contributors = contributors.sorted { $0.contributions > $1.contributions }
            uiState.error = nil
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[CodeContributors] Contributors failed: \(codeHostError.category, privacy: .public)")
            uiState.error = codeHostError.message(host: repository.host)
        }
    }
}
