import Foundation

/// Where a live CI run stands, in a few segments: its stages (GitLab, Azure
/// DevOps) or, on a host without stages (GitHub), its jobs. Stored by the
/// sync for the runs still queued or running (`CodeHostRepositorySnapshot.
/// runProgress`), so Today's live run card draws the run's real stages
/// without a call of its own (plan `today.md` §7). Built from the run
/// detail's grouping (`CodePipelineRunOverview`, `displayState(in:)`):
/// no state logic of its own.
struct CodePipelineRunProgress: Codable, Hashable, Sendable {

    /// The most segments kept: past it, the last ones fold into one "+N"
    /// segment.
    static let maxSegments = 6

    /// One stage (or job) of the run.
    struct Segment: Codable, Hashable, Sendable {
        /// The stage's (or job's) name; `nil` for the folded tail.
        var name: String?
        var state: CodePipelineJobDisplayState
        /// The job running (or next) in it, when that says more than `name`:
        /// "Run UI tests" in the stage "Test", the job of the folded tail.
        var job: String?
        /// How many stages (or jobs) the folded tail holds; `nil` otherwise.
        var foldedCount: Int?
    }

    let runId: String
    /// In the host's order; at most `maxSegments`.
    var segments: [Segment]
    /// Segments are stages (`true`) or jobs (`false`).
    var isStages: Bool
    var fetchedAt: Date

    init(runId: String, segments: [Segment], isStages: Bool, fetchedAt: Date) {
        self.runId = runId
        self.segments = segments
        self.isStages = isStages
        self.fetchedAt = fetchedAt
    }

    /// `run`'s jobs grouped as the run detail groups them: one segment per
    /// named stage, else one per job; the tail past `maxSegments` folded.
    init(run: CodePipelineRun, jobs: [CodePipelineJob], fetchedAt: Date) {
        let overview = CodePipelineRunOverview(run: run, jobs: jobs)
        var states: [String: CodePipelineJobDisplayState] = [:]
        for group in overview.stages {
            states.merge(group.states) { first, _ in first }
        }
        let items: [Item]
        if overview.hasStages {
            items = overview.stages.map { group in
                let name = group.name ?? group.jobs.first?.name ?? ""
                let job = Self.activeJob(in: group.jobs, states: states)?.name
                return Item(name: name, jobs: group.jobs, state: group.summary, job: job == name ? nil : job)
            }
        } else {
            items = jobs.map { job in
                Item(name: job.name, jobs: [job], state: states[job.id] ?? .queued, job: nil)
            }
        }
        self.init(runId: run.id, segments: Self.folded(items, states: states), isStages: overview.hasStages, fetchedAt: fetchedAt)
    }

    // MARK: Reading

    /// The segment the run is at: the one running, else a failed one, else
    /// one waiting for approval, else the next to start; `nil` when every
    /// known segment is finished.
    var currentIndex: Int? {
        let order: [Set<CodePipelineJobDisplayState>] = [[.running], [.failed], [.manual], [.queued, .waiting]]
        for wanted in order {
            if let index = segments.firstIndex(where: { wanted.contains($0.state) }) { return index }
        }
        return nil
    }

    var current: Segment? {
        currentIndex.map { segments[$0] }
    }

    /// Nothing runs and a stage waits for someone to approve it (an Azure
    /// DevOps approval check, a GitLab manual job).
    var isAwaitingApproval: Bool {
        !segments.contains { $0.state == .running } && segments.contains { $0.state == .manual }
    }

    // MARK: Building

    private struct Item {
        let name: String
        let jobs: [CodePipelineJob]
        let state: CodePipelineJobDisplayState
        let job: String?
    }

    /// The job a segment is at: the running one, else the one waiting for
    /// approval, else a failed one, else the next to start.
    private static func activeJob(in jobs: [CodePipelineJob], states: [String: CodePipelineJobDisplayState]) -> CodePipelineJob? {
        let order: [Set<CodePipelineJobDisplayState>] = [[.running], [.manual], [.failed], [.queued, .waiting]]
        for wanted in order {
            if let job = jobs.first(where: { wanted.contains(states[$0.id] ?? .queued) }) { return job }
        }
        return nil
    }

    /// `items` as segments, the ones past `maxSegments - 1` folded into one
    /// whose state sums up their jobs (`CodePipelineStageGroup.summary`).
    private static func folded(_ items: [Item], states: [String: CodePipelineJobDisplayState]) -> [Segment] {
        let segments = { (items: ArraySlice<Item>) in
            items.map { Segment(name: $0.name, state: $0.state, job: $0.job, foldedCount: nil) }
        }
        guard items.count > maxSegments else { return segments(items[...]) }
        let kept = items.prefix(maxSegments - 1)
        let tail = items.dropFirst(maxSegments - 1)
        let jobs = tail.flatMap(\.jobs)
        let state = CodePipelineStageGroup.summary(of: jobs, states: states)
        let active = activeJob(in: jobs, states: states)
        return segments(kept) + [Segment(name: nil, state: state, job: active?.name, foldedCount: tail.count)]
    }
}
