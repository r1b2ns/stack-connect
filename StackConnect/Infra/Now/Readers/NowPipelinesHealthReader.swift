import Foundation

/// CI/CD health's rows (plan `now-tab.md` §6.2, D7): one row per watched
/// repository with runs in the code host snapshot (the last 24 hours the sync
/// keeps), from `NowCodeHostData`:
///
/// - the run strip: the latest `stripLength` completed runs of the default
///   branch (every branch when the default one has none), oldest first;
/// - the latest run's status (live runs included).
///
/// Repositories whose latest run failed come first, then the ones running,
/// then the newest. The same repository reached through two accounts shows
/// once. Each row opens the repository's runs (§4.2, `codeRuns`).
enum NowPipelinesHealthReader {

    /// Runs in a strip (prototype: "last 10 runs").
    static let stripLength = 10

    static func rows(_ data: NowCodeHostData) -> [NowWidgetRow] {
        var seen = Set<String>()
        var rows: [(rank: Int, row: NowWidgetRow)] = []
        for snapshot in data.snapshots where !snapshot.runs.isEmpty {
            guard seen.insert(snapshot.repository.id).inserted, let item = item(snapshot) else { continue }
            let rank: Int
            switch item.latest {
            case .failed:           rank = 0
            case .running, .queued: rank = 1
            default:                rank = 2
            }
            rows.append((rank, NowWidgetRow(
                id: "pipelines.\(snapshot.accountId).\(snapshot.repository.id)",
                date: item.latestDate,
                accountId: snapshot.accountId,
                content: .pipelineHealth(item),
                destination: .codeRuns(snapshot.repository, accountId: snapshot.accountId)
            )))
        }
        return rows.sorted { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            if lhs.row.date != rhs.row.date { return (lhs.row.date ?? .distantPast) > (rhs.row.date ?? .distantPast) }
            return lhs.row.id < rhs.row.id
        }
        .map(\.row)
    }

    /// One repository's health. Internal for tests.
    static func item(_ snapshot: CodeHostRepositorySnapshot) -> NowPipelineHealthItem? {
        let byDate = snapshot.runs.sorted { (date($0), $0.id) > (date($1), $1.id) }
        guard let latest = byDate.first else { return nil }
        let branch = snapshot.repository.defaultBranch
        let completed = byDate.filter { !$0.isLive }
        let onBranch = completed.filter { branch != nil && $0.branch == branch }
        let strip = (onBranch.isEmpty ? completed : onBranch).prefix(stripLength).reversed().map(\.status)
        return NowPipelineHealthItem(
            repository: snapshot.repository,
            branch: onBranch.isEmpty ? nil : branch,
            strip: Array(strip),
            latest: latest.status,
            latestDate: date(latest)
        )
    }

    private static func date(_ run: CodePipelineRun) -> Date {
        run.finishedAt ?? run.startedAt ?? .distantPast
    }
}
