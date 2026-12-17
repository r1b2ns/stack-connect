import Foundation

/// GitHub, GitLab and Azure DevOps cards (plan `today.md` §5), from what
/// `CodeHostAccountSync` stored (`CodeHostRepositorySnapshot`), only for the
/// accounts the sync covers (the host's flag ON, `SyncService.isSynced`):
///
/// | Card | Section | Rule |
/// |---|---|---|
/// | Pipeline running / queued | Live | a stored run not completed, with its stored stages (also a delivery's run while CI runs) |
/// | Pipeline failed | Needs attention | the latest completed run of a workflow on a branch failed (a later success removes it) |
/// | Pipeline finished | Activity | the latest completed run of a workflow on a branch, not failed |
/// | New tag | Activity | a tag that appeared in the last `tagWindow` |
/// | PR comments | Activity | the comments of the last `activityWindow`, one card per pull request |
/// | Push, merge, opened PR, tag, release | Activity | the events of the last `activityWindow` (pushes of one author to one branch folded) |
/// | Open pull requests, N awaiting your review | Numbers | open pull requests of the watched repositories |
/// | Pipelines, last 24 hours | Numbers | runs by outcome |
///
/// The same repository reached through two accounts counts once (dedupe
/// keys name the host and the repository, never the account).
struct CodeHostTodayProvider: TodayCardProviding {

    static let runWindow: TimeInterval = CodeHostAccountSync.runWindow
    static let tagWindow: TimeInterval = 3 * 24 * 3600
    /// Comments and events newer than this show in Activity.
    static let activityWindow: TimeInterval = CodeHostAccountSync.activityWindow

    enum Priority {
        static let failed = 85
        static let running = 75
        static let queued = 58
        static let openPullRequests = 68
        static let pipelines = 66
        /// Comments ask to be read: first among the code host activity.
        static let comments = 20
        static let merge = 16
        static let finished = 15
        /// A release beats its tag (same dedupe key).
        static let release = 14
        /// A tag event (with its author) beats the stored tag's card.
        static let tagEvent = 13
        static let tag = 12
        static let push = 11
        static let opened = 10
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
            cards += Self.commentCards(snapshot: snapshot, now: context.now)
            cards += Self.activityCards(snapshot: snapshot, now: context.now)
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

    /// A run card's id names one occurrence (plan `now-tab.md` §3.2): the
    /// run's own id, and `.failed` for its failure in Needs attention, so
    /// dismissing the failure never hides another run's. The stored run has
    /// no attempt number (only its jobs do, and only on GitHub), so a re-run
    /// reusing the id keeps it. Internal for tests.
    static func cardId(_ run: CodePipelineRun, accountId: String, repositoryId: String, section: TodaySection) -> String {
        let base = "today.run.\(accountId).\(repositoryId).\(run.id)"
        return section == .attention ? "\(base).failed" : base
    }

    private static func finished(_ run: CodePipelineRun) -> Date? {
        run.finishedAt ?? run.startedAt
    }

