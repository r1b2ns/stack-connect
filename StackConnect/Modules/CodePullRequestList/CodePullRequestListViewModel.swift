import Combine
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
    /// A filter chip was picked (tracked).
    func setFilter(_ filter: CodePullRequestFilter)
}

// MARK: - Filter

/// The pull request list's chips (PR list board). Raw values are the
/// analytics `kind`.
enum CodePullRequestFilter: String, CaseIterable, Hashable {
    case all
    /// The token's user is asked to review and hasn't yet
    /// (`CodePullRequest.awaitsReview(from:)`, or the review state says so).
    case toReview = "to_review"
    /// Opened by the token's user.
    case mine
    /// Merged or closed lately (`CodeClosedPullRequestReading`, one page).
    case closed
}

// MARK: - UiState

struct CodePullRequestListUiState {
    let repository: CodeRepository
    let account: AccountModel
    /// Pull request reviews are on (`allowsCodePullRequestReviews`): filters,
    /// review states and CI dots. Off: the plain list, as before. Follows
    /// the flag live (`FeatureFlagsStore.changes`).
    var reviewsEnabled: Bool
    /// Newest first.
    var pullRequests: [CodePullRequest] = []
    /// Merged or closed lately, newest first (the Closed chip); read best
    /// effort beside the open ones.
    var closedPullRequests: [CodePullRequest] = []
    /// The host answered the closed list (the Closed chip shows then).
    var hasClosedList = false
    /// Who the token belongs to; `nil` when unknown (no filters then).
    var user: CodeHostUser?
    var filter: CodePullRequestFilter = .all
    /// The review state of the first pull requests, by number (best
    /// effort; missing ones show no badge).
    var reviewSummaries: [Int: CodePullRequestReviewSummary] = [:]
    /// The CI of the head commits looked up, by SHA (best effort, capped).
    var statuses: [String: CodePipelineStatus] = [:]
    /// Head SHAs whose CI was looked up (no run ⇒ a grey dot).
    var checkedSHAs: Set<String> = []
    var isLoading = false
    var hasLoaded = false
    var error: String?

    init(repository: CodeRepository, account: AccountModel, reviewsEnabled: Bool) {
        self.repository = repository
        self.account = account
        self.reviewsEnabled = reviewsEnabled
    }

    /// The chips to show: none without pull request reviews or without the
    /// token's user (To Review and Mine can't be told then), and To Review
    /// only when the host said who is asked.
    var availableFilters: [CodePullRequestFilter] {
        guard reviewsEnabled, user != nil else { return [] }
        let knowsReviewers = pullRequests.contains { $0.requestedReviewers != nil } || !reviewSummaries.isEmpty
        let open: [CodePullRequestFilter] = knowsReviewers ? [.all, .toReview, .mine] : [.all, .mine]
        return hasClosedList ? open + [.closed] : open
    }

    var visiblePullRequests: [CodePullRequest] {
        filter == .closed ? closedPullRequests : pullRequests.filter { includes($0, in: filter) }
    }

    func includes(_ pull: CodePullRequest, in filter: CodePullRequestFilter) -> Bool {
        switch filter {
        case .all:      return true
        case .toReview: return awaitsReview(pull)
        case .mine:     return isMine(pull)
        case .closed:   return pull.closure != nil
        }
    }

    /// The token's user is asked to review `pull` and hasn't yet.
    func awaitsReview(_ pull: CodePullRequest) -> Bool {
        if reviewSummaries[pull.number]?.awaitsViewer == true { return true }
        guard let user else { return false }
        return pull.awaitsReview(from: user)
    }

    func isMine(_ pull: CodePullRequest) -> Bool {
        user?.matches(pull.author) ?? false
    }

    var toReviewCount: Int { pullRequests.filter(awaitsReview).count }

    /// The count a chip shows (To Review only).
    func count(of filter: CodePullRequestFilter) -> Int? {
        filter == .toReview ? toReviewCount : nil
    }

