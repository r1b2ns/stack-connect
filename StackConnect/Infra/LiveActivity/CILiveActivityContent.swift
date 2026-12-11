import Foundation

/// One CI run the Live Activities may follow: what the app stored (or just
/// read) about it. Built from `CodeHostRepositorySnapshot`s by
/// `CILiveActivityCenter`, or from a run a CI action returned.
struct CILiveRunCandidate: Equatable, Sendable {
    let accountId: String
    let repository: CodeRepository
    var run: CodePipelineRun
    /// The run's stages (or jobs), when the sync read them.
    var progress: CodePipelineRunProgress?
    /// Other runs of the same repository (newest first), for the duration
    /// estimate.
    var history: [CodePipelineRun] = []

    var runKey: String {
        CIRunActivityAttributes.runKey(accountId: accountId, repositoryId: repository.id, runId: run.id)
    }

    /// Every run of `snapshots`, with its stages and its repository's other
    /// runs.
    static func all(in snapshots: [CodeHostRepositorySnapshot]) -> [CILiveRunCandidate] {
        snapshots.flatMap { snapshot in
            snapshot.runs.map { run in
                CILiveRunCandidate(accountId: snapshot.accountId, repository: snapshot.repository, run: run,
                                   progress: snapshot.progress(of: run), history: snapshot.runs)
            }
        }
    }
}

/// What a CI Live Activity shows, built from a run (pure, unit tested).
enum CILiveActivityContent {

    /// A live activity not updated for this long reads "Open the app to
    /// refresh" (`ActivityContent.staleDate`) instead of showing a step that
    /// may have ended long ago. The background refresh asks for at least
    /// 30 minutes between runs (`AppDelegate.refreshEarliestInterval`), and
    /// iOS often waits longer, so most gaps between background updates end
    /// stale: that is the honest reading.
    static let staleInterval: TimeInterval = 20 * 60

    /// Previous runs averaged for the expected end.
    static let historyLimit = 5

    static func attributes(for candidate: CILiveRunCandidate) -> CIRunActivityAttributes {
        let run = candidate.run
        let repository = candidate.repository
        let link = DeepLink.pipelineRun(accountId: candidate.accountId, repositoryId: repository.id, runId: run.id).url
        return CIRunActivityAttributes(
            runKey: candidate.runKey,
            accountId: candidate.accountId,
            repositoryId: repository.id,
            runId: run.id,
            host: CIRunActivityAttributes.Host(rawValue: repository.host.rawValue) ?? .github,
            repositoryName: repository.fullPath,
            workflowName: truncated(run.name ?? repository.name, limit: maxLineLength),
            ref: run.branch.map { truncated($0, limit: maxLineLength) },
            runNumber: run.runNumber.map { $0.hasPrefix("#") ? $0 : "#\($0)" },
            deepLink: CILiveActivityLink.marked(link),
            title: truncated(TodayRunPresentation.title(run, repository: repository), limit: maxLineLength),
            triggerLine: TodayRunPresentation.triggerLine(run, host: repository.host).map { truncated($0, limit: maxLineLength) },
            repositoryShortName: truncated(repository.name, limit: maxLineLength)
        )
    }

    /// The longest workflow name, branch, title, trigger or repository name
    /// the attributes carry
    /// (ActivityKit caps attributes and state together at 4 KB; one line
    /// shows far less).
    static let maxLineLength = 80

    static func state(for candidate: CILiveRunCandidate, now: Date) -> CIRunActivityAttributes.ContentState {
        let run = candidate.run
        let phase = phase(of: run, progress: candidate.progress)
        var state = CIRunActivityAttributes.ContentState(
            phase: phase,
            startedAt: run.startedAt,
            finishedAt: phase.isFinal ? (run.finishedAt ?? now) : nil,
            updatedAt: now
        )
        guard !phase.isFinal else {
            state.completedFraction = 1
            return state
        }
        if let progress = candidate.progress, !progress.segments.isEmpty {
            let counts = progress.segments.map { $0.foldedCount ?? 1 }
            let total = counts.reduce(0, +)
            let done = zip(progress.segments, counts).filter { isDone($0.0.state) }.map(\.1).reduce(0, +)
            state.stepCount = total
            state.completedFraction = total > 0 ? Double(done) / Double(total) : nil
            if let index = progress.currentIndex {
                let segment = progress.segments[index]
                state.currentStep = segment.job ?? segment.name
                state.stepIndex = counts.prefix(index).reduce(0, +) + 1
                state.currentStage = segment.name.map { truncated($0) }
                state.currentJob = segment.job.map { truncated($0) }
            }
            state.stages = stages(of: progress)
            state.stagesLabel = truncated(TodayRunPresentation.stripLabel(run, progress: progress), limit: 60)
        }
        if phase == .running, let startedAt = run.startedAt,
           let expected = expectedDuration(of: run, history: candidate.history) {
            let end = startedAt.addingTimeInterval(expected)
            // Past the estimate: no auto-filling bar (it would sit full and
            // lie); the stage fraction (if any) shows instead.
            if end > now { state.expectedEndAt = end }
        }
        return state
    }

