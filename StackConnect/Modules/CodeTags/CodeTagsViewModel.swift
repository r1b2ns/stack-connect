import Combine
import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol CodeTagsViewModelProtocol: ObservableObject {
    var uiState: CodeTagsUiState { get set }
    /// First appearance only.
    func load() async
    /// Pull to refresh and Retry, tracked.
    func refresh() async
    /// A tag was tapped: it becomes the repository home's ref.
    func select(_ tag: CodeTag)
}

// MARK: - UiState

struct CodeTagsUiState {
    let repository: CodeRepository
    let account: AccountModel
    /// The repository home's tag (checked in the list); `nil` while the home
    /// shows a branch.
    var selectedTag: String?
    /// Every tag, newest first (`CodeTag.sorted`).
    var tags: [CodeTag] = []
    /// The CI of the tagged commits looked up, by tag name (best effort,
    /// capped): tags left out show no dot.
    var statuses: [String: CodePipelineStatus] = [:]
    /// Tag names whose commit's CI was looked up (no run ⇒ a grey dot).
    var checkedTags: Set<String> = []
    var query = ""
    var isLoading = false
    var hasLoaded = false
    var error: String?

    init(repository: CodeRepository, account: AccountModel, selectedTag: String?) {
        self.repository = repository
        self.account = account
        self.selectedTag = selectedTag
    }

    /// Every tag, or while searching the ones whose name, commit title or
    /// message matches.
    var visibleTags: [CodeTag] {
        guard StackSearch.isActive(query) else { return tags }
        return StackSearch.filter(tags, query: query) { [$0.name, $0.commitTitle, $0.message] }
    }

    /// The CI of `tag`'s commit: `.unknown` (no dot) when not looked up.
    func ci(of tag: CodeTag) -> CodeCommitCIState {
        if let status = statuses[tag.name] { return .status(status) }
        return checkedTags.contains(tag.name) ? .none : .unknown
    }
}

// MARK: - Implementation

/// A repository's tags (plan `code-navigation.md`, tag selection
/// 2026-12-09), mirroring Branches: searchable, newest first, each with its
/// commit's title and date (or short SHA), a Release badge when the host says
/// and a CI dot for the first tags (the capped `commitStatuses` lookup
/// Branches uses). Picking a tag sets the repository home's ref
/// (`CodeRefSelection`). Loaded on demand, in memory only.
@MainActor
final class CodeTagsViewModel: CodeTagsViewModelProtocol {

    @Published var uiState: CodeTagsUiState

    private let selection: CodeRefSelection
    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking
    private var cancellables = Set<AnyCancellable>()
    /// The reload after a tag or release was created (tests await it).
    private(set) var reloadTask: Task<Void, Never>?

    init(
        repository: CodeRepository,
        account: AccountModel,
        selection: CodeRefSelection,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        notificationCenter: NotificationCenter = .default
    ) {
        self.selection = selection
        self.keychain = keychain
        self.analytics = analytics
        self.providers = providers ?? BackendEnvironment.codeHostProviders
        self.uiState = CodeTagsUiState(repository: repository, account: account, selectedTag: selection.tag)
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
        analytics.track(.action(.refresh, on: .codeTags, result: uiState.error == nil ? .success : .failure))
    }

    func select(_ tag: CodeTag) {
        uiState.selectedTag = tag.name
        selection.select(.tag(tag.name))
    }

    // MARK: - Loading

    private func performLoad() async {
        let repository = uiState.repository
        guard let browser = providers.makeBrowser(for: uiState.account, keychain: keychain) else {
            uiState.error = CodeBrowsingCopy.noCredentials
            uiState.hasLoaded = true
            return
        }
        uiState.isLoading = true
        defer {
            uiState.isLoading = false
            uiState.hasLoaded = true
        }
        let tags: [CodeTag]
        do {
            tags = try await browser.tagList(in: repository)
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[CodeTags] Tags failed: \(codeHostError.category, privacy: .public)")
            uiState.error = codeHostError.message(host: repository.host)
            return
        }
        uiState.tags = tags
        uiState.error = nil
        await loadStatuses(browser: browser, tags: tags)
    }

    /// The CI of the first tags' commits, from one best-effort lookup (per
    /// commit, capped); a failure leaves the dots out.
    private func loadStatuses(browser: any CodeHostBrowsing, tags: [CodeTag]) async {
        let looked = tags.filter { $0.commitSHA != nil }.prefix(CodeHostBrowsingLimits.commitStatusLookups)
        var seen = Set<String>()
        let shas = looked.compactMap(\.commitSHA).filter { seen.insert($0).inserted }
        guard !shas.isEmpty else { return }
        let repository = uiState.repository
        guard let byCommit = try? await browser.commitStatuses(for: shas, branch: nil, in: repository) else { return }
        var statuses: [String: CodePipelineStatus] = [:]
        for tag in looked {
            if let sha = tag.commitSHA, let status = byCommit[sha] {
                statuses[tag.name] = status
            }
        }
        uiState.statuses = statuses
        uiState.checkedTags = Set(looked.map(\.name))
    }
}
