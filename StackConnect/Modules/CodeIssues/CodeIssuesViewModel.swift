import Combine
import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol CodeIssuesViewModelProtocol: ObservableObject {
    var uiState: CodeIssuesUiState { get }
    /// First appearance only: every chip's first page, side by side.
    func load() async
    /// Pull to refresh and Retry, tracked.
    func refresh() async
    func setFilter(_ filter: CodeIssueFilter)
    /// The selected chip's next page (the list's end, or Retry after a
    /// failed page).
    func loadMore() async
    /// The next page when `issue` is the last one shown.
    func loadMoreIfNeeded(after issue: CodeIssue) async
}

// MARK: - UiState

/// One chip's list: its pages read so far.
struct CodeIssueFilterPage: Equatable {
    var issues: [CodeIssue] = []
    var nextCursor: String?
    var hasLoaded = false
    var error: String?

    /// "4", or "30+" while more pages remain.
    var count: CodePullRequestCount? {
        guard hasLoaded, error == nil else { return nil }
        return CodePullRequestCount(count: issues.count, isLowerBound: nextCursor != nil)
    }
}

struct CodeIssuesUiState {
    let repository: CodeRepository
    let account: AccountModel
    var filter: CodeIssueFilter = .open
    var pages: [CodeIssueFilter: CodeIssueFilterPage] = [:]
    var isLoading = false
    var hasLoaded = false
    var isLoadingMore = false
    var loadMoreError: String?
    /// The token's user (Assigned to me, Mine).
    var viewer: CodeHostUser?

    init(repository: CodeRepository, account: AccountModel) {
        self.repository = repository
        self.account = account
        self.filter = CodeIssueFilter.filters(for: repository.host)[0]
    }

    var host: CodeHostKind { repository.host }
    var filters: [CodeIssueFilter] { CodeIssueFilter.filters(for: repository.host) }
    var page: CodeIssueFilterPage { pages[filter] ?? CodeIssueFilterPage() }
    var issues: [CodeIssue] { page.issues }
    var hasMore: Bool { page.nextCursor != nil }
    /// The selected chip couldn't be read.
    var error: String? { page.error }

    func count(of filter: CodeIssueFilter) -> String? {
        pages[filter]?.count?.text
    }
}

// MARK: - Implementation

/// A repository's issues (GitHub, GitLab) or its project's work items
/// (Azure DevOps), plan `code-repositories-and-feed.md` phase 5, flag
/// `codeIssues`: the Open, Assigned to me, Mine and Closed chips with their
/// counts (each chip's first page is read on load, so the counts show at
/// once), most recently updated first, paged. Reloads when an issue of this
/// repository changes (`codeIssuesDidChange`). In memory only.
@MainActor
final class CodeIssuesViewModel: CodeIssuesViewModelProtocol {

    @Published private(set) var uiState: CodeIssuesUiState

    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking
    private var cancellables = Set<AnyCancellable>()
    /// The reload after a change elsewhere (tests await it).
    private(set) var reloadTask: Task<Void, Never>?

    init(
        repository: CodeRepository,
        account: AccountModel,
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        notificationCenter: NotificationCenter = .default
    ) {
        self.storage = storage ?? SwiftDataStorable.shared
        self.keychain = keychain
        self.analytics = analytics
        self.providers = providers ?? BackendEnvironment.codeHostProviders
        self.uiState = CodeIssuesUiState(repository: repository, account: account)
        notificationCenter.publisher(for: .codeIssuesDidChange)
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
        analytics.track(.action(.refresh, on: .codeIssues, result: uiState.error == nil ? .success : .failure))
    }

    func setFilter(_ filter: CodeIssueFilter) {
        guard filter != uiState.filter else { return }
        uiState.filter = filter
        uiState.loadMoreError = nil
    }

    func loadMore() async {
        let filter = uiState.filter
        guard let cursor = uiState.page.nextCursor, !uiState.isLoadingMore, !uiState.isLoading,
              let reader = makeReader() else { return }
        uiState.isLoadingMore = true
        uiState.loadMoreError = nil
        defer { uiState.isLoadingMore = false }
        let repository = uiState.repository
        do {
            let page = try await reader.issues(in: repository, filter: filter, viewer: uiState.viewer, cursor: cursor)
            guard uiState.pages[filter]?.nextCursor == cursor else { return }
            let known = Set(uiState.pages[filter]?.issues.map(\.number) ?? [])
            uiState.pages[filter]?.issues += page.items.filter { !known.contains($0.number) }
            uiState.pages[filter]?.nextCursor = page.nextCursor
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[CodeIssues] More issues failed: \(codeHostError.category, privacy: .public)")
            uiState.loadMoreError = codeHostError.message(host: repository.host)
        }
    }

    func loadMoreIfNeeded(after issue: CodeIssue) async {
        guard issue.number == uiState.issues.last?.number, uiState.loadMoreError == nil else { return }
        await loadMore()
    }

    // MARK: - Loading

    private func performLoad() async {
        let repository = uiState.repository
        guard let reader = makeReader() else {
            for filter in uiState.filters {
                uiState.pages[filter] = CodeIssueFilterPage(hasLoaded: true, error: CodeBrowsingCopy.noCredentials)
            }
            uiState.hasLoaded = true
            return
        }
        uiState.isLoading = true
        defer {
            uiState.isLoading = false
            uiState.hasLoaded = true
        }
        if uiState.viewer == nil {
            uiState.viewer = await CodeHostTokenUser.load(account: uiState.account, storage: storage, keychain: keychain,
                                                          providers: providers)
        }
        let viewer = uiState.viewer
        let filters = uiState.filters
        let pages = await withTaskGroup(of: (CodeIssueFilter, Result<CodePage<CodeIssue>, CodeHostError>).self) { group in
            for filter in filters {
                group.addTask {
                    (filter, await Self.firstPage(reader, filter: filter, viewer: viewer, repository: repository))
                }
            }
            var pages: [CodeIssueFilter: Result<CodePage<CodeIssue>, CodeHostError>] = [:]
            for await (filter, result) in group {
                pages[filter] = result
            }
            return pages
        }
        uiState.loadMoreError = nil
        for (filter, result) in pages {
            switch result {
            case .success(let page):
                uiState.pages[filter] = CodeIssueFilterPage(issues: page.items, nextCursor: page.nextCursor, hasLoaded: true)
            case .failure(let error):
                Log.print.error("[CodeIssues] \(filter.rawValue, privacy: .public) failed: \(error.category, privacy: .public)")
                // A failed reload keeps what an earlier one listed.
                var kept = uiState.pages[filter] ?? CodeIssueFilterPage()
                kept.hasLoaded = true
                kept.error = kept.issues.isEmpty ? error.message(host: repository.host) : nil
                uiState.pages[filter] = kept
            }
        }
    }

    private nonisolated static func firstPage(_ reader: any CodeIssueReading, filter: CodeIssueFilter, viewer: CodeHostUser?,
                                              repository: CodeRepository) async -> Result<CodePage<CodeIssue>, CodeHostError> {
        do {
            return .success(try await reader.issues(in: repository, filter: filter, viewer: viewer, cursor: nil))
        } catch {
            return .failure(CodeHostError.from(error))
        }
    }

    private func makeReader() -> (any CodeIssueReading)? {
        providers.makeCapability((any CodeIssueReading).self, for: uiState.account, keychain: keychain)
    }
}
