import Foundation

/// The pending reviews of every pull request (plan `pull-request-reviews.md`):
/// line comments and the summary, by `CodePullRequestKey.storageKey`, kept on
/// the device until the review is submitted. Saved through
/// `PersistentStorable` under `code.pullRequestReviews.drafts` (the type
/// name is part of the stored key: never rename it).
struct CodeReviewDraftState: Codable, Hashable, Sendable {
    /// The most pending reviews kept; the least recently changed are dropped
    /// first.
    static let cap = 100

    private(set) var drafts: [String: CodeReviewDraft]

    init(drafts: [String: CodeReviewDraft] = [:]) {
        self.drafts = drafts
    }

    /// Stores `draft` for `key` (removes it when empty), capped.
    mutating func set(_ draft: CodeReviewDraft, for key: String) {
        guard !draft.isEmpty else {
            drafts.removeValue(forKey: key)
            return
        }
        drafts[key] = draft
        guard drafts.count > Self.cap else { return }
        let oldest = drafts.sorted { ($0.value.updatedAt ?? .distantPast, $0.key) < ($1.value.updatedAt ?? .distantPast, $1.key) }
            .prefix(drafts.count - Self.cap)
        for (key, _) in oldest { drafts.removeValue(forKey: key) }
    }

    mutating func removeAll(where shouldRemove: (String) -> Bool) {
        for key in drafts.keys where shouldRemove(key) { drafts.removeValue(forKey: key) }
    }
}

/// The files marked viewed in each pull request, for the head they were
/// viewed at: a new push (another head) starts over. Saved under
/// `code.pullRequestReviews.viewedFiles`.
struct CodeReviewViewedFilesState: Codable, Hashable, Sendable {
    struct Entry: Codable, Hashable, Sendable {
        var headSHA: String?
        var paths: Set<String>
        var updatedAt: Date
    }

    /// The most pull requests remembered.
    static let cap = 200

    private(set) var entries: [String: Entry]

    init(entries: [String: Entry] = [:]) {
        self.entries = entries
    }

    /// The paths viewed at `headSHA` (none when the head moved).
    func paths(for key: String, headSHA: String?) -> Set<String> {
        guard let entry = entries[key], entry.headSHA == headSHA else { return [] }
        return entry.paths
    }

    mutating func set(_ path: String, viewed: Bool, for key: String, headSHA: String?, at date: Date) {
        var paths = self.paths(for: key, headSHA: headSHA)
        if viewed { paths.insert(path) } else { paths.remove(path) }
        guard !paths.isEmpty else {
            entries.removeValue(forKey: key)
            return
        }
        entries[key] = Entry(headSHA: headSHA, paths: paths, updatedAt: date)
        guard entries.count > Self.cap else { return }
        let oldest = entries.sorted { ($0.value.updatedAt, $0.key) < ($1.value.updatedAt, $1.key) }.prefix(entries.count - Self.cap)
        for (key, _) in oldest { entries.removeValue(forKey: key) }
    }

    mutating func removeAll(where shouldRemove: (String) -> Bool) {
        for key in entries.keys where shouldRemove(key) { entries.removeValue(forKey: key) }
    }
}

/// Reads and writes the pending reviews and the viewed files.
protocol CodeReviewDraftStoring: Sendable {
    /// The pending review of `key`; empty when none.
    func draft(for key: CodePullRequestKey) async -> CodeReviewDraft
    /// Adds a pending line comment; returns the draft as it stands.
    @discardableResult
    func addComment(_ comment: CodeReviewDraftComment, to key: CodePullRequestKey) async -> CodeReviewDraft
    /// Replaces the body of a pending comment.
    @discardableResult
    func updateComment(id: String, body: String, in key: CodePullRequestKey) async -> CodeReviewDraft
    @discardableResult
    func removeComment(id: String, from key: CodePullRequestKey) async -> CodeReviewDraft
    @discardableResult
    func setSummary(_ summary: String, for key: CodePullRequestKey) async -> CodeReviewDraft
    /// Drops the pending review (after a successful submit).
    func clear(_ key: CodePullRequestKey) async

    /// The files of `key` marked viewed at `headSHA`.
    func viewedFiles(for key: CodePullRequestKey, headSHA: String?) async -> Set<String>
    func setViewed(_ path: String, viewed: Bool, for key: CodePullRequestKey, headSHA: String?) async

    /// Forgets everything of an account (its deletion).
    func removeAll(accountId: String) async
}

