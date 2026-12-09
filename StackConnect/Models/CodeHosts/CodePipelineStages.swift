import Foundation

// MARK: - Job display state

/// What a job row of the run detail says (plan `code-navigation.md`: every
/// stage and job of a run is shown, including the ones not started yet):
/// the job's state and conclusion, its `hold`, and whether the run is over.
///
/// Stored in Today's snapshot (`CodePipelineRunProgress`): decoding is
/// tolerant, an unknown raw value reads as `.queued`.
enum CodePipelineJobDisplayState: String, Codable, Hashable, Sendable, CaseIterable {
    case succeeded
    case failed
    case running
    /// Queued, about to start.
    case queued
    /// Waits for an earlier stage, or for the jobs it needs.
    case waiting
    /// Waits for someone to start or approve it.
    case manual
    /// Never ran and won't: the run is over (an earlier stage failed, the
    /// run was cancelled).
    case notRun
    case cancelled
    /// Skipped by a condition while the run passed.
    case skipped
    /// Finished, neither passed nor failed.
    case neutral

    /// Hasn't started: no log to show.
    var hasNotStarted: Bool {
        switch self {
        case .queued, .waiting, .manual, .notRun: return true
        default:                                  return false
        }
    }

    /// Finished, whatever the outcome (counted as done by the header).
    var isFinished: Bool {
        switch self {
        case .succeeded, .failed, .cancelled, .skipped, .neutral: return true
        default:                                                 return false
        }
    }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = CodePipelineJobDisplayState(rawValue: raw) ?? .queued
    }
}

extension CodePipelineJob {

    /// The row's state within `run`. A job skipped while the run failed or
    /// was cancelled, or still queued in a finished run, didn't run because
    /// of what happened before it: "Not run". A manual job stays manual (it
    /// can still be started on GitLab).
    func displayState(in run: CodePipelineRun) -> CodePipelineJobDisplayState {
        let runIsOver = run.state == .completed
        let runDidNotPass = runIsOver && (run.conclusion == .failed || run.conclusion == .cancelled)
        switch state {
        case .running:
            return .running
        case .queued:
            if hold == .manualApproval { return .manual }
            if runIsOver { return .notRun }
            return hold == .previousStage ? .waiting : .queued
        case .completed:
            switch conclusion {
            case .succeeded?: return .succeeded
            case .failed?:    return .failed
            case .cancelled?: return .cancelled
            case .skipped?:   return runDidNotPass ? .notRun : .skipped
            case .neutral?, nil: return .neutral
            }
        }
    }
}

// MARK: - Stages

/// The jobs of one stage, in the host's order, with a summary state
/// (prototype board RunDetail: "Stage · Build", "Failed"). A host without
/// stages (GitHub) gives one group without a name.
struct CodePipelineStageGroup: Identifiable, Hashable, Sendable {
    /// The stage's name; `nil` for jobs without a stage.
    let name: String?
    var jobs: [CodePipelineJob]
    /// The display state of each job of `jobs`, by job id.
    var states: [String: CodePipelineJobDisplayState]
    var summary: CodePipelineJobDisplayState

    var id: String { name ?? "" }

    func state(of job: CodePipelineJob) -> CodePipelineJobDisplayState {
        states[job.id] ?? .queued
    }

    /// One state for a stage: a failure wins (an allowed failure doesn't
    /// count), then what's live, then what's waiting; a stage where nothing
    /// ran is "Not run".
    static func summary(of jobs: [CodePipelineJob], states: [String: CodePipelineJobDisplayState]) -> CodePipelineJobDisplayState {
        let values = jobs.map { job -> CodePipelineJobDisplayState in
            let state = states[job.id] ?? .queued
            return state == .failed && job.allowsFailure ? .neutral : state
        }
        guard !values.isEmpty else { return .neutral }
        for candidate in [CodePipelineJobDisplayState.failed, .running, .queued, .waiting, .manual] where values.contains(candidate) {
            return candidate
        }
        if values.allSatisfy({ $0 == .notRun }) { return .notRun }
        for candidate in [CodePipelineJobDisplayState.cancelled, .succeeded, .neutral] where values.contains(candidate) {
            return candidate
        }
        return .skipped
    }
}