    /// The row's badge; `nil` while unknown.
    func reviewState(of pull: CodePullRequest) -> CodePullRequestReviewSummary.State? {
        guard reviewsEnabled, pull.closure == nil else { return nil }
        return reviewSummaries[pull.number]?.state
    }

    /// The row's CI dot; `nil` (no slot) until any head was looked up.
    func ci(of pull: CodePullRequest) -> CodeCommitCIState? {
        guard reviewsEnabled, pull.closure == nil, !checkedSHAs.isEmpty else { return nil }
        guard let sha = pull.headSHA else { return .unknown }
        if let status = statuses[sha] { return .status(status) }
        return checkedSHAs.contains(sha) ? CodeCommitCIState.none : .unknown
    }
}

// MARK: - Implementation

/// A repository's open pull / merge requests (plan `code-navigation.md`,
/// phase 2), the repository home's Pull Requests row. With pull request
/// reviews (plan `pull-request-reviews.md`, phase 2, on with
/// `codeBrowsing`) each row opens the pull request detail, and the list gains
/// the filters All / To Review / Mine, a review state per row
/// (`reviewSummaries`, first `CodePullRequestReviewLimits.summaries`) and
/// the head commit's CI dot (first `CodeHostBrowsingLimits.commitStatusLookups`),
/// both loaded best effort after the list. In memory only.
@MainActor
final class CodePullRequestListViewModel: CodePullRequestListViewModelProtocol {

    @Published private(set) var uiState: CodePullRequestListUiState

    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking
    private var mergedObserver: AnyCancellable?
    private var flagObserver: AnyCancellable?
    private let featureFlags: FeatureFlags

    init(
        repository: CodeRepository,
        account: AccountModel,
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        featureFlags: FeatureFlags = .shared,
        notificationCenter: NotificationCenter = .default,
        flagChanges: AnyPublisher<Void, Never>? = nil
    ) {
        self.uiState = CodePullRequestListUiState(repository: repository, account: account,
                                                  reviewsEnabled: featureFlags.allowsCodePullRequestReviews)
        self.storage = storage ?? SwiftDataStorable.shared
        self.keychain = keychain
        self.analytics = analytics
        self.providers = providers ?? BackendEnvironment.codeHostProviders
        self.featureFlags = featureFlags
        // Remote Config changed `codeBrowsing`: filters, badges and dots
        // follow on the open list.
        flagObserver = (flagChanges ?? FeatureFlagsStore.shared.changes)
            .sink { [weak self] in self?.applyFeatureFlags() }
        // A pull request merged from its detail leaves the list at once.
        mergedObserver = notificationCenter.publisher(for: .codePullRequestMerged)
            .compactMap(CodePullRequestMergedEvent.init)
            .receive(on: RunLoop.main)
            .sink { [weak self] event in
                MainActor.assumeIsolated { self?.didMerge(event) }
            }
    }

    /// Follows a flag change: OFF drops the filters (back to All) and the
    /// review badges; ON reloads a loaded list to fetch them.
    func applyFeatureFlags() {
        let enabled = featureFlags.allowsCodePullRequestReviews
        guard enabled != uiState.reviewsEnabled else { return }
        uiState.reviewsEnabled = enabled
        if enabled {
            guard uiState.hasLoaded, !uiState.isLoading else { return }
            Task { await performLoad() }
        } else {
            uiState.filter = .all
        }
    }

    /// `event`'s pull request, if it's this list's, is no longer open.
    func didMerge(_ event: CodePullRequestMergedEvent) {
        guard event.accountId == uiState.account.id, event.repositoryId == uiState.repository.id else { return }
        if var merged = uiState.pullRequests.first(where: { $0.number == event.number }), uiState.hasClosedList {
            merged.closure = .merged
            merged.closedAt = Date()
            uiState.closedPullRequests.removeAll { $0.number == event.number }
            uiState.closedPullRequests.insert(merged, at: 0)
        }
        uiState.pullRequests.removeAll { $0.number == event.number }
        uiState.reviewSummaries[event.number] = nil
    }

