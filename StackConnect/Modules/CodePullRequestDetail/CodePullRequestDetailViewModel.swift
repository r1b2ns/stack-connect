import Combine
import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol CodePullRequestDetailViewModelProtocol: ObservableObject {
    var uiState: CodePullRequestDetailUiState { get }
    /// First appearance only: the detail, then its checks, reviewers and
    /// conversation side by side. The first load also remembers this
    /// opening (the comments written after the previous one are "new").
    func load() async
    /// Pull to refresh (and Retry): everything again, tracked.
    func refresh() async
    /// A segment was picked (tracked).
    func selectTab(_ tab: CodePullRequestDetailTab)
    /// The review state (files, viewed marks, pending comments, threads,
    /// the review sheet, the conversation's composer) shared with the files
    /// and diff screens; `nil` until the detail is read. Its changes are
    /// this view model's (the detail's Review bar, sheet and composer).
    var review: CodePullRequestReviewViewModel? { get }
    /// The merge sheet's state (phase 5), kept current with the detail,
    /// its checks and reviewers; `nil` until the detail is read. Its
    /// changes are this view model's (the Merge button and sheet).
    var merge: CodePullRequestMergeViewModel? { get }
    /// The conversation was scrolled to the focused comment
    /// (`uiState.focusedItemId`): it isn't scrolled to again.
    func focusDidScroll()
    /// The review sheet opened on arrival (`uiState.opensReviewOnArrival`):
    /// it doesn't open again.
    func reviewDidOpenOnArrival()
}

// MARK: - Focus

/// How the detail opens from the Feed (plan `code-repositories-and-feed.md`,
/// tap map): on the Conversation tab scrolled to a comment (a comment, a
/// mention), or with the review sheet open (review requested).
struct CodePullRequestDetailFocus: Hashable, Sendable {
    /// The comment to scroll to (`CodeReviewComment.id`).
    var commentId: String?
    /// The review sheet opens once the pull request can be reviewed.
    var opensReview = false

    static let none = CodePullRequestDetailFocus()
}

// MARK: - Tabs

/// The detail's segments (PR detail board). Raw values are the analytics
/// `tab`.
enum CodePullRequestDetailTab: String, CaseIterable, Hashable {
    case overview
    case conversation
}

// MARK: - Conversation item

/// One comment of the conversation, flattened from its thread (PR detail
/// board: one card per comment, oldest first, the file and line of a line
/// thread on each of its comments).
struct CodePullRequestConversationItem: Identifiable, Hashable {
    let comment: CodeReviewComment
    let threadId: String
    let kind: CodeReviewThreadKind
    /// Where a line thread sits; `nil` for the other kinds.
    let position: CodeReviewLinePosition?
    /// A reply (not the thread's first comment).
    let isReply: Bool
    let isOutdated: Bool
    /// The thread is resolved (shown on its first comment).
    let isResolved: Bool

    var id: String { "\(threadId)|\(comment.id)" }

    /// The verdict badge: a review's verdict, never "Pending".
    var verdict: CodeReviewVerdict? {
        guard let verdict = comment.verdict, verdict != .pending else { return nil }
        return verdict
    }

    /// "CodeTagsView.swift" and its line, for a line thread.
    var fileName: String? {
        position.map { ($0.path as NSString).lastPathComponent }
    }

    /// `threads` as one list of comments, oldest first (comments without a
    /// date keep their place at the top, in thread order).
    static func items(of threads: [CodeReviewThread]) -> [CodePullRequestConversationItem] {
        var items: [(item: CodePullRequestConversationItem, order: Int)] = []
        for thread in threads {
            for (index, comment) in thread.comments.enumerated() {
                let item = CodePullRequestConversationItem(
                    comment: comment, threadId: thread.id, kind: thread.kind, position: thread.position,
                    isReply: index > 0, isOutdated: thread.isOutdated, isResolved: index == 0 && thread.isResolved == true
                )
                items.append((item, items.count))
            }
        }
        return items
            .sorted { ($0.item.comment.createdAt ?? .distantPast, $0.order) < ($1.item.comment.createdAt ?? .distantPast, $1.order) }
            .map(\.item)
    }
}

// MARK: - Checks

/// What reading a pull request's checks found.
enum CodePullRequestChecksRead: Equatable {
    case checks(CodeCommitChecks)
    /// Every lookup answered and found nothing: the pull request has no
    /// check at all.
    case empty
    /// A lookup failed (or there was nothing to look up with).
    case unknown

    var checks: CodeCommitChecks? {
        if case .checks(let checks) = self { return checks }
        return nil
    }
}

// MARK: - UiState