/// The header's count of jobs (prototype: "Failed · 2 of 7 jobs").
enum CodePipelineJobsSummary: Hashable, Sendable {
    /// The run failed: how many jobs failed out of all.
    case failed(Int, of: Int)
    /// The run is live or was cancelled: how many jobs are done out of all.
    case finished(Int, of: Int)
    /// The run passed (or ended otherwise): how many jobs it has.
    case total(Int)
}

/// A run's jobs grouped by stage in the host's order, with each job's
/// display state, each stage's summary and the header's counts.
struct CodePipelineRunOverview: Hashable, Sendable {

    let stages: [CodePipelineStageGroup]
    /// `nil` when the run has no job yet.
    let jobsSummary: CodePipelineJobsSummary?
    /// The named stages where nothing ran in a finished run ("Deploy not
    /// run").
    let notRunStages: [String]

    static let empty = CodePipelineRunOverview(stages: [], jobsSummary: nil, notRunStages: [])

    /// The jobs grouped by `stage`, stages in order of first appearance (the
    /// adapters list jobs stage by stage); jobs without a stage form a group
    /// without a name.
    init(run: CodePipelineRun, jobs: [CodePipelineJob]) {
        var order: [String?] = []
        var grouped: [String: [CodePipelineJob]] = [:]
        for job in jobs {
            let key = job.stage ?? ""
            if grouped[key] == nil { order.append(job.stage) }
            grouped[key, default: []].append(job)
        }
        var states: [String: CodePipelineJobDisplayState] = [:]
        for job in jobs { states[job.id] = job.displayState(in: run) }
        let stages = order.map { name -> CodePipelineStageGroup in
            let stageJobs = grouped[name ?? ""] ?? []
            let stageStates = states.filter { id, _ in stageJobs.contains { $0.id == id } }
            return CodePipelineStageGroup(name: name, jobs: stageJobs, states: stageStates,
                                          summary: CodePipelineStageGroup.summary(of: stageJobs, states: stageStates))
        }
        self.stages = stages
        self.notRunStages = run.state == .completed ? stages.filter { $0.summary == .notRun }.compactMap(\.name) : []
        if jobs.isEmpty {
            self.jobsSummary = nil
        } else {
            let values = jobs.map { states[$0.id] ?? .queued }
            switch run.status {
            case .failed:
                self.jobsSummary = .failed(values.filter { $0 == .failed }.count, of: jobs.count)
            case .running, .queued, .cancelled:
                self.jobsSummary = .finished(values.filter(\.isFinished).count, of: jobs.count)
            case .succeeded, .skipped, .neutral:
                self.jobsSummary = .total(jobs.count)
            }
        }
    }

    private init(stages: [CodePipelineStageGroup], jobsSummary: CodePipelineJobsSummary?, notRunStages: [String]) {
        self.stages = stages
        self.jobsSummary = jobsSummary
        self.notRunStages = notRunStages
    }

    /// Whether the host groups jobs in stages (GitLab, Azure DevOps).
    var hasStages: Bool {
        stages.contains { $0.name != nil }
    }

    func state(of job: CodePipelineJob) -> CodePipelineJobDisplayState {
        for stage in stages {
            if let state = stage.states[job.id] { return state }
        }
        return .queued
    }

    /// The stage before `job`'s ("runs after Test"); `nil` for the first
    /// stage or without stages.
    func previousStage(of job: CodePipelineJob) -> String? {
        guard let name = job.stage, let index = stages.firstIndex(where: { $0.name == name }), index > 0 else { return nil }
        return stages[index - 1].name
    }
}