    func load() async {
        guard !uiState.hasLoaded, !uiState.isLoading else { return }
        await performLoad()
    }

    func refresh() async {
        await performLoad()
        analytics.track(.action(.refresh, on: .codePullRequests, result: uiState.error == nil ? .success : .failure))
    }

    func setFilter(_ filter: CodePullRequestFilter) {
        guard filter != uiState.filter else { return }
        uiState.filter = filter
        analytics.track(.buttonTap(.pullRequestFilter, on: .codePullRequests,
                                   parameters: [AnalyticsParameterKey.kind: .string(filter.rawValue)]))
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
        let pulls: [CodePullRequest]
        do {
            pulls = try await provider.openPullRequests(in: repository)
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[CodePullRequestList] Pull requests failed: \(codeHostError.category, privacy: .public)")
            uiState.error = codeHostError.message(host: repository.host)
            return
        }
        uiState.pullRequests = pulls
        uiState.error = nil
        guard uiState.reviewsEnabled else { return }

        if uiState.user == nil {
            uiState.user = await CodeHostTokenUser.load(account: uiState.account, storage: storage, keychain: keychain,
                                                        providers: providers)
        }
        async let closed = Self.closedPullRequests(in: repository, reader: provider as? any CodeClosedPullRequestReading)
        await loadReviewStates(of: pulls)
        if let closed = await closed {
            uiState.closedPullRequests = closed
            uiState.hasClosedList = true
        }
        if !uiState.availableFilters.contains(uiState.filter) {
            uiState.filter = .all
        }
    }

    /// The review states and the head commits' CI, side by side, best
    /// effort: a failure leaves the badges / dots out.
    private func loadReviewStates(of pulls: [CodePullRequest]) async {
        let repository = uiState.repository
        let viewer = uiState.user
        let reader = providers.makePullRequestReader(for: uiState.account, keychain: keychain)
        let browser = providers.makeBrowser(for: uiState.account, keychain: keychain)
        let shas = Array(pulls.compactMap(\.headSHA).prefix(CodeHostBrowsingLimits.commitStatusLookups))

        async let summaries = Self.reviewSummaries(of: pulls, in: repository, viewer: viewer, reader: reader)
        async let statuses = Self.statuses(of: shas, in: repository, browser: browser)

        uiState.reviewSummaries = await summaries
        // No head with CI at all (the host's lookup doesn't see these
        // commits): no dots rather than a grey dot on every row.
        if let statuses = await statuses, !statuses.isEmpty {
            uiState.statuses = statuses
            uiState.checkedSHAs = Set(shas)
        } else {
            uiState.statuses = [:]
            uiState.checkedSHAs = []
        }
    }

    nonisolated private static func reviewSummaries(of pulls: [CodePullRequest], in repository: CodeRepository, viewer: CodeHostUser?,
                                                    reader: (any CodePullRequestReading)?) async -> [Int: CodePullRequestReviewSummary] {
        guard let reader, !pulls.isEmpty else { return [:] }
        return await reader.reviewSummaries(for: pulls, in: repository, viewer: viewer)
    }

    /// The Closed chip's list; `nil` when the host can't say or the read
    /// failed (no chip then).
    nonisolated private static func closedPullRequests(in repository: CodeRepository,
                                                       reader: (any CodeClosedPullRequestReading)?) async -> [CodePullRequest]? {
        guard let reader else { return nil }
        do {
            return try await reader.recentlyClosedPullRequests(in: repository)
        } catch {
            Log.print.error("[CodePullRequestList] Closed pull requests failed: \(CodeHostError.from(error).category, privacy: .public)")
            return nil
        }
    }

    /// `nil` when not looked up (no browser, no SHA) or the lookup failed.
    nonisolated private static func statuses(of shas: [String], in repository: CodeRepository,
                                             browser: (any CodeHostBrowsing)?) async -> [String: CodePipelineStatus]? {
        guard let browser, !shas.isEmpty else { return nil }
        return try? await browser.commitStatuses(for: shas, branch: nil, in: repository)
    }
}
