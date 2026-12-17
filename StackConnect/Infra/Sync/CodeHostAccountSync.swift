import Foundation

/// The code host leg of `SyncService` (plan `today.md` §6.2): for each
/// repository Today watches (`CodeHostWatchedRepositories`), stores its CI
/// runs of the last 24 hours (every branch), its open pull / merge requests
/// with their requested reviewers, its tags and (phase 3) the pull request
/// comments and activity events since its previous sync (merged with the
/// stored ones, `activityCap` kept), as a `CodeHostRepositorySnapshot`; and who the token belongs to, in the
/// account's `CodeHostAccountSnapshot`.
///
/// - Repositories: the account's stored list (`CodeRepositoryListCache`),
///   fetched again when older than `repositoryListMaxAge` (its row summaries
///   kept).
/// - A failure that concerns the whole account (token refused, offline, the
///   host asking to slow down) fails the leg: `SyncMetadata.lastError` holds
///   the host's message and the run's `SyncChange.failedAccountIds` the
///   account; the stored snapshots stay as they were. A rate limit also
///   pauses the leg until the host's reset (`rateLimitedUntil`): no call
///   before it.
/// - A failure of one part of one repository (no CI permission, a deleted
///   repository) keeps that part's previous data and fails nothing.
/// - Live runs (queued or running): the stages (or jobs) of at most
///   `runProgressCap` of them per account and sync (one `pipelineJobs` read
///   each), stored compact in the snapshot (`runProgress`) for Today's live
///   run card and dropped once the run ended. A failed read is silent.
/// - Nothing is written once the account was deleted meanwhile.
struct CodeHostAccountSync: Sendable {

    /// The runs stored: started (GitHub, Azure DevOps) or updated (GitLab)
    /// within this window.
    static let runWindow: TimeInterval = 24 * 3600
    static let repositoryListMaxAge: TimeInterval = 6 * 3600
    static let userMaxAge: TimeInterval = 24 * 3600
    static let maxConcurrentRepositories = 3
    /// Tags stored per repository (the host's first ones).
    static let tagLimit = 100
    /// The pause after a rate limit that named no reset time.
    static let defaultRateLimitPause: TimeInterval = 15 * 60

    let account: AccountModel
    let provider: any CodeHostProviding
    let storage: PersistentStorable
    let now: @Sendable () -> Date
    /// Sends the jobs of a live GitHub run to the relay for its CI Live
    /// Activity (`CIRunJobsReporter.shared` when `nil`). Fire and forget.
    let jobsReporter: (any CIRunJobsReporting)?

    init(
        account: AccountModel,
        provider: any CodeHostProviding,
        storage: PersistentStorable,
        now: @escaping @Sendable () -> Date = { Date() },
        jobsReporter: (any CIRunJobsReporting)? = nil
    ) {
        self.account = account
        self.provider = provider
        self.storage = storage
        self.now = now
        self.jobsReporter = jobsReporter
    }

    func run() async -> SyncChange {
        let startedAt = now()
        var accountSnapshot = (try? await storage.fetch(CodeHostAccountSnapshot.self, id: accountSnapshotId))
            ?? CodeHostAccountSnapshot(accountId: account.id, watchedRepositoryIds: [])
        if let until = accountSnapshot.rateLimitedUntil, until > startedAt {
            // The host asked to wait: its previous metadata (the rate limit
            // message) stays.
            Log.print.notice("[Sync][CodeHost] \(provider.host.rawValue, privacy: .public) account paused by a rate limit")
            return .failed(accountId: account.id, category: .unknown)
        }

        do {
            let repositories = try await repositoryList()
            let watched = await CodeHostWatchedRepositories.load(
                accountId: account.id, repositories: repositories, storage: storage
            )
            if accountSnapshot.user == nil
                || startedAt.timeIntervalSince(accountSnapshot.userFetchedAt ?? .distantPast) > Self.userMaxAge {
                accountSnapshot.user = try await provider.currentUser()
                accountSnapshot.userFetchedAt = startedAt
            }

            let synced = try await syncRepositories(watched)
            let snapshots = await withRunProgress(synced, now: startedAt)
            guard await accountStillExists() else { return SyncChange() }
            for snapshot in snapshots {
                try? await storage.save(snapshot, id: snapshot.storageId)
            }
            await deleteSnapshots(notIn: Set(watched.map(\.id)))
            accountSnapshot.watchedRepositoryIds = watched.map(\.id)
            accountSnapshot.syncedAt = startedAt
            accountSnapshot.rateLimitedUntil = nil
            try? await storage.save(accountSnapshot, id: accountSnapshotId)
            await saveMetadata(watched: watched.count, error: nil)
            Log.print.notice("[Sync][CodeHost] \(provider.host.rawValue, privacy: .public): \(watched.count) repositories watched")
            return SyncChange()
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[Sync][CodeHost] \(provider.host.rawValue, privacy: .public) failed: \(codeHostError.category, privacy: .public)")
            guard await accountStillExists() else { return SyncChange() }
            if case .rateLimited(let retryAfter) = codeHostError {
                accountSnapshot.rateLimitedUntil = startedAt.addingTimeInterval(max(60, retryAfter ?? Self.defaultRateLimitPause))
                try? await storage.save(accountSnapshot, id: accountSnapshotId)
            }
            await saveMetadata(watched: 0, error: codeHostError.message(host: provider.host))
            return .failed(accountId: account.id, category: Self.category(of: codeHostError))
        }
    }

