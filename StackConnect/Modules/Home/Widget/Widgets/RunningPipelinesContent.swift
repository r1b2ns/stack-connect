import Foundation

/// What the Running Pipelines widget shows, built from what the code host
/// sync stored (`CodeHostRepositorySnapshot`): storage only, no network.
enum RunningPipelinesContent: Equatable {
    /// No code host account the sync covers (none stored, or their flags are
    /// OFF): the widget asks to connect one.
    case noAccounts
    /// Nothing runs or waits in the repositories in scope. `lastCheckedAt`:
    /// the newest sync of those repositories, `nil` when none was synced yet.
    case idle(lastCheckedAt: Date?)
    /// The runs queued or running, ordered (`ordered(_:)`), never empty.
    case running([TodayPipelineRun])

    /// Rows of the expanded widget; the rest is "+N more".
    static let expandedLimit = 4

    /// - Parameters:
    ///   - snapshots: every stored repository snapshot.
    ///   - syncedAccountIds: the code host accounts the sync covers
    ///     (`SyncService.isSynced`); the other accounts' snapshots are left
    ///     out, as Today leaves them out.
    ///   - scope: every repository (global Home) or the project's linked
    ///     repositories.
    static func build(
        snapshots: [CodeHostRepositorySnapshot],
        syncedAccountIds: Set<String>,
        scope: WidgetScope
    ) -> RunningPipelinesContent {
        guard !syncedAccountIds.isEmpty else { return .noAccounts }
        let inScope = snapshots
            .filter { syncedAccountIds.contains($0.accountId) && scope.includesRepository($0.repository) }
            .sorted { ($0.accountId, $0.repository.id) < ($1.accountId, $1.repository.id) }
        // The same repository reached through two accounts lists its runs once.
        var seen = Set<String>()
        var runs: [TodayPipelineRun] = []
        for snapshot in inScope {
            for run in snapshot.runs where run.isLive {
                let key = "\(snapshot.repository.id).\(run.id)"
                guard seen.insert(key).inserted else { continue }
                runs.append(TodayPipelineRun(run: run, repository: snapshot.repository, accountId: snapshot.accountId,
                                             progress: snapshot.progress(of: run)))
            }
        }
        guard !runs.isEmpty else { return .idle(lastCheckedAt: inScope.map(\.fetchedAt).max()) }
        return .running(ordered(runs))
    }

    /// Running (or waiting for an approval) before queued; then the most
    /// recently started first; then by id for a stable order.
    static func ordered(_ runs: [TodayPipelineRun]) -> [TodayPipelineRun] {
        runs.sorted { lhs, rhs in
            let lhsQueued = TodayRunPresentation.phase(lhs.run, progress: lhs.progress) == .queued
            let rhsQueued = TodayRunPresentation.phase(rhs.run, progress: rhs.progress) == .queued
            if lhsQueued != rhsQueued { return !lhsQueued }
            let lhsStart = lhs.run.startedAt ?? .distantPast
            let rhsStart = rhs.run.startedAt ?? .distantPast
            if lhsStart != rhsStart { return lhsStart > rhsStart }
            return (lhs.repository.id, lhs.run.id) < (rhs.repository.id, rhs.run.id)
        }
    }

    /// The runs, empty unless `.running`.
    var runs: [TodayPipelineRun] {
        if case .running(let runs) = self { return runs }
        return []
    }

    /// The runs a widget of `size` lists: the first (most relevant) one when
    /// compact, up to `expandedLimit` when expanded.
    func visibleRuns(size: HomeWidgetSize) -> [TodayPipelineRun] {
        Array(runs.prefix(size == .compact ? 1 : Self.expandedLimit))
    }

    /// How many runs `visibleRuns(size:)` leaves out ("+N more").
    func hiddenCount(size: HomeWidgetSize) -> Int {
        runs.count - visibleRuns(size: size).count
    }
}
