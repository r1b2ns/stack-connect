import Foundation

/// Reading a pull / merge request in full (plan `pull-request-reviews.md`):
/// its detail (state, SHAs, mergeability, merge methods), changed files and
/// one file's diff, reviewers and their verdicts, the conversation, its
/// checks, and the review state of a list of pull requests. Read only, like
/// `CodeHostBrowsing`, which it sits beside: works with read-only tokens. The
/// three adapters (`*+PullRequests.swift`) and the fake data mode
/// (`FakeCodeHostProvider`) conform. Reached from code navigation.
///
/// Every throwing method throws `CodeHostError`.
protocol CodePullRequestReading: Sendable {
    var host: CodeHostKind { get }

    /// The pull request `number` in full. `viewer` is the token's user (the
    /// account snapshot's): it tells `isOwnedByTokenUser`; when `nil`, the
    /// adapter reads it (`currentUser()`, best effort).
    func pullRequestDetail(number: Int, in repository: CodeRepository, viewer: CodeHostUser?) async throws -> CodePullRequestDetail

    /// One page of the files `pullRequest` changes (GitHub and GitLab with
    /// each file's patch; Azure DevOps from the latest iteration, without
    /// line counts). `cursor` is the previous page's `nextCursor`.
    func changedFiles(of pullRequest: CodePullRequestDetail, in repository: CodeRepository, cursor: String?) async throws -> CodePage<CodeFileChange>

    /// The diff of one changed file: parsed from its patch (GitHub, GitLab),
    /// or computed on device from the file at the base and at the head
    /// (Azure DevOps, `CodeLineDiff`), capped in size.
    func fileDiff(of file: CodeFileChange, in pullRequest: CodePullRequestDetail, repository: CodeRepository) async throws -> CodeDiff

    /// Who is asked to review and who reviewed, with the latest verdict of
    /// each (teams included when the host lists them), the viewer marked.
    func reviewers(of pullRequest: CodePullRequestDetail, in repository: CodeRepository, viewer: CodeHostUser?) async throws -> [CodePullRequestReviewer]

    /// The conversation: general comments, review summaries and line
    /// threads with their replies, oldest first. System notes and votes are
    /// left out.
    func conversation(of pullRequest: CodePullRequestDetail, in repository: CodeRepository, viewer: CodeHostUser?) async throws -> [CodeReviewThread]

    /// The CI runs of the pull request's head (the latest per workflow,
    /// newest first): GitHub Actions runs of the head SHA, GitLab pipelines
    /// of the head SHA, Azure DevOps builds of `refs/pull/{id}/merge`.
    func checks(of pullRequest: CodePullRequestDetail, in repository: CodeRepository) async throws -> [CodePipelineRun]

    /// The review state of each pull request of a list, by number. Best
    /// effort and capped (`CodePullRequestReviewLimits.summaries`): GitHub
    /// reads each one's reviews, GitLab each one's approvals, Azure DevOps
    /// one listing. Missing numbers are unknown. Never throws.
    func reviewSummaries(for pullRequests: [CodePullRequest], in repository: CodeRepository,
                         viewer: CodeHostUser?) async -> [Int: CodePullRequestReviewSummary]
}

/// Writing a review or merging (plan `pull-request-reviews.md`): reviews with
/// line comments, single line comments, replies, general comments and the
/// merge. The app writes nothing else, whatever the scope allows. Only the
/// token's optional write permission limits it (the same permission probe as CI writes).
///
/// Every throwing method throws `CodeHostError` (a 403 is `.missingScope`:
/// "This token only reads") or `CodePullRequestWriteError` (the host refused
/// the action, own pull request, the head moved).
protocol CodePullRequestWriting: Sendable {
    var host: CodeHostKind { get }

    /// Whether the token may review and merge, when the host can tell up
    /// front: the same probe as CI writes (GitHub classic `X-OAuth-Scopes`
    /// `repo` and push access, GitLab `/personal_access_tokens/self` `api` and
    /// Developer access); Azure DevOps `.unknown`. Never throws.
    func writeAccess(to repository: CodeRepository) async -> CodeHostWriteAccess

    /// Sends a review: the pending line comments, the summary and the
    /// verdict together. Approve and Request changes on your own pull
    /// request throw `CodePullRequestWriteError.ownPullRequest` before any
    /// call. GitLab has no Request changes endpoint: the viewer's approval is
    /// revoked (when given) and the summary is published as a note saying
    /// changes are requested.
    func submitReview(_ submission: CodeReviewSubmission, on pullRequest: CodePullRequestDetail,
                      in repository: CodeRepository) async throws

    /// One line comment sent at once, outside a review ("Add single
    /// comment"); returns the new thread.
    func addComment(_ body: String, at position: CodeReviewLinePosition, on pullRequest: CodePullRequestDetail,
                    in repository: CodeRepository) async throws -> CodeReviewThread