struct CodePullRequestDetailUiState {
    let repository: CodeRepository
    let account: AccountModel
    /// The row (or Today card) the pull request was opened from: the
    /// header shows it until the detail arrives.
    let pull: CodePullRequest
    var detail: CodePullRequestDetail?
    /// Viewer first; `nil` while unknown (not loaded, failed: no card).
    var reviewers: [CodePullRequestReviewer]?
    /// Oldest first; `nil` until loaded.
    var threads: [CodeReviewThread]?
    /// The conversation couldn't be read (shown in its tab).
    var conversationError: String?
    /// `nil` while unknown (not looked up, no run, lookup failed): no card.
    var checks: CodeCommitChecks?
    /// The host answered and the pull request has no check at all (the
    /// merge sheet says so instead of "no required check is failing").
    var hasNoChecks = false
    var tab: CodePullRequestDetailTab = .overview
    /// When the pull request was opened before this time (the detail or
    /// Today's comments screen); `nil` the first time (no divider then).
    var previousVisit: Date?
    var isLoading = false
    var hasLoaded = false
    /// The pull request itself couldn't be read.
    var error: String?
    /// The comment to scroll to once the conversation is read (Feed); `nil`
    /// once scrolled.
    var focusCommentId: String?
    /// The review sheet opens once the pull request can be reviewed (Feed:
    /// review requested); `false` once opened.
    var opensReviewOnArrival = false

    init(repository: CodeRepository, account: AccountModel, pull: CodePullRequest, focus: CodePullRequestDetailFocus = .none) {
        self.repository = repository
        self.account = account
        self.pull = pull
        self.focusCommentId = focus.commentId
        self.opensReviewOnArrival = focus.opensReview
        if focus.commentId != nil { tab = .conversation }
    }

    /// The conversation item of the focused comment, once read.
    var focusedItemId: String? {
        guard let focusCommentId else { return nil }
        return conversation.first { $0.comment.id == focusCommentId }?.id
    }

    var number: Int { pull.number }
    /// "#48" or "!48".
    var reference: String { repository.host.pullRequestReference(number) }
    var title: String { detail?.title ?? pull.title }
    var author: String? { detail?.authorDisplayName ?? detail?.author ?? pull.author }
    var createdAt: Date? { detail?.createdAt ?? pull.createdAt }
    var state: CodePullRequestState { detail?.state ?? (pull.isDraft ? .draft : .open) }
    var sourceBranch: String? { detail?.sourceBranch ?? pull.sourceBranch }
    var targetBranch: String? { detail?.targetBranch ?? pull.targetBranch }
    var headSHA: String? { detail?.headSHA ?? pull.headSHA }
    /// `nil` until the detail arrives; empty when the pull request has none.
    var body: String? { detail.map { $0.body.trimmingCharacters(in: .whitespacesAndNewlines) } }
    var webURL: URL? { CodeHostWebURL.sanitized(detail?.webURL ?? pull.webURL) }

    var conversation: [CodePullRequestConversationItem] {
        CodePullRequestConversationItem.items(of: threads ?? [])
    }

    /// The tab's count; `nil` until the conversation is read.
    var conversationCount: Int? { threads.map { $0.reduce(0) { $0 + $1.comments.count } } }

    /// The first comment someone else wrote after the previous visit, where
    /// the "New since your last visit" divider goes; `nil` on a first visit
    /// or when nothing is new. The token's user's own comments are never new.
    var firstNewItemId: String? {
        guard let previousVisit else { return nil }
        return conversation.first { item in
            !item.comment.isViewer && (item.comment.createdAt ?? .distantPast) > previousVisit
        }?.id
    }

    /// Where a tap on the checks card goes: the run detail for one run, the
    /// Runs list of the head commit for several, else (only a status is
    /// known) the pull request on its host.
    var checksDestination: CodeCommitChecksDestination? { checks?.destination(webURL: webURL) }

    /// The Runs list's scope for several checks: the runs of the head
    /// commit, whatever their ref (GitLab merge request pipelines run on
    /// `refs/merge-requests/…`, not on the source branch).
    var runsScope: CodeRunsScope { CodeRunsScope(commitSHA: headSHA) }
}

// MARK: - Implementation

/// One pull / merge request (plan `pull-request-reviews.md`, phase 2, PR
/// detail board): the header (title, state, author, branches), Overview
/// (changed files, checks, reviewers, description) and Conversation (general
/// comments, review summaries and line threads, oldest first, with a "New
/// since your last visit" divider). Its `review` (phase 3) carries the
/// files, viewed marks, pending comments and line comments to the files and
/// diff screens, and sends its threads back here; it also sends the review
/// (phase 4), after which the pull request is read again here (your
/// verdict, the new threads). Its `merge` (phase 5) is the merge sheet;
/// once merged the pull request is read again here (Merged, no bar).
/// Loaded on demand, in memory only (the last opening is
/// remembered with `PullRequestCommentsReadStore`, shared with Today's
/// comments screen).
@MainActor
final class CodePullRequestDetailViewModel: CodePullRequestDetailViewModelProtocol {