    // MARK: - Repositories

    /// The account's repositories in its scope: the stored list while fresh,
    /// else the host's (saved back with the row summaries still valid).
    private func repositoryList() async throws -> [CodeRepository] {
        let cacheId = CodeRepositoryListCache.storageId(accountId: account.id)
        let cached = try? await storage.fetch(CodeRepositoryListCache.self, id: cacheId)
        if let cached, now().timeIntervalSince(cached.fetchedAt) < Self.repositoryListMaxAge {
            return cached.repositories.filter(account.allowsRepository)
        }
        let remote = try await provider.repositories().filter(account.allowsRepository)
        if await accountStillExists() {
            let ids = Set(remote.map(\.id))
            let cache = CodeRepositoryListCache(
                accountId: account.id,
                repositories: remote,
                summaries: (cached?.summaries ?? [:]).filter { ids.contains($0.key) },
                fetchedAt: now()
            )
            try? await storage.save(cache, id: cacheId)
        }
        return remote
    }

    /// The snapshot of every watched repository, `maxConcurrentRepositories`
    /// at a time. Throws at the first account-wide failure (the remaining
    /// repositories are not asked).
    private func syncRepositories(_ repositories: [CodeRepository]) async throws -> [CodeHostRepositorySnapshot] {
        var snapshots: [CodeHostRepositorySnapshot] = []
        var pending = repositories[...]
        while !pending.isEmpty {
            let batch = pending.prefix(Self.maxConcurrentRepositories)
            pending = pending.dropFirst(batch.count)
            let results = await withTaskGroup(of: Result<CodeHostRepositorySnapshot, CodeHostError>.self) { group in
                for repository in batch {
                    group.addTask { await syncRepository(repository) }
                }
                var results: [Result<CodeHostRepositorySnapshot, CodeHostError>] = []
                for await result in group { results.append(result) }
                return results
            }
            for result in results {
                snapshots.append(try result.get())
            }
        }
        return snapshots
    }

    private func syncRepository(_ repository: CodeRepository) async -> Result<CodeHostRepositorySnapshot, CodeHostError> {
        let fetchedAt = now()
        let previous = try? await storage.fetch(
            CodeHostRepositorySnapshot.self,
            id: CodeHostRepositorySnapshot.storageId(accountId: account.id, repositoryId: repository.id)
        )
        do {
            let runs = try await part(previous?.runs ?? []) {
                try await provider.recentPipelineRuns(in: repository, since: fetchedAt.addingTimeInterval(-Self.runWindow))
            }
            let pulls = try await part(previous?.pullRequests ?? []) {
                try await provider.openPullRequests(in: repository)
            }
            let tags = try await part(previous?.tags ?? []) {
                Array(try await provider.tags(in: repository).prefix(Self.tagLimit))
            }
            let commentsSince = Self.activitySince(previousFetchedAt: previous?.commentsFetchedAt, now: fetchedAt)
            let freshComments = try await attempt {
                try await provider.pullRequestComments(in: repository, since: commentsSince, pullRequests: pulls)
            }
            let eventsSince = Self.activitySince(previousFetchedAt: previous?.eventsFetchedAt, now: fetchedAt)
            let freshEvents = try await attempt {
                try await provider.activity(in: repository, since: eventsSince)
            }
            // Titles GitHub's trimmed payloads lack: the open pull requests,
            // and those stored before (a merged one left the open list).
            let knownPulls = pulls + (previous?.pullRequests ?? [])
            let events = (freshEvents.map { Self.merged($0, previous: previous?.events ?? [], date: \.date) } ?? previous?.events)
                .map { Self.fillingTitles($0, from: knownPulls) }
            return .success(CodeHostRepositorySnapshot(
                accountId: account.id,
                repository: repository,
                runs: runs.sorted { ($0.startedAt ?? .distantPast) > ($1.startedAt ?? .distantPast) },
                pullRequests: pulls,
                tags: tags,
                tagsFirstSeenAt: Self.tagsFirstSeen(tags, previous: previous, now: fetchedAt),
                fetchedAt: fetchedAt,
                comments: freshComments.map { Self.merged($0, previous: previous?.comments ?? [], date: \.createdAt) } ?? previous?.comments,
                commentsFetchedAt: freshComments == nil ? previous?.commentsFetchedAt : fetchedAt,
                events: events,
                eventsFetchedAt: freshEvents == nil ? previous?.eventsFetchedAt : fetchedAt,
                runProgress: Self.keptProgress(previous?.runProgress, runs: runs)
            ))
        } catch {
            return .failure(CodeHostError.from(error))
        }
    }

