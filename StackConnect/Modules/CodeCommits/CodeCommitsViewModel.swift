import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol CodeCommitsViewModelProtocol: ObservableObject {
    var uiState: CodeCommitsUiState { get }
    /// First appearance only: the first page.
    func load() async
    /// Pull to refresh (and Retry): the first page again, tracked.
    func refresh() async
    /// The next page, when there is one and none is loading.
    func loadMore() async
    /// `commit` appeared: the next page when it's the last one loaded.
    func loadMoreIfNeeded(after commit: CodeCommit) async
}

// MARK: - UiState

/// The commits of one day, newest first.
struct CodeCommitDay: Identifiable, Hashable {
    /// The day's start; `nil` for commits the host gave no date.
    let day: Date?
    var commits: [CodeCommit]

    /// The day and its first commit: history order isn't date order (a
    /// branch's own commits can be older than the base commits after them),
    /// so one day can come back as a second group further down. Two groups
    /// with one id made the list drop one of them.
    var id: String { "\(day.map { "\($0.timeIntervalSince1970)" } ?? "undated")|\(commits.first?.sha ?? "")" }
}

struct CodeCommitsUiState {
    let repository: CodeRepository
    let account: AccountModel
    /// Without `refs/heads/`.
    let branch: String
    /// Every page loaded, newest first.
    var commits: [CodeCommit] = [] {
        didSet { days = CodeCommitsUiState.group(commits, calendar: calendar) }
    }
    /// `commits` by day.
    private(set) var days: [CodeCommitDay] = []
    /// The CI of the commits looked up, by SHA.
    var statuses: [String: CodePipelineStatus] = [:]
    /// The SHAs whose CI was looked up (no run ⇒ a dash); the others show no
    /// mark (lookup failed or still running).
    var checkedSHAs: Set<String> = []
    /// The host's cursor for the next page; `nil` on the last page.
    var nextCursor: String?
    var isLoading = false
    var isLoadingMore = false
    var hasLoaded = false
    /// Why the first page couldn't be read.
    var error: String?
    /// Why the next page couldn't be read (the loaded ones stay).
    var loadMoreError: String?
    let calendar: Calendar

    init(repository: CodeRepository, account: AccountModel, branch: String, calendar: Calendar = .current) {
        self.repository = repository
        self.account = account
        self.branch = branch
        self.calendar = calendar
    }

    var hasMore: Bool { nextCursor != nil }

    func ci(of commit: CodeCommit) -> CodeCommitCIState {
        if let status = statuses[commit.sha] { return .status(status) }
        return checkedSHAs.contains(commit.sha) ? .none : .unknown
    }

    /// Consecutive commits of the same day together, in order. An undated
    /// commit joins the day before it (or opens an undated group).
    static func group(_ commits: [CodeCommit], calendar: Calendar) -> [CodeCommitDay] {
        var days: [CodeCommitDay] = []
        for commit in commits {
            let day = commit.date.map { calendar.startOfDay(for: $0) }
            if let last = days.indices.last, day == nil || days[last].day == day {
                days[last].commits.append(commit)
            } else {
                days.append(CodeCommitDay(day: day, commits: [commit]))
            }
        }
        return days
    }
}

// MARK: - Implementation

/// The commits of one branch (plan `code-navigation.md`, phase 2, Commits
/// board): grouped by day, paged (`CodePage.nextCursor`, more as the list
/// reaches its end), with each commit's CI looked up per page, best effort
/// (a failed lookup only leaves the marks out). In memory only.
@MainActor
final class CodeCommitsViewModel: CodeCommitsViewModelProtocol {

    @Published private(set) var uiState: CodeCommitsUiState

    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking
    private var browser: (any CodeHostBrowsing)?

    init(
        repository: CodeRepository,
        account: AccountModel,
        branch: String,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        calendar: Calendar = .current
    ) {
        self.uiState = CodeCommitsUiState(repository: repository, account: account, branch: branch, calendar: calendar)
        self.keychain = keychain
        self.analytics = analytics
        self.providers = providers ?? BackendEnvironment.codeHostProviders
    }

    func load() async {
        guard !uiState.hasLoaded, !uiState.isLoading else { return }
        await loadFirstPage()
    }

    func refresh() async {
        await loadFirstPage()
        analytics.track(.action(.refresh, on: .codeCommits, result: uiState.error == nil ? .success : .failure))
    }

    func loadMore() async {
        guard let cursor = uiState.nextCursor, !uiState.isLoadingMore, !uiState.isLoading,
              let browser = makeBrowser() else { return }
        let repository = uiState.repository
        uiState.isLoadingMore = true
        uiState.loadMoreError = nil
        defer { uiState.isLoadingMore = false }
        do {
            let page = try await browser.commits(in: repository, branch: uiState.branch, cursor: cursor)
            // A refresh meanwhile started over: this page belongs to the old list.
            guard uiState.nextCursor == cursor else { return }
            let known = Set(uiState.commits.map(\.sha))
            uiState.commits += page.items.filter { !known.contains($0.sha) }
            uiState.nextCursor = page.nextCursor
            await loadStatuses(of: page.items, browser: browser)
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[CodeCommits] Next page failed: \(codeHostError.category, privacy: .public)")
            uiState.loadMoreError = codeHostError.message(host: repository.host)
        }
    }

    func loadMoreIfNeeded(after commit: CodeCommit) async {
        guard commit.sha == uiState.commits.last?.sha, uiState.loadMoreError == nil else { return }
        await loadMore()
    }

    // MARK: - Loading

    private func loadFirstPage() async {
        let repository = uiState.repository
        guard let browser = makeBrowser() else {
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
            let page = try await browser.commits(in: repository, branch: uiState.branch, cursor: nil)
            uiState.commits = page.items
            uiState.nextCursor = page.nextCursor
            uiState.statuses = [:]
            uiState.checkedSHAs = []
            uiState.error = nil
            uiState.loadMoreError = nil
            await loadStatuses(of: page.items, browser: browser)
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[CodeCommits] Commits failed: \(codeHostError.category, privacy: .public)")
            uiState.error = codeHostError.message(host: repository.host)
        }
    }

    /// The CI of one page's commits; silent on failure.
    private func loadStatuses(of commits: [CodeCommit], browser: any CodeHostBrowsing) async {
        let shas = commits.map(\.sha)
        guard !shas.isEmpty else { return }
        let repository = uiState.repository
        guard let statuses = try? await browser.commitStatuses(for: shas, branch: uiState.branch, in: repository) else {
            Log.print.notice("[CodeCommits] CI statuses unavailable for a page")
            return
        }
        uiState.statuses.merge(statuses) { _, new in new }
        uiState.checkedSHAs.formUnion(shas)
    }

    private func makeBrowser() -> (any CodeHostBrowsing)? {
        if let browser { return browser }
        browser = providers.makeBrowser(for: uiState.account, keychain: keychain)
        return browser
    }
}