    /// The most stages a state carries (ActivityKit caps a state at 4 KB);
    /// the sync already folds a run past `CodePipelineRunProgress.
    /// maxSegments`, this only guards the payload.
    static let maxStages = 8
    /// The longest stage or job name a state carries.
    static let maxNameLength = 24

    /// The run's stages as the Home widget draws them (the same mapping,
    /// `TodayRunPresentation.stages`), names shortened, at most `maxStages`.
    static func stages(of progress: CodePipelineRunProgress) -> [StackStageStrip.Stage] {
        TodayRunPresentation.stages(progress).prefix(maxStages).map { stage in
            var stage = stage
            stage.title = stage.title.map { truncated($0) }
            return stage
        }
    }

    /// `text` cut to `limit` characters, an ellipsis marking the cut.
    static func truncated(_ text: String, limit: Int = maxNameLength) -> String {
        guard text.count > limit else { return text }
        return String(text.prefix(limit - 1)) + "…"
    }

    /// `nil` for a final state (shown until dismissed, never stale).
    static func staleDate(for state: CIRunActivityAttributes.ContentState) -> Date? {
        state.isFinal ? nil : state.updatedAt.addingTimeInterval(staleInterval)
    }

    static func phase(of run: CodePipelineRun, progress: CodePipelineRunProgress?) -> CIRunActivityAttributes.Phase {
        switch run.status {
        case .queued:    return .queued
        case .running:   return progress?.isAwaitingApproval == true ? .waitingForApproval : .running
        case .succeeded: return .succeeded
        case .failed:    return .failed
        case .cancelled: return .cancelled
        case .skipped, .neutral: return .finished
        }
    }

    /// The median duration of the last `historyLimit` passed runs of the same
    /// workflow on the same branch, else of the same workflow on any branch;
    /// `nil` without any.
    static func expectedDuration(of run: CodePipelineRun, history: [CodePipelineRun]) -> TimeInterval? {
        let finished = history.filter { $0.id != run.id && $0.status == .succeeded }
        let sameBranch = finished.filter { $0.workflowBranchKey == run.workflowBranchKey }
        let workflowKey = run.workflowId ?? run.name
        let sameWorkflow = finished.filter { ($0.workflowId ?? $0.name) == workflowKey }
        for pool in [sameBranch, sameWorkflow] {
            let durations = pool
                .sorted { ($0.startedAt ?? .distantPast) > ($1.startedAt ?? .distantPast) }
                .compactMap { run -> TimeInterval? in
                    guard let start = run.startedAt, let end = run.finishedAt, end > start else { return nil }
                    return end.timeIntervalSince(start)
                }
                .prefix(historyLimit)
                .sorted()
            guard !durations.isEmpty else { continue }
            let middle = durations.count / 2
            return durations.count.isMultiple(of: 2) ? (durations[middle - 1] + durations[middle]) / 2 : durations[middle]
        }
        return nil
    }

    private static func isDone(_ state: CodePipelineJobDisplayState) -> Bool {
        switch state {
        case .succeeded, .failed, .skipped, .neutral, .cancelled, .notRun: return true
        case .running, .queued, .waiting, .manual:                         return false
        }
    }
}

/// Marks the Live Activity's URL so the app tells its taps from other
/// `stackconnect://` URLs (`DeepLinkSource(openedURL:)` reads `source=widget`,
/// like the home-screen widgets: the activity is drawn by the widget
/// extension).
enum CILiveActivityLink {
    static func marked(_ url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        var items = components.queryItems ?? []
        if !items.contains(where: { $0.name == DeepLinkSource.queryItemName }) {
            items.append(URLQueryItem(name: DeepLinkSource.queryItemName, value: DeepLinkSource.widgetQueryValue))
        }
        components.queryItems = items
        return components.url ?? url
    }
}