    /// One part of a repository: an account-wide failure is thrown, any
    /// other keeps `previous`.
    private func part<Value>(_ previous: Value, _ fetch: () async throws -> Value) async throws -> Value {
        try await attempt(fetch) ?? previous
    }

    /// One part of a repository: an account-wide failure is thrown, any
    /// other is `nil` (the caller keeps the part's previous data).
    private func attempt<Value>(_ fetch: () async throws -> Value) async throws -> Value? {
        do {
            return try await fetch()
        } catch {
            let codeHostError = CodeHostError.from(error)
            if Self.failsAccount(codeHostError) { throw codeHostError }
            Log.print.notice("[Sync][CodeHost] A repository part kept its previous data: \(codeHostError.category, privacy: .public)")
            return nil
        }
    }

    // MARK: - Live run stages

    /// The live runs whose stages one sync reads, across the account's
    /// repositories (one `pipelineJobs` read each).
    static let runProgressCap = 5

    /// The live runs whose stages this sync reads: running before queued,
    /// the newest first, at most `runProgressCap` across the account; by
    /// the index of their snapshot.
    static func runsForProgress(in snapshots: [CodeHostRepositorySnapshot]) -> [(snapshot: Int, run: CodePipelineRun)] {
        let live = snapshots.enumerated().flatMap { index, snapshot in
            snapshot.runs.filter(\.isLive).map { (snapshot: index, run: $0) }
        }
        let sorted = live.sorted { lhs, rhs in
            let left = lhs.run.state == .running ? 0 : 1
            let right = rhs.run.state == .running ? 0 : 1
            if left != right { return left < right }
            let leftStart = lhs.run.startedAt ?? .distantPast
            let rightStart = rhs.run.startedAt ?? .distantPast
            if leftStart != rightStart { return leftStart > rightStart }
            return lhs.run.id < rhs.run.id
        }
        return Array(sorted.prefix(runProgressCap))
    }

    /// The stored stages still worth keeping: those of the runs still live
    /// (a run that ended drops its own); `nil` when none is left.
    static func keptProgress(_ previous: [String: CodePipelineRunProgress]?, runs: [CodePipelineRun]) -> [String: CodePipelineRunProgress]? {
        guard let previous else { return nil }
        let live = Set(runs.filter(\.isLive).map(\.id))
        let kept = previous.filter { live.contains($0.key) }
        return kept.isEmpty ? nil : kept
    }

    /// `snapshots` with the stages of their live runs read again
    /// (`runsForProgress`). Silent on failure: the run keeps the stages a
    /// previous sync read, if any (the card falls back to an indeterminate
    /// strip without them); an account-wide failure stops the reads.
    private func withRunProgress(_ snapshots: [CodeHostRepositorySnapshot], now: Date) async -> [CodeHostRepositorySnapshot] {
        var result = snapshots
        for (index, run) in Self.runsForProgress(in: snapshots) {
            do {
                let repository = snapshots[index].repository
                let jobs = try await provider.pipelineJobs(of: run, in: repository)
                await reportJobs(jobs, of: run, in: repository)
                var progress = result[index].runProgress ?? [:]
                progress[run.id] = CodePipelineRunProgress(run: run, jobs: jobs, fetchedAt: now)
                result[index].runProgress = progress
            } catch {
                let codeHostError = CodeHostError.from(error)
                Log.print.notice("[Sync][CodeHost] A live run's stages kept their previous data: \(codeHostError.category, privacy: .public)")
                if Self.failsAccount(codeHostError) { break }
            }
        }
        return result
    }