    @Published private(set) var uiState: CodePullRequestDetailUiState

    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking
    private let readStore: PullRequestCommentsReadStoring
    private let draftStore: CodeReviewDraftStoring
    private let accessCache: CodeHostWriteAccessCache?
    private let now: () -> Date
    private var reader: (any CodePullRequestReading)?
    private var viewer: CodeHostUser?
    /// The previous opening, read once (a reload keeps the same "new").
    private var hasMarkedOpening = false
    private(set) var review: CodePullRequestReviewViewModel?
    /// The review state's changes, forwarded to this view model's
    /// observers.
    private var reviewChanges: AnyCancellable?
    private(set) var merge: CodePullRequestMergeViewModel?
    private var mergeChanges: AnyCancellable?
    private let notificationCenter: NotificationCenter

    init(
        pull: CodePullRequest,
        repository: CodeRepository,
        account: AccountModel,
        focus: CodePullRequestDetailFocus = .none,
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        readStore: PullRequestCommentsReadStoring? = nil,
        draftStore: CodeReviewDraftStoring? = nil,
        accessCache: CodeHostWriteAccessCache? = nil,
        notificationCenter: NotificationCenter = .default,
        now: @escaping () -> Date = Date.init
    ) {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.uiState = CodePullRequestDetailUiState(repository: repository, account: account, pull: pull, focus: focus)
        self.storage = storage
        self.keychain = keychain
        self.analytics = analytics
        self.providers = providers ?? BackendEnvironment.codeHostProviders
        self.readStore = readStore ?? PullRequestCommentsReadStore(storage: storage)
        self.draftStore = draftStore ?? CodeReviewDraftStore(storage: storage)
        self.accessCache = accessCache
        self.notificationCenter = notificationCenter
        self.now = now
    }

    func load() async {
        guard !uiState.hasLoaded, !uiState.isLoading else { return }
        await performLoad()
    }

    func refresh() async {
        await performLoad()
        analytics.track(.action(.refresh, on: .codePullRequestDetail, result: uiState.error == nil ? .success : .failure))
    }

    func focusDidScroll() {
        uiState.focusCommentId = nil
    }

    func reviewDidOpenOnArrival() {
        uiState.opensReviewOnArrival = false
    }

    func selectTab(_ tab: CodePullRequestDetailTab) {
        guard tab != uiState.tab else { return }
        uiState.tab = tab
        analytics.track(.buttonTap(.pullRequestTab, on: .codePullRequestDetail,
                                   parameters: [AnalyticsParameterKey.tab: .string(tab.rawValue)]))
    }

    // MARK: - Loading

    private func performLoad() async {
        await markOpening()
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
        if viewer == nil {
            viewer = await CodeHostTokenUser.load(account: uiState.account, storage: storage, keychain: keychain, providers: providers)
        }
        let repository = uiState.repository
        let detail: CodePullRequestDetail
        do {
            detail = try await reader.pullRequestDetail(number: uiState.number, in: repository, viewer: viewer)
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[CodePullRequestDetail] Pull request failed: \(codeHostError.category, privacy: .public)")
            uiState.error = codeHostError.message(host: repository.host)
            return
        }
        // The review state first: the Files row needs it once the detail shows.
        await updateReview(with: detail)
        updateMerge(with: detail)
        uiState.detail = detail
        uiState.error = nil

        let viewer = viewer
        let browser = providers.makeBrowser(for: uiState.account, keychain: keychain)
        async let checks = Self.checks(of: detail, in: repository, reader: reader, browser: browser)
        async let reviewers = Self.reviewers(of: detail, in: repository, viewer: viewer, reader: reader)
        async let conversation = Self.conversation(of: detail, in: repository, viewer: viewer, reader: reader)

        let checksRead = await checks
        uiState.checks = checksRead.checks
        uiState.hasNoChecks = checksRead == .empty
        if let reviewers = await reviewers {
            uiState.reviewers = reviewers
        }
        merge?.update(checks: uiState.checks, hasNoChecks: uiState.hasNoChecks, reviewers: uiState.reviewers)
        switch await conversation {
        case .success(let threads):
            uiState.threads = threads
            uiState.conversationError = nil
            review?.setThreads(threads)
        case .failure(let error):
            Log.print.error("[CodePullRequestDetail] Conversation failed: \(error.category, privacy: .public)")
            uiState.conversationError = error.message(host: repository.host)
        }
    }

