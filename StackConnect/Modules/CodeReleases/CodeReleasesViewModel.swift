import Combine
import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol CodeReleasesViewModelProtocol: ObservableObject {
    var uiState: CodeReleasesUiState { get }
    /// First appearance only.
    func load() async
    /// Pull to refresh and Retry, tracked.
    func refresh() async
    /// The next page (the list's end, or Retry after a failed page).
    func loadMore() async
    /// The next page when `release` is the last one shown.
    func loadMoreIfNeeded(after release: CodeRelease) async
}

// MARK: - UiState

struct CodeReleasesUiState {
    let repository: CodeRepository
    let account: AccountModel
    /// Newest first, the latest marked.
    var releases: [CodeRelease] = []
    var nextCursor: String?
    var isLoading = false
    var hasLoaded = false
    var isLoadingMore = false
    var error: String?
    var loadMoreError: String?

    init(repository: CodeRepository, account: AccountModel) {
        self.repository = repository
        self.account = account
    }

    var hasMore: Bool { nextCursor != nil }
}

// MARK: - Implementation

/// A repository's releases (plan `code-repositories-and-feed.md`, phase 2):
/// newest first, paged (`CodePage.nextCursor`, more as the list scrolls).
/// GitHub and GitLab only: the home hides the row on Azure DevOps, and an
/// account whose provider can't read releases shows an empty list. Loaded
/// on demand, in memory only.
@MainActor
final class CodeReleasesViewModel: CodeReleasesViewModelProtocol {

    @Published private(set) var uiState: CodeReleasesUiState

    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking
    private var cancellables = Set<AnyCancellable>()
    /// The reload after a tag or release was created (tests await it).
    private(set) var reloadTask: Task<Void, Never>?

    init(
        repository: CodeRepository,
        account: AccountModel,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        notificationCenter: NotificationCenter = .default
    ) {
        self.keychain = keychain
        self.analytics = analytics
        self.providers = providers ?? BackendEnvironment.codeHostProviders
        self.uiState = CodeReleasesUiState(repository: repository, account: account)
        notificationCenter.publisher(for: .codeReleasesDidChange)
            .compactMap { $0.object as? String }
            .filter { $0 == repository.id }
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.uiState.hasLoaded else { return }
                    self.reloadTask = Task { await self.performLoad() }
                }
            }
            .store(in: &cancellables)
    }

    func load() async {
        guard !uiState.hasLoaded, !uiState.isLoading else { return }
        await performLoad()
    }

    func refresh() async {
        await performLoad()
        analytics.track(.action(.refresh, on: .codeReleases, result: uiState.error == nil ? .success : .failure))
    }

    func loadMore() async {
        guard let cursor = uiState.nextCursor, !uiState.isLoadingMore, !uiState.isLoading,
              let reader = makeReader() else { return }
        uiState.isLoadingMore = true
        uiState.loadMoreError = nil
        defer { uiState.isLoadingMore = false }
        let repository = uiState.repository
        do {
            let page = try await reader.releases(in: repository, cursor: cursor)
            guard uiState.nextCursor == cursor else { return }
            let known = Set(uiState.releases.map(\.id))
            uiState.releases += page.items.filter { !known.contains($0.id) }
            uiState.nextCursor = page.nextCursor
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[CodeReleases] More releases failed: \(codeHostError.category, privacy: .public)")
            uiState.loadMoreError = codeHostError.message(host: repository.host)
        }
    }

    func loadMoreIfNeeded(after release: CodeRelease) async {
        guard release.id == uiState.releases.last?.id, uiState.loadMoreError == nil else { return }
        await loadMore()
    }

    // MARK: - Loading

    private func performLoad() async {
        let repository = uiState.repository
        guard repository.host.supports(.releases) else {
            uiState.releases = []
            uiState.nextCursor = nil
            uiState.hasLoaded = true
            return
        }
        guard let reader = makeReader() else {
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
            let page = try await reader.releases(in: repository, cursor: nil)
            uiState.releases = page.items
            uiState.nextCursor = page.nextCursor
            uiState.error = nil
            uiState.loadMoreError = nil
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[CodeReleases] Releases failed: \(codeHostError.category, privacy: .public)")
            uiState.error = codeHostError.message(host: repository.host)
        }
    }

    private func makeReader() -> (any CodeReleaseReading)? {
        providers.makeCapability((any CodeReleaseReading).self, for: uiState.account, keychain: keychain)
    }
}