    /// Hands `jobs` to the relay reporter (it decides whether to send, and
    /// sends in the background: the sync never waits for the relay).
    private func reportJobs(_ jobs: [CodePipelineJob], of run: CodePipelineRun, in repository: CodeRepository) async {
        guard repository.host == .github else { return }
        let reporter = jobsReporter
        let accountId = account.id
        await MainActor.run {
            (reporter ?? CIRunJobsReporter.shared).report(jobs: jobs, of: run, in: repository, accountId: accountId)
        }
    }

    // MARK: - Activity (phase 3)

    /// How far back comments and events are read at a repository's first
    /// sync, and at most afterwards.
    static let activityWindow: TimeInterval = 3 * 24 * 3600
    /// Read again before the previous read: GitHub's events arrive "30 s to
    /// 6 h" late, with their original time.
    static let activityOverlap: TimeInterval = 6 * 3600
    /// Comments and events kept per repository (the newest).
    static let activityCap = 50

    /// Since when a part is read: the previous read (minus the overlap), at
    /// most `activityWindow` ago; `activityWindow` ago at the first read.
    static func activitySince(previousFetchedAt: Date?, now: Date) -> Date {
        let floor = now.addingTimeInterval(-activityWindow)
        guard let previousFetchedAt else { return floor }
        return max(floor, previousFetchedAt.addingTimeInterval(-activityOverlap))
    }

    /// `fresh` over `previous` (by id, the fresh one wins), newest first, at
    /// most `activityCap`.
    static func merged<Item: Identifiable>(_ fresh: [Item], previous: [Item], date: (Item) -> Date) -> [Item] where Item.ID == String {
        let freshIds = Set(fresh.map(\.id))
        let all = fresh + previous.filter { !freshIds.contains($0.id) }
        let sorted = all.sorted { lhs, rhs in
            let left = date(lhs)
            let right = date(rhs)
            if left != right { return left > right }
            return lhs.id > rhs.id
        }
        return Array(sorted.prefix(activityCap))
    }

    /// `events` with the pull request titles they lack taken from `pulls`.
    static func fillingTitles(_ events: [CodeActivityEvent], from pulls: [CodePullRequest]) -> [CodeActivityEvent] {
        let titles = Dictionary(pulls.map { ($0.number, $0.title) }, uniquingKeysWith: { first, _ in first })
        return events.map { event in
            guard (event.title ?? "").isEmpty, let number = event.number, let title = titles[number] else { return event }
            var event = event
            event.title = title
            return event
        }
    }

    /// The token, the connection or the host's limits: nothing else of the
    /// account would work either.
    static func failsAccount(_ error: CodeHostError) -> Bool {
        error.isAccountWide
    }

    /// When each tag was first seen: kept from `previous`, `now` for a new
    /// one, `distantPast` for every tag of a first sync (they are not news).
    static func tagsFirstSeen(_ tags: [CodeTag], previous: CodeHostRepositorySnapshot?, now: Date) -> [String: Date] {
        var result: [String: Date] = [:]
        for tag in tags {
            if let previous {
                result[tag.name] = previous.tagsFirstSeenAt[tag.name] ?? now
            } else {
                result[tag.name] = .distantPast
            }
        }
        return result
    }

    static func category(of error: CodeHostError) -> AnalyticsErrorCategory {
        switch error {
        case .invalidToken:                                    return .invalidCredentials
        case .missingScope:                                    return .forbidden
        case .offline, .network:                               return .network
        case .server, .invalidResponse:                        return .server
        case .rateLimited, .notFound, .organizationNotFound, .instanceNotFound, .actionRejected: return .unknown
        }
    }

    // MARK: - Storage

    private var accountSnapshotId: String {
        CodeHostAccountSnapshot.storageId(accountId: account.id)
    }

    /// A late answer must not recreate data `AccountCascadeDeleter` removed.
    private func accountStillExists() async -> Bool {
        ((try? await storage.fetch(AccountModel.self, id: account.id)) ?? nil) != nil
    }

    private func deleteSnapshots(notIn watchedIds: Set<String>) async {
        let stored = (try? await storage.fetchAll(CodeHostRepositorySnapshot.self)) ?? []
        for snapshot in stored where snapshot.accountId == account.id && !watchedIds.contains(snapshot.repository.id) {
            try? await storage.delete(CodeHostRepositorySnapshot.self, id: snapshot.storageId)
        }
    }

    private func saveMetadata(watched: Int, error: String?) async {
        let metadata = SyncMetadata(accountId: account.id, lastSyncedAt: now(), lastError: error, appsSynced: watched)
        try? await storage.save(metadata, id: "sync.account.\(account.id)")
    }
}
