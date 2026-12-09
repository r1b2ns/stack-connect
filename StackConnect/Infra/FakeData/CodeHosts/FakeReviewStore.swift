#if DEBUG
import Foundation

/// The pull request reviews of the fake data mode, kept in memory for the
/// session (plan `pull-request-reviews.md`, like `FakeCIWriteStore`):
/// submitted reviews (the verdict becomes your reviewer state, line comments
/// become threads, the summary a review comment), single line comments,
/// replies, general comments and merges (a merged pull request leaves the
/// open list and reads as merged).
actor FakeReviewStore {

    static let shared = FakeReviewStore()

    struct Key: Hashable, Sendable {
        let host: CodeHostKind
        let repositoryId: String
        let number: Int
    }

    struct Merge: Sendable {
        let options: CodeMergeOptions
        let at: Date
    }

    private var verdicts: [Key: CodeReviewVerdict] = [:]
    private var threads: [Key: [CodeReviewThread]] = [:]
    /// Replies by thread id.
    private var replies: [Key: [String: [CodeReviewComment]]] = [:]
    private var merges: [Key: Merge] = [:]
    private var counter = 0
    private let now: @Sendable () -> Date

    init(now: @escaping @Sendable () -> Date = { Date() }) {
        self.now = now
    }

    /// Forgets everything (tests).
    func reset() {
        verdicts = [:]
        threads = [:]
        replies = [:]
        merges = [:]
        counter = 0
    }

    private func nextId(_ prefix: String) -> String {
        counter += 1
        return "\(prefix)-session-\(counter)"
    }

    // MARK: - Recording

    /// A submitted review: each line comment a thread, the summary a review
    /// comment with the verdict, the verdict your reviewer state.
    func recordReview(_ submission: CodeReviewSubmission, key: Key, viewer: CodeHostUser) {
        let date = now()
        let verdict: CodeReviewVerdict
        switch submission.verdict {
        case .comment:        verdict = .commented
        case .approve:        verdict = .approved
        case .requestChanges: verdict = .changesRequested
        }
        if verdicts[key] != .approved || verdict != .commented {
            verdicts[key] = verdict
        }
        for comment in submission.comments {
            let id = nextId("thread")
            threads[key, default: []].append(CodeReviewThread(
                id: id, kind: .line, position: comment.position,
                comments: [CodeReviewComment(id: id, author: viewer.login, body: comment.body, createdAt: date, isViewer: true)],
                isResolved: key.host == .github ? nil : false, canReply: true
            ))
        }
        if submission.trimmedSummary != nil || submission.verdict != .comment {
            let id = nextId("review")
            threads[key, default: []].append(CodeReviewThread(
                id: id, kind: key.host == .github ? .review : .general, position: nil,
                comments: [CodeReviewComment(id: id, author: viewer.login, body: submission.trimmedSummary ?? "", createdAt: date,
                                             verdict: verdict, isViewer: true)],
                isResolved: nil, canReply: key.host != .github
            ))
        }
    }

    /// A single line comment or a general comment: a new thread, returned.
    func addThread(_ body: String, position: CodeReviewLinePosition?, key: Key, viewer: CodeHostUser) -> CodeReviewThread {
        let id = nextId(position == nil ? "comment" : "thread")
        let thread = CodeReviewThread(
            id: id, kind: position == nil ? .general : .line, position: position,
            comments: [CodeReviewComment(id: id, author: viewer.login, body: body, createdAt: now(), isViewer: true)],
            isResolved: key.host == .github ? nil : false,
            canReply: position != nil || key.host != .github
        )
        threads[key, default: []].append(thread)
        return thread
    }

    func addReply(_ body: String, to threadId: String, key: Key, viewer: CodeHostUser) -> CodeReviewComment {
        let comment = CodeReviewComment(id: nextId("reply"), author: viewer.login, body: body, createdAt: now(), isViewer: true)
        replies[key, default: [:]][threadId, default: []].append(comment)
        return comment
    }

    func recordMerge(_ options: CodeMergeOptions, key: Key) {
        merges[key] = Merge(options: options, at: now())
    }

    // MARK: - Reading

    func isMerged(_ key: Key) -> Bool {
        merges[key] != nil
    }

    func merge(of key: Key) -> Merge? {
        merges[key]
    }

    /// The numbers merged this session in a repository.
    func mergedNumbers(host: CodeHostKind, repositoryId: String) -> Set<Int> {
        Set(merges.keys.filter { $0.host == host && $0.repositoryId == repositoryId }.map(\.number))
    }

    /// Your verdict this session, when you reviewed.
    func verdict(of key: Key) -> CodeReviewVerdict? {
        verdicts[key]
    }

    /// `base` with this session's threads after it and the replies in
    /// their threads, oldest first.
    func threads(_ base: [CodeReviewThread], key: Key) -> [CodeReviewThread] {
        let added = replies[key] ?? [:]
        return (base + (threads[key] ?? [])).map { thread in
            guard let more = added[thread.id] else { return thread }
            var thread = thread
            thread.comments += more
            return thread
        }
    }
}
#endif