    private static func card(_ run: CodePipelineRun, snapshot: CodeHostRepositorySnapshot, section: TodaySection,
                             priority: Int, date: Date, dedupeKey: String) -> TodayCard {
        let repository = snapshot.repository
        return TodayCard(
            id: cardId(run, accountId: snapshot.accountId, repositoryId: repository.id, section: section),
            section: section,
            priority: priority,
            date: date,
            source: TodaySource(provider: repository.host.providerType, accountId: snapshot.accountId),
            dedupeKey: dedupeKey,
            content: .pipelineRun(TodayPipelineRun(run: run, repository: repository, accountId: snapshot.accountId,
                                                   progress: snapshot.progress(of: run))),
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

    // MARK: Comments and activity (phase 3)

    /// The recent comments of each pull / merge request, one card per pull
    /// request (its newest comment's id in the card's, so a new comment makes
    /// it "new" again). Internal for tests.
    static func commentCards(snapshot: CodeHostRepositorySnapshot, now: Date) -> [TodayCard] {
        let repository = snapshot.repository
        let recent = (snapshot.comments ?? []).filter { now.timeIntervalSince($0.createdAt) < activityWindow }
        let byPullRequest = Dictionary(grouping: recent, by: \.pullRequestNumber)
        return byPullRequest.sorted { $0.key < $1.key }.compactMap { number, group in
            let comments = group.sorted { ($0.createdAt, $0.id) > ($1.createdAt, $1.id) }
            guard let latest = comments.first else { return nil }
            let target = TodayPullRequestTarget(repository: repository, accountId: snapshot.accountId, number: number,
                                                title: snapshot.pullRequestTitle(number))
            return TodayCard(
                id: "today.comments.\(snapshot.accountId).\(repository.id).\(number).\(latest.id)",
                section: .activity,
                priority: Priority.comments,
                date: latest.createdAt,
                source: TodaySource(provider: repository.host.providerType, accountId: snapshot.accountId),
                dedupeKey: "comments.\(repository.host.rawValue).\(repository.fullPath).\(number)",
                content: .pullRequestComments(TodayPullRequestComments(target: target, comments: comments)),
                destination: .pullRequestComments(target)
            )
        }
    }

    /// The recent events, comment events left out (comments come grouped
    /// from `commentCards`): consecutive pushes of one author to one branch
    /// fold into one card; a tag and its release share one (the release
    /// wins). Merges and opened pull requests open the PR comments screen,
    /// the rest the repository. Internal for tests.
    static func activityCards(snapshot: CodeHostRepositorySnapshot, now: Date) -> [TodayCard] {
        let repository = snapshot.repository
        let prefix = "\(repository.host.rawValue).\(repository.fullPath)"
        let events = (snapshot.events ?? []).filter { $0.kind != .comment && now.timeIntervalSince($0.date) < activityWindow }

        func card(_ event: CodeActivityEvent, count: Int, priority: Int, dedupeKey: String) -> TodayCard {
            let destination: TodayDestination
            if let number = event.number, event.kind == .merge || event.kind == .pullRequestOpened {
                destination = .pullRequestComments(TodayPullRequestTarget(
                    repository: repository, accountId: snapshot.accountId, number: number,
                    title: event.title ?? snapshot.pullRequestTitle(number)
                ))
            } else {
                destination = .codeRepository(repository, accountId: snapshot.accountId)
            }
            return TodayCard(
                id: "today.event.\(snapshot.accountId).\(repository.id).\(event.id)",
                section: .activity,
                priority: priority,
                date: event.date,
                source: TodaySource(provider: repository.host.providerType, accountId: snapshot.accountId),
                dedupeKey: dedupeKey,
                content: .codeActivity(TodayCodeActivity(event: event, repository: repository, count: count)),
                destination: destination
            )
        }

        var cards: [TodayCard] = []
        let pushes = Dictionary(grouping: events.filter { $0.kind == .push }) { "\($0.ref ?? "-").\($0.actor ?? "-")" }
        for (key, group) in pushes.sorted(by: { $0.key < $1.key }) {
            guard let latest = group.max(by: { ($0.date, $0.id) < ($1.date, $1.id) }) else { continue }
            cards.append(card(latest, count: group.count, priority: Priority.push, dedupeKey: "push.\(prefix).\(key)"))
        }
        for event in events where event.kind != .push {
            switch event.kind {
            case .merge:
                cards.append(card(event, count: 1, priority: Priority.merge, dedupeKey: "merge.\(prefix).\(event.number.map(String.init) ?? event.id)"))
            case .pullRequestOpened:
                cards.append(card(event, count: 1, priority: Priority.opened, dedupeKey: "opened.\(prefix).\(event.number.map(String.init) ?? event.id)"))
            case .tag:
                cards.append(card(event, count: 1, priority: Priority.tagEvent, dedupeKey: "tag.\(prefix).\(event.ref ?? event.id)"))
            case .release:
                cards.append(card(event, count: 1, priority: Priority.release, dedupeKey: "tag.\(prefix).\(event.ref ?? event.id)"))
            case .push, .comment:
                continue
            }
        }
        return cards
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
                for pull in snapshot.pullRequests where pull.closure == nil && pull.awaitsReview(from: user) {
                    if countedReviews.insert("\(repositoryId)#\(pull.number)").inserted { awaiting += 1 }
                }
            }
            guard seenRepositories.insert(repositoryId).inserted else { continue }
            // Open ones only, as the Pull requests list shows them.
            openPulls += snapshot.pullRequests.filter { $0.closure == nil }.count
        }
        for counted in countedRuns(snapshots: snapshots, now: now) {
            switch counted.run.status {
            case .running, .queued: running += 1
            case .succeeded:        succeeded += 1
            case .failed:           failed += 1
            case .cancelled, .skipped, .neutral: break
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
            // The open pull requests themselves (Now's Pull requests list).
            destination: .nowWidgetList(.pullRequests, newSince: nil)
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
                // The runs it counts (Now's runs list).
                destination: .nowPipelineRuns
            ))
        }
        return cards
    }

    /// The runs the Pipelines number counts: those started in the last
    /// `runWindow` that are running, queued, passed or failed, of every
    /// watched repository once (the first account's snapshot of it). Shared
    /// with the runs list (`NowPipelineRunsReader`), so both agree.
    static func countedRuns(snapshots: [CodeHostRepositorySnapshot], now: Date)
        -> [(snapshot: CodeHostRepositorySnapshot, run: CodePipelineRun)] {
        var seenRepositories = Set<String>()
        var counted: [(snapshot: CodeHostRepositorySnapshot, run: CodePipelineRun)] = []
        for snapshot in snapshots where seenRepositories.insert(snapshot.repository.id).inserted {
            for run in snapshot.runs where now.timeIntervalSince(run.startedAt ?? snapshot.fetchedAt) < runWindow {
                switch run.status {
                case .running, .queued, .succeeded, .failed: counted.append((snapshot, run))
                case .cancelled, .skipped, .neutral:         break
                }
            }
        }
        return counted
    }
}
