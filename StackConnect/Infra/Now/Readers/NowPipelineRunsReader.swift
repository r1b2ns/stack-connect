import Foundation

/// The runs list of Numbers' Pipelines tile: exactly the runs the tile counts
/// (`CodeHostTodayProvider.countedRuns`: the last 24 hours, running, queued,
/// passed or failed, every watched repository once), newest first (ties by
/// row id). Each row opens the run's detail.
enum NowPipelineRunsReader {

    static func rows(_ data: NowCodeHostData, now: Date) -> [NowWidgetRow] {
        CodeHostTodayProvider.countedRuns(snapshots: data.snapshots, now: now)
            .map { snapshot, run in
                NowWidgetRow(
                    id: "run.\(snapshot.accountId).\(snapshot.repository.id).\(run.id)",
                    date: run.startedAt ?? snapshot.fetchedAt,
                    accountId: snapshot.accountId,
                    content: .pipelineRun(NowPipelineRunItem(run: run, repository: snapshot.repository,
                                                             date: run.startedAt ?? snapshot.fetchedAt)),
                    destination: .pipelineRun(run: run, repository: snapshot.repository, accountId: snapshot.accountId)
                )
            }
            .sorted { lhs, rhs in
                if lhs.date != rhs.date { return (lhs.date ?? .distantPast) > (rhs.date ?? .distantPast) }
                return lhs.id < rhs.id
            }
    }
}
