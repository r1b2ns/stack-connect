import Foundation

/// GitHub, GitLab and Azure DevOps cards (plan `today.md` §5), from what
/// `CodeHostAccountSync` stored (`CodeHostRepositorySnapshot`), only for the
/// accounts the sync covers (`today` and the host's flag ON):
///
/// | Card | Section | Rule |
/// |---|---|---|
/// | Pipeline running / queued | Live | a stored run not completed |
/// | Pipeline failed | Needs attention | the latest completed run of a workflow on a branch failed (a later success removes it) |
/// | Pipeline finished | Activity | the latest completed run of a workflow on a branch, not failed |
/// | New tag | Activity | a tag that appeared in the last `tagWindow` |
/// | Open pull requests, N awaiting your review | Numbers | open pull requests of the watched repositories |
/// | Pipelines, last 24 hours | Numbers | runs by outcome |
///
/// The same repository reached through two accounts counts once (dedupe
/// keys name the host and the repository, never the account).
@MainActor
struct CodeHostTodayProvider: TodayCardProviding {

    static let runWindow: TimeInterval = CodeHostAccountSync.runWindow
    static let tagWindow: TimeInterval = 3 * 24 * 3600

    enum Priority {
        static let failed = 85
        static let running = 75
        static let queued = 58
        static let openPullRequests = 68
        static let pipelines = 66
        static let finished = 15
        static let tag = 12
    }

    let storage: PersistentStorable
    var featureFlags: FeatureFlags = .shared

    func cards(context: TodayContext) async -> [TodayCard] {
        let accounts = context.accounts.values.filter {
            $0.providerType.codeHost != nil && SyncService.isSynced($0, featureFlags: featureFlags)
        }
        guard !accounts.isEmpty else { return [] }
        let accountIds = Set(accounts.map(\.id))
        let snapshots = ((try? await storage.fetchAll(CodeHostRepositorySnapshot.self)) ?? [])
            .filter { accountIds.contains($0.accountId) }
            .sorted { ($0.accountId, $0.repository.id) < ($1.accountId, $1.repository.id) }
        guard !snapshots.isEmpty else { return [] }

        var users: [String: CodeHostUser] = [:]
        for accountId in accountIds {
            if let stored = try? await storage.fetch(CodeHostAccountSnapshot.self, id: CodeHostAccountSnapshot.storageId(accountId: accountId)),
               let user = stored.user {
                users[accountId] = user
            }
        }

        var cards: [TodayCard] = []
        for snapshot in snapshots {
            cards += Self.runCards(snapshot: snapshot, now: context.now)
            cards += Self.tagCards(snapshot: snapshot, now: context.now)
        }
        cards += Self.metricCards(snapshots: snapshots, users: users, now: context.now)
        return cards
    }

    // MARK: Runs

    /// Live runs, and the latest completed run of each workflow on each
    /// branch: Needs attention when it failed, Activity otherwise. Internal
    /// for tests.
    static func runCards(snapshot: CodeHostRepositorySnapshot, now: Date) -> [TodayCard] {
        let repository = snapshot.repository
        var cards: [TodayCard] = []
        for run in snapshot.runs where run.isLive {
            cards.append(card(run, snapshot: snapshot, section: .live,
                              priority: run.state == .running ? Priority.running : Priority.queued,
                              date: run.startedAt ?? snapshot.fetchedAt,
                              dedupeKey: "run.\(repository.host.rawValue).\(repository.fullPath).\(run.id)"))
        }
        let completed = snapshot.runs.filter { !$0.isLive && now.timeIntervalSince(finished($0) ?? .distantPast) < runWindow }
        let latestPerWorkflow = Dictionary(grouping: completed, by: \.workflowBranchKey).compactMapValues { runs in
            runs.max { (finished($0) ?? .distantPast, $0.id) < (finished($1) ?? .distantPast, $1.id) }
        }
        for (key, run) in latestPerWorkflow.sorted(by: { $0.key < $1.key }) {
            let failed = run.status == .failed
            cards.append(card(run, snapshot: snapshot, section: failed ? .attention : .activity,
                              priority: failed ? Priority.failed : Priority.finished,
                              date: finished(run) ?? snapshot.fetchedAt,
                              dedupeKey: "run.\(repository.host.rawValue).\(repository.fullPath).\(key)"))
        }
        return cards
    }

