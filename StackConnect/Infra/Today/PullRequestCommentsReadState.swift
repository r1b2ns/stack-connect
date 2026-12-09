import Foundation

/// When each pull / merge request's comments screen was last opened (by
/// `TodayPullRequestTarget.readKey`), so the screen can tell the comments
/// written since. Saved through `PersistentStorable` under
/// `today.pullRequestComments.readState`.
struct PullRequestCommentsReadState: Codable, Hashable, Sendable {
    /// The most pull requests remembered; the least recently opened are
    /// dropped first.
    static let cap = 200

    private(set) var lastOpenedAt: [String: Date]

    init(lastOpenedAt: [String: Date] = [:]) {
        self.lastOpenedAt = lastOpenedAt
    }

    mutating func markOpened(_ key: String, at date: Date) {
        lastOpenedAt[key] = date
        guard lastOpenedAt.count > Self.cap else { return }
        let oldest = lastOpenedAt.sorted { ($0.value, $0.key) < ($1.value, $1.key) }.prefix(lastOpenedAt.count - Self.cap)
        for (key, _) in oldest { lastOpenedAt.removeValue(forKey: key) }
    }

    mutating func removeAll(where shouldRemove: (String) -> Bool) {
        for key in lastOpenedAt.keys where shouldRemove(key) { lastOpenedAt.removeValue(forKey: key) }
    }
}

/// Reads and writes `PullRequestCommentsReadState`.
protocol PullRequestCommentsReadStoring: Sendable {
    /// When the screen of `key` was last opened, `nil` if never.
    func lastOpened(_ key: String) async -> Date?
    func markOpened(_ key: String, at date: Date) async
    /// Forgets every pull request of an account (its deletion).
    func removeAll(accountId: String) async
}

/// `PullRequestCommentsReadState` in `PersistentStorable`. A failed read is
/// "never opened"; a failed write is logged.
struct PullRequestCommentsReadStore: PullRequestCommentsReadStoring {

    static let storageId = "today.pullRequestComments.readState"

    let storage: PersistentStorable

    func lastOpened(_ key: String) async -> Date? {
        await load().lastOpenedAt[key]
    }

    func markOpened(_ key: String, at date: Date) async {
        var state = await load()
        state.markOpened(key, at: date)
        await save(state)
    }

    /// Keys start with the account id (`TodayPullRequestTarget.readKey`).
    func removeAll(accountId: String) async {
        let prefix = "\(accountId)."
        var state = await load()
        state.removeAll { $0.hasPrefix(prefix) }
        await save(state)
    }

    private func save(_ state: PullRequestCommentsReadState) async {
        do {
            try await storage.save(state, id: Self.storageId)
        } catch {
            Log.print.error("[PullRequestComments] Read state save failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func load() async -> PullRequestCommentsReadState {
        do {
            return try await storage.fetch(PullRequestCommentsReadState.self, id: Self.storageId) ?? PullRequestCommentsReadState()
        } catch {
            Log.print.error("[PullRequestComments] Read state load failed: \(error.localizedDescription, privacy: .public)")
            return PullRequestCommentsReadState()
        }
    }
}