    /// The review state of `detail`: made on the first read, updated after
    /// (a new head starts the viewed marks over).
    private func updateReview(with detail: CodePullRequestDetail) async {
        if let review {
            await review.update(detail: detail)
            return
        }
        let review = CodePullRequestReviewViewModel(
            detail: detail, repository: uiState.repository, account: uiState.account, threads: uiState.threads,
            draftStore: draftStore, keychain: keychain, analytics: analytics, providers: providers, accessCache: accessCache
        )
        review.onThreadsChange = { [weak self] threads in
            self?.uiState.threads = threads
            self?.uiState.conversationError = nil
        }
        // A review sent (or a moved head): the pull request, its reviewers
        // (your verdict) and its conversation again.
        review.onReviewSubmitted = { [weak self] in
            await self?.performLoad()
        }
        reviewChanges = review.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        self.review = review
        // The Review button counts the pending comments before the files
        // are read.
        await review.loadPendingReview()
    }

    /// The merge sheet's state of `detail`: made on the first read, updated
    /// after (blocks, head, methods).
    private func updateMerge(with detail: CodePullRequestDetail) {
        if let merge {
            merge.update(detail: detail)
            return
        }
        let merge = CodePullRequestMergeViewModel(
            detail: detail, repository: uiState.repository, account: uiState.account, keychain: keychain, analytics: analytics,
            providers: providers, accessCache: accessCache, notificationCenter: notificationCenter
        )
        // Merged (or the head moved): the pull request read again.
        merge.onReloadPullRequest = { [weak self] in
            await self?.performLoad()
        }
        mergeChanges = merge.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        self.merge = merge
    }

    /// Remembers this opening once, keeping the previous one for the "New"
    /// divider.
    private func markOpening() async {
        guard !hasMarkedOpening else { return }
        hasMarkedOpening = true
        let key = TodayPullRequestTarget.readKey(accountId: uiState.account.id, repository: uiState.repository, number: uiState.number)
        uiState.previousVisit = await readStore.lastOpened(key)
        await readStore.markOpened(key, at: now())
    }

    /// The pull request's checks, best effort: the latest run of each
    /// workflow (by name); without a run, the head commit's combined status
    /// alone; `.empty` when every lookup answered and found nothing,
    /// `.unknown` when one failed (or there was nothing to look up with).
    nonisolated static func checks(of detail: CodePullRequestDetail, in repository: CodeRepository,
                                   reader: any CodePullRequestReading, browser: (any CodeHostBrowsing)?) async -> CodePullRequestChecksRead {
        let runs = try? await reader.checks(of: detail, in: repository)
        if let runs, !runs.isEmpty {
            let sorted = runs.sorted { ($0.name ?? "").localizedStandardCompare($1.name ?? "") == .orderedAscending }
            if let status = CodePipelineStatus.combined(sorted.map(\.status)) {
                return .checks(CodeCommitChecks(runs: sorted, status: status))
            }
        }
        guard let sha = detail.headSHA, let browser,
              let statuses = try? await browser.commitStatuses(for: [sha], branch: nil, in: repository) else {
            return .unknown
        }
        if let status = statuses[sha] {
            return .checks(CodeCommitChecks(runs: [], status: status))
        }
        // Both answered: no run and no status on the head.
        return runs?.isEmpty == true ? .empty : .unknown
    }

    /// Viewer first; `nil` when they couldn't be read.
    nonisolated static func reviewers(of detail: CodePullRequestDetail, in repository: CodeRepository, viewer: CodeHostUser?,
                                      reader: any CodePullRequestReading) async -> [CodePullRequestReviewer]? {
        do {
            let reviewers = try await reader.reviewers(of: detail, in: repository, viewer: viewer)
            return reviewers.filter(\.isViewer) + reviewers.filter { !$0.isViewer }
        } catch {
            Log.print.error("[CodePullRequestDetail] Reviewers failed: \(CodeHostError.from(error).category, privacy: .public)")
            return nil
        }
    }

    nonisolated static func conversation(of detail: CodePullRequestDetail, in repository: CodeRepository, viewer: CodeHostUser?,
                                         reader: any CodePullRequestReading) async -> Result<[CodeReviewThread], CodeHostError> {
        do {
            return .success(try await reader.conversation(of: detail, in: repository, viewer: viewer))
        } catch {
            return .failure(CodeHostError.from(error))
        }
    }

    private func makeReader() -> (any CodePullRequestReading)? {
        if let reader { return reader }
        reader = providers.makePullRequestReader(for: uiState.account, keychain: keychain)
        return reader
    }
}