    private static func finished(_ run: CodePipelineRun) -> Date? {
        run.finishedAt ?? run.startedAt
    }

    private static func card(_ run: CodePipelineRun, snapshot: CodeHostRepositorySnapshot, section: TodaySection,
                             priority: Int, date: Date, dedupeKey: String) -> TodayCard {
        let repository = snapshot.repository
        return TodayCard(
            id: "today.run.\(snapshot.accountId).\(repository.id).\(run.id)",
            section: section,
            priority: priority,
            date: date,
            source: TodaySource(provider: repository.host.providerType, accountId: snapshot.accountId),
            dedupeKey: dedupeKey,
            content: .pipelineRun(TodayPipelineRun(run: run, repository: repository, accountId: snapshot.accountId)),
            destination: .pipelineRun(run: run, repository: repository, accountId: snapshot.accountId)
        )
    }

    // MARK: Tags

    /// The tags that appeared in the last `tagWindow`. Internal for tests.
    static func tagCards(snapshot: CodeHostRepositorySnapshot, now: Date) -> [TodayCard] {
        let repository = snapshot.repository
        return snapshot.tags.compactMap { tag in
            guard let appeared = snapshot.appearedAt(tag), now.timeIntervalSince(appeared) < tagWindow else { return nil }
            return TodayCard(
                id: "today.tag.\(snapshot.accountId).\(repository.id).\(tag.name)",
                section: .activity,
                priority: Priority.tag,
                date: appeared,
                source: TodaySource(provider: repository.host.providerType, accountId: snapshot.accountId),
                dedupeKey: "tag.\(repository.host.rawValue).\(repository.fullPath).\(tag.name)",
                content: .codeTag(TodayCodeTag(tag: tag, repository: repository)),
                destination: .codeRepository(repository, accountId: snapshot.accountId)
            )
        }
    }

    // MARK: Numbers

    /// Open pull requests (with those awaiting the token owner's review) and
    /// the last 24 hours of runs by outcome, across every watched
    /// repository (each repository once). Internal for tests.
    static func metricCards(snapshots: [CodeHostRepositorySnapshot], users: [String: CodeHostUser], now: Date) -> [TodayCard] {
        guard let first = snapshots.first else { return [] }
        var seenRepositories = Set<String>()
        var openPulls = 0
        var awaiting = 0
        var succeeded = 0
        var failed = 0
        var running = 0
        var countedReviews = Set<String>()
        for snapshot in snapshots {
            let repositoryId = snapshot.repository.id
            // Review requests are per user: every account's own counts.
            if let user = users[snapshot.accountId] {
                for pull in snapshot.pullRequests where pull.awaitsReview(from: user) {
                    if countedReviews.insert("\(repositoryId)#\(pull.number)").inserted { awaiting += 1 }
                }
            }
            guard seenRepositories.insert(repositoryId).inserted else { continue }
            openPulls += snapshot.pullRequests.count
            for run in snapshot.runs where now.timeIntervalSince(run.startedAt ?? snapshot.fetchedAt) < runWindow {
                switch run.status {
                case .running, .queued: running += 1
                case .succeeded:        succeeded += 1
                case .failed:           failed += 1
                case .cancelled, .skipped, .neutral: break
                }
            }
        }
        let date = snapshots.map(\.fetchedAt).max() ?? now
        let source = TodaySource(provider: first.repository.host.providerType, accountId: first.accountId)
        var cards = [TodayCard(
            id: "today.metric.openPullRequests",
            section: .numbers,
            priority: Priority.openPullRequests,
            date: date,
            source: source,
            dedupeKey: nil,
            content: .metric(TodayMetric(kind: .openPullRequests, value: Double(openPulls), scope: nil,
                                         sampleCount: seenRepositories.count, breakdown: .awaitingReview(awaiting))),
            destination: .none
        )]
        let total = succeeded + failed + running
        if total > 0 {
            cards.append(TodayCard(
                id: "today.metric.pipelines",
                section: .numbers,
                priority: Priority.pipelines,
                date: date,
                source: source,
                dedupeKey: nil,
                content: .metric(TodayMetric(kind: .pipelines, value: Double(total), scope: nil, sampleCount: nil,
                                             breakdown: .pipelines(succeeded: succeeded, failed: failed, running: running))),
                destination: .none
            ))
        }
        return cards
    }
}