/// `CodeReviewDraftState` and `CodeReviewViewedFilesState` in
/// `PersistentStorable` (the pattern of `PullRequestCommentsReadStore`): one
/// record each. Every read and read-modify-write runs one at a time on one
/// queue shared by every instance (`AsyncSerialQueue`): the actor alone is
/// reentrant at each storage `await`, so two overlapping edits (add then
/// remove, the summary while a comment is added) could both read the old
/// record and one would be lost. A failed read is an empty state; a failed
/// write is logged (never the comments).
actor CodeReviewDraftStore: CodeReviewDraftStoring {

    static let draftsStorageId = "code.pullRequestReviews.drafts"
    static let viewedStorageId = "code.pullRequestReviews.viewedFiles"

    /// One queue for every instance: they all edit the same two records.
    private static let queue = AsyncSerialQueue()

    private let storage: PersistentStorable
    private let now: @Sendable () -> Date

    init(storage: PersistentStorable, now: @escaping @Sendable () -> Date = { Date() }) {
        self.storage = storage
        self.now = now
    }

    // MARK: - Pending review

    func draft(for key: CodePullRequestKey) async -> CodeReviewDraft {
        await Self.queue.run { await self.loadDrafts().drafts[key.storageKey] ?? .empty }
    }

    @discardableResult
    func addComment(_ comment: CodeReviewDraftComment, to key: CodePullRequestKey) async -> CodeReviewDraft {
        await change(key) { $0.comments.append(comment) }
    }

    @discardableResult
    func updateComment(id: String, body: String, in key: CodePullRequestKey) async -> CodeReviewDraft {
        await change(key) { draft in
            guard let index = draft.comments.firstIndex(where: { $0.id == id }) else { return }
            draft.comments[index].body = body
        }
    }

    @discardableResult
    func removeComment(id: String, from key: CodePullRequestKey) async -> CodeReviewDraft {
        await change(key) { $0.comments.removeAll { $0.id == id } }
    }

    @discardableResult
    func setSummary(_ summary: String, for key: CodePullRequestKey) async -> CodeReviewDraft {
        await change(key) { $0.summary = summary }
    }

    func clear(_ key: CodePullRequestKey) async {
        await Self.queue.run {
            var state = await self.loadDrafts()
            state.set(.empty, for: key.storageKey)
            await self.save(state, id: Self.draftsStorageId)
        }
    }

    /// Reads, edits and writes the drafts as one step of the queue.
    private func change(_ key: CodePullRequestKey, _ edit: @escaping @Sendable (inout CodeReviewDraft) -> Void) async -> CodeReviewDraft {
        let clock = self.now
        return await Self.queue.run {
            var state = await self.loadDrafts()
            var draft = state.drafts[key.storageKey] ?? .empty
            edit(&draft)
            draft.updatedAt = clock()
            state.set(draft, for: key.storageKey)
            await self.save(state, id: Self.draftsStorageId)
            return draft.isEmpty ? .empty : draft
        }
    }

    // MARK: - Viewed files

    func viewedFiles(for key: CodePullRequestKey, headSHA: String?) async -> Set<String> {
        await Self.queue.run { await self.loadViewed().paths(for: key.storageKey, headSHA: headSHA) }
    }

    func setViewed(_ path: String, viewed: Bool, for key: CodePullRequestKey, headSHA: String?) async {
        let clock = self.now
        await Self.queue.run {
            var state = await self.loadViewed()
            state.set(path, viewed: viewed, for: key.storageKey, headSHA: headSHA, at: clock())
            await self.save(state, id: Self.viewedStorageId)
        }
    }

    // MARK: - Account removal

    func removeAll(accountId: String) async {
        let prefix = "\(accountId)|"
        await Self.queue.run {
            var drafts = await self.loadDrafts()
            drafts.removeAll { $0.hasPrefix(prefix) }
            await self.save(drafts, id: Self.draftsStorageId)
            var viewed = await self.loadViewed()
            viewed.removeAll { $0.hasPrefix(prefix) }
            await self.save(viewed, id: Self.viewedStorageId)
        }
    }

    // MARK: - Storage

    private func loadDrafts() async -> CodeReviewDraftState {
        do {
            return try await storage.fetch(CodeReviewDraftState.self, id: Self.draftsStorageId) ?? CodeReviewDraftState()
        } catch {
            Log.print.error("[CodeReview] Pending reviews load failed: \(error.localizedDescription, privacy: .public)")
            return CodeReviewDraftState()
        }
    }

    private func loadViewed() async -> CodeReviewViewedFilesState {
        do {
            return try await storage.fetch(CodeReviewViewedFilesState.self, id: Self.viewedStorageId) ?? CodeReviewViewedFilesState()
        } catch {
            Log.print.error("[CodeReview] Viewed files load failed: \(error.localizedDescription, privacy: .public)")
            return CodeReviewViewedFilesState()
        }
    }

    private func save<T: Codable & Sendable>(_ value: T, id: String) async {
        do {
            try await storage.save(value, id: id)
        } catch {
            Log.print.error("[CodeReview] Save failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