    /// A reply to `thread` (sent at once); returns the new comment. A
    /// thread that takes no reply (`canReply` false: a GitHub general
    /// comment) is answered with a general comment instead.
    func reply(_ body: String, to thread: CodeReviewThread, on pullRequest: CodePullRequestDetail,
               in repository: CodeRepository) async throws -> CodeReviewComment

    /// A comment on the pull request itself; returns it.
    func postGeneralComment(_ body: String, on pullRequest: CodePullRequestDetail,
                            in repository: CodeRepository) async throws -> CodeReviewComment

    /// Merges with `options` (a method `pullRequest` allows). A head that
    /// moved since `options.expectedHeadSHA` throws
    /// `CodePullRequestWriteError.headChanged`.
    func merge(_ pullRequest: CodePullRequestDetail, options: CodeMergeOptions, in repository: CodeRepository) async throws
}

/// A pull request write the app or the host refused.
enum CodePullRequestWriteError: Error, Equatable, Sendable {
    /// Approve or Request changes on your own pull request (refused before
    /// any call).
    case ownPullRequest
    /// The host refused the action (400, 401 on GitLab, 405, 406, 409, 422):
    /// not mergeable, a line outside the diff, a reviewer who can't approve.
    /// `hostMessage` is the host's own words when it sent some (trimmed,
    /// capped; never logged).
    case actionRejected(hostMessage: String?)
    /// The source branch moved since the detail was read (a merge with an
    /// expected head): reload and try again.
    case headChanged
    /// A merge bypassing the rules, which this server can't do (GitHub
    /// Enterprise Server without the asynchronous merge: 404). Nothing was
    /// merged; the bypass isn't offered again this session.
    case bypassUnsupported
    /// A merge the host accepted but hadn't finished when the app stopped
    /// waiting (GitHub's asynchronous merge still `pending`): reload later.
    case mergeStillProcessing
    /// The host put the pull request in its merge queue instead of merging
    /// it (GitHub `enqueued`): not merged yet.
    case mergeQueued

    /// Fixed, non-identifying value for analytics and logs.
    var category: String {
        switch self {
        case .ownPullRequest:       return "own_pull_request"
        case .actionRejected:       return "action_rejected"
        case .headChanged:          return "head_changed"
        case .bypassUnsupported:    return "bypass_unsupported"
        case .mergeStillProcessing: return "merge_processing"
        case .mergeQueued:          return "merge_queued"
        }
    }
}

/// The caps the pull request adapters share.
enum CodePullRequestReviewLimits {
    /// Pull requests whose review state `reviewSummaries` reads one by one
    /// (GitHub reviews, GitLab approvals).
    static let summaries = 10
    /// Changed files per page (the hosts' largest page).
    static let filesPageSize = 100
    /// Pages of 100 read at most per conversation listing (reviews, review
    /// comments, issue comments, discussions, threads).
    static let conversationPages = 5
    /// The most characters of a host's refusal message kept.
    static let hostMessageLength = 300
}

extension CodePullRequestReading {

    /// The latest run of each workflow among `runs`, newest first.
    static func latestPerWorkflow(_ runs: [CodePipelineRun]) -> [CodePipelineRun] {
        var seen = Set<String>()
        return runs
            .sorted { ($0.startedAt ?? .distantPast) > ($1.startedAt ?? .distantPast) }
            .filter { seen.insert($0.workflowId ?? $0.name ?? $0.id).inserted }
    }
}

extension CodeHostUser {

    /// `name` is this user (login, display name or identity id),
    /// case-insensitively.
    func matches(_ name: String?) -> Bool {
        guard let name = name?.lowercased(), !name.isEmpty else { return false }
        return [login, displayName, id].compactMap { $0?.lowercased() }.contains(name)
    }
}

// MARK: - Factory

extension CodeHostProviderMaking {

    /// The pull request reading side of the account, or `nil` when its
    /// provider has none (the three adapters and the fake provider have).
    func makePullRequestReader(credentials: CodeHostCredentials) -> (any CodePullRequestReading)? {
        makeProvider(credentials: credentials) as? any CodePullRequestReading
    }

    /// The pull request writing side of the account, or `nil` when its
    /// provider has none.
    func makePullRequestWriter(credentials: CodeHostCredentials) -> (any CodePullRequestWriting)? {
        makeProvider(credentials: credentials) as? any CodePullRequestWriting
    }

    /// The pull request reading side of `account`, or `nil` when its
    /// credentials are gone from the Keychain.
    @MainActor
    func makePullRequestReader(for account: AccountModel, keychain: KeyStorable) -> (any CodePullRequestReading)? {
        guard let credentials = CodeHostCredentials.load(accountId: account.id, keychain: keychain) else { return nil }
        return makePullRequestReader(credentials: credentials)
    }

    /// The pull request writing side of `account`, or `nil` when its
    /// credentials are gone from the Keychain.
    @MainActor
    func makePullRequestWriter(for account: AccountModel, keychain: KeyStorable) -> (any CodePullRequestWriting)? {
        guard let credentials = CodeHostCredentials.load(accountId: account.id, keychain: keychain) else { return nil }
        return makePullRequestWriter(credentials: credentials)
    }
}
