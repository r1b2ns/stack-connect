#if DEBUG
import Foundation

/// The CI write actions of the fake data mode, kept in memory for the
/// session (plan `code-navigation.md`, phase 5): a restarted, cancelled or
/// dispatched run moves on as the screens read it again, so the run detail
/// shows queued → running → passed.
///
/// Each action records the run (and its jobs) as it was. Every read of the
/// run (`observe`: the run detail's reload and polls, the Runs list, the
/// repository home) moves it one phase on, at most once every
/// `minimumStep` seconds so the reads of one screen load count once:
///
/// - phase 0: the jobs that run again are queued (later stages wait);
/// - phase 1…n: one stage at a time runs, the earlier ones passed;
/// - last: every job passed, the run succeeded.
///
/// A cancelled run ends at once (its live jobs cancelled). Restart all on
/// GitLab / Azure DevOps and a dispatch add a new run (`addedRuns`).
actor FakeCIWriteStore {

    static let shared = FakeCIWriteStore()

    /// The least time between two phases.
    static let minimumStep: TimeInterval = 2

    enum Mode: Sendable {
        /// The failed jobs, and the jobs of the stages that didn't run.
        case restartFailed
        /// Every job (restart all, a dispatch).
        case runAll
        case cancel
    }

    struct Entry: Sendable {
        let repositoryId: String
        /// The run as it was before the action (a new run: as created).
        let run: CodePipelineRun
        let jobs: [CodePipelineJob]
        let mode: Mode
        let actedAt: Date
        /// Added to the runs list (restart all on GitLab / Azure DevOps, a
        /// dispatch).
        let isNew: Bool
        var phase = 0
        var lastStep: Date
    }

    private var entries: [String: Entry] = [:]
    private let now: @Sendable () -> Date

    init(now: @escaping @Sendable () -> Date = { Date() }) {
        self.now = now
    }

    private static func key(_ host: CodeHostKind, _ runId: String) -> String {
        "\(host.rawValue)|\(runId)"
    }

    // MARK: - Recording

    func record(_ mode: Mode, run: CodePipelineRun, jobs: [CodePipelineJob], host: CodeHostKind, repositoryId: String, isNew: Bool = false) {
        let date = now()
        entries[Self.key(host, run.id)] = Entry(repositoryId: repositoryId, run: run, jobs: jobs, mode: mode,
                                                actedAt: date, isNew: isNew, lastStep: date)
    }

    /// Whether `runId` was acted on this session.
    func hasEntry(host: CodeHostKind, runId: String) -> Bool {
        entries[Self.key(host, runId)] != nil
    }

    /// Forgets everything (tests).
    func reset() {
        entries = [:]
    }

    // MARK: - Reading

    /// `run` as the actions made it, one phase further when enough time
    /// passed; `run` unchanged when nothing was done to it.
    func observe(_ run: CodePipelineRun, host: CodeHostKind) -> CodePipelineRun {
        let key = Self.key(host, run.id)
        guard var entry = entries[key] else { return run }
        let date = now()
        if date.timeIntervalSince(entry.lastStep) >= Self.minimumStep, entry.phase < Self.lastPhase(of: entry) {
            entry.phase += 1
            entry.lastStep = date
            entries[key] = entry
        }
        return Self.run(of: entry, now: date)
    }

    /// `run` as it stands, without moving it on.
    func current(_ run: CodePipelineRun, host: CodeHostKind) -> CodePipelineRun {
        guard let entry = entries[Self.key(host, run.id)] else { return run }
        return Self.run(of: entry, now: now())
    }

    /// The jobs of `run` as they stand; `jobs` when nothing was done to it.
    func jobs(of run: CodePipelineRun, host: CodeHostKind, base jobs: [CodePipelineJob]) -> [CodePipelineJob] {
        guard let entry = entries[Self.key(host, run.id)] else { return jobs }
        return Self.jobs(of: entry, now: now())
    }

    /// The runs the actions added to `repositoryId`, as they stand.
    func addedRuns(host: CodeHostKind, repositoryId: String) -> [CodePipelineRun] {
        let date = now()
        return entries.filter { $0.key.hasPrefix("\(host.rawValue)|") && $0.value.isNew && $0.value.repositoryId == repositoryId }
            .map { Self.run(of: $0.value, now: date) }
    }

    // MARK: - Simulation

    /// The stages (in order of first appearance; `nil` for jobs without
    /// one) holding a job that runs again.
    private static func stages(of entry: Entry) -> [String?] {
        var stages: [String?] = []
        for job in entry.jobs where reruns(job, in: entry) && !stages.contains(where: { $0 == job.stage }) {
            stages.append(job.stage)
        }
        return stages
    }

    private static func reruns(_ job: CodePipelineJob, in entry: Entry) -> Bool {
        switch entry.mode {
        case .runAll:        return true
        case .cancel:        return false
        case .restartFailed: return job.status == .failed || job.status == .skipped || job.status == .cancelled
        }
    }

    /// Queued (0), one phase per stage running, then done.
    private static func lastPhase(of entry: Entry) -> Int {
        entry.mode == .cancel ? 0 : max(1, stages(of: entry).count) + 1
    }

    private static func run(of entry: Entry, now: Date) -> CodePipelineRun {
        var run = entry.run
        switch entry.mode {
        case .cancel:
            run.state = .completed
            run.conclusion = .cancelled
            run.rawStatus = "cancelled"
            run.finishedAt = entry.actedAt
        case .restartFailed, .runAll:
            run.startedAt = entry.actedAt
            if entry.phase == 0 {
                run.state = .queued
                run.conclusion = nil
                run.rawStatus = "queued"
                run.finishedAt = nil
            } else if entry.phase < lastPhase(of: entry) {
                run.state = .running
                run.conclusion = nil
                run.rawStatus = "in_progress"
                run.finishedAt = nil
            } else {
                run.state = .completed
                run.conclusion = .succeeded
                run.rawStatus = "success"
                run.finishedAt = entry.lastStep
            }
        }
        return run
    }

    private static func jobs(of entry: Entry, now: Date) -> [CodePipelineJob] {
        if entry.mode == .cancel {
            return entry.jobs.map { job in
                guard job.state != .completed else { return job }
                var cancelled = job
                cancelled.state = .completed
                cancelled.conclusion = .cancelled
                cancelled.rawStatus = "cancelled"
                cancelled.finishedAt = job.startedAt == nil ? nil : entry.actedAt
                cancelled.hold = nil
                cancelled.steps = job.steps.map { step in
                    var step = step
                    if step.state != .completed {
                        step.state = .completed
                        step.conclusion = .cancelled
                    }
                    return step
                }
                return cancelled
            }
        }
        let stages = stages(of: entry)
        // The stage running in this phase (phase 1 → the first one).
        let active = entry.phase - 1
        return entry.jobs.map { job in
            guard reruns(job, in: entry), let index = stages.firstIndex(where: { $0 == job.stage }) else { return job }
            var copy = job
            copy.hold = nil
            copy.isPlaceholder = nil
            if entry.phase == 0 || index > active {
                copy.state = .queued
                copy.conclusion = nil
                copy.rawStatus = "queued"
                copy.startedAt = nil
                copy.finishedAt = nil
                copy.hold = index > max(active, 0) ? .previousStage : nil
                copy.steps = job.steps.map { step in
                    var step = step
                    step.state = .queued
                    step.conclusion = nil
                    return step
                }
            } else if index == active {
                copy.state = .running
                copy.conclusion = nil
                copy.rawStatus = "in_progress"
                copy.startedAt = entry.lastStep
                copy.finishedAt = nil
                copy.steps = job.steps.enumerated().map { offset, step in
                    var step = step
                    step.state = offset == 0 ? .running : .queued
                    step.conclusion = nil
                    return step
                }
            } else {
                copy.state = .completed
                copy.conclusion = .succeeded
                copy.rawStatus = "success"
                copy.startedAt = entry.actedAt
                copy.finishedAt = entry.lastStep
                copy.steps = job.steps.map { step in
                    var step = step
                    step.state = .completed
                    step.conclusion = .succeeded
                    return step
                }
            }
            return copy
        }
    }
}
#endif
