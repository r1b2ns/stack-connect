import Foundation

// MARK: - Protocol

@MainActor
protocol PullRequestCommentsViewModelProtocol: ObservableObject {
    var uiState: PullRequestCommentsUiState { get }
    /// Reads the pull request, its comments and its checks from the stored
    /// snapshot (no network). The first load also remembers this opening:
    /// the comments written after the previous one are "new".
    func load() async
}

// MARK: - UiState

/// Where the pull request stands, from what the sync stored.
enum PullRequestCommentsStatus: Hashable {
    case open
    case draft
    case merged
}

struct PullRequestCommentsUiState {
    let target: TodayPullRequestTarget
    let account: AccountModel
    /// The stored open pull request; `nil` once it left the open list.
    var pullRequest: CodePullRequest?
    var title: String?
    /// `nil` when nothing stored says (closed, or not synced yet).
    var status: PullRequestCommentsStatus?
    /// The token's owner is asked to review it.
    var awaitsYourReview = false
    /// The latest CI run of the source branch, when the sync stored one.
    var latestRun: CodePipelineRun?
    /// Written by someone else after the previous opening (every such
    /// comment at the first), newest first. The token's user's own comments
    /// are never new.
    var newComments: [CodeComment] = []
    /// The others, newest first.
    var earlierComments: [CodeComment] = []
    /// The page "Open in …" opens: the pull request's, else a comment's,
    /// else the repository's.
    var webURL: URL?
    var hasLoaded = false

    init(target: TodayPullRequestTarget, account: AccountModel) {
        self.target = target
        self.account = account
        self.title = target.title
    }

    var repository: CodeRepository { target.repository }

    /// "#42" or "!42".
    var reference: String { repository.host.pullRequestReference(target.number) }

    var isEmpty: Bool { newComments.isEmpty && earlierComments.isEmpty }
}

// MARK: - Implementation

/// A pull / merge request's comments (plan `today.md` §8, prototype board
/// 3), read only (§11 default 4): the header (title, branches, status), its
/// checks when the source branch's latest run is stored, the comments
/// written since the previous opening, the older ones, and "Open in …".
@MainActor
final class PullRequestCommentsViewModel: PullRequestCommentsViewModelProtocol {

    @Published private(set) var uiState: PullRequestCommentsUiState

    private let storage: PersistentStorable
    private let readStore: PullRequestCommentsReadStoring
    private let now: () -> Date
    /// The previous opening, read once (a reload keeps the same "new").
    private var previousOpening: Date??

    init(
        target: TodayPullRequestTarget,
        account: AccountModel,
        storage: PersistentStorable? = nil,
        readStore: PullRequestCommentsReadStoring? = nil,
        now: @escaping () -> Date = Date.init
    ) {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.uiState = PullRequestCommentsUiState(target: target, account: account)
        self.storage = storage
        self.readStore = readStore ?? PullRequestCommentsReadStore(storage: storage)
        self.now = now
    }

    func load() async {
        let target = uiState.target
        if previousOpening == nil {
            previousOpening = .some(await readStore.lastOpened(target.readKey))
            await readStore.markOpened(target.readKey, at: now())
        }
        let snapshot = try? await storage.fetch(
            CodeHostRepositorySnapshot.self,
            id: CodeHostRepositorySnapshot.storageId(accountId: target.accountId, repositoryId: target.repository.id)
        )
        let user = (try? await storage.fetch(CodeHostAccountSnapshot.self, id: CodeHostAccountSnapshot.storageId(accountId: target.accountId)))?.user

        let pull = snapshot?.pullRequests.first { $0.number == target.number }
        let comments = (snapshot?.comments ?? [])
            .filter { $0.pullRequestNumber == target.number }
            .sorted { ($0.createdAt, $0.id) > ($1.createdAt, $1.id) }
        let mergeEvent = snapshot?.events?.first { $0.kind == .merge && $0.number == target.number }
        let since = previousOpening ?? nil

        var state = uiState
        state.pullRequest = pull
        state.title = pull?.title ?? snapshot?.pullRequestTitle(target.number) ?? target.title
        state.status = Self.status(pull: pull, merged: mergeEvent != nil)
        state.awaitsYourReview = pull.map { pull in user.map(pull.awaitsReview) ?? false } ?? false
        state.latestRun = Self.latestRun(of: pull?.sourceBranch, in: snapshot?.runs ?? [])
        let isNew = { (comment: CodeComment) -> Bool in
            guard !(user?.matches(comment.author) ?? false) else { return false }
            return since.map { comment.createdAt > $0 } ?? true
        }
        state.newComments = comments.filter(isNew)
        state.earlierComments = comments.filter { !isNew($0) }
        state.webURL = CodeHostWebURL.sanitized(pull?.webURL)
            ?? CodeHostWebURL.sanitized(mergeEvent?.webURL)
            ?? comments.lazy.compactMap { CodeHostWebURL.sanitized($0.webURL) }.first
            ?? CodeHostWebURL.sanitized(target.repository.webURL)
        state.hasLoaded = true
        uiState = state
    }

    static func status(pull: CodePullRequest?, merged: Bool) -> PullRequestCommentsStatus? {
        if merged { return .merged }
        guard let pull else { return nil }
        return pull.isDraft ? .draft : .open
    }

    /// The newest stored run of `branch`.
    static func latestRun(of branch: String?, in runs: [CodePipelineRun]) -> CodePipelineRun? {
        guard let branch else { return nil }
        return runs.filter { $0.branch == branch }
            .max { ($0.startedAt ?? .distantPast, $0.id) < ($1.startedAt ?? .distantPast, $1.id) }
    }
}
