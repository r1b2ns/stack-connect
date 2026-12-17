import ActivityKit
import Foundation

/// Sends the relay the full job list of a GitHub run the app just read
/// (`POST /v1/run-jobs`), so the run's CI Live Activity on this device shows
/// the jobs whose webhook events the relay never got (a webhook created
/// after the run started misses the jobs' `queued` events: a job waiting
/// for a runner was never drawn, while the in-app card, which reads the
/// GitHub API, showed it).
///
/// Fire and forget: never blocks the caller, failures are logged and
/// ignored. Sent only for a live GitHub run with an active CI Live Activity
/// on this device, when its jobs (ids and states) changed since the last
/// send for that run, at most once per `minimumInterval` per run.
@MainActor
protocol CIRunJobsReporting: AnyObject, Sendable {
    /// `jobs` were just read from GitHub for `run` of `repository`, with
    /// the token of account `accountId`. The send in flight, if one
    /// started (tests await it).
    @discardableResult
    func report(jobs: [CodePipelineJob], of run: CodePipelineRun, in repository: CodeRepository, accountId: String) -> Task<Void, Never>?
}

/// The run keys (`CIRunActivityAttributes.runKey`) of the CI Live
/// Activities on this device still following their run.
@MainActor
protocol CIRunActivityKeysProviding: Sendable {
    func activeRunKeys() -> Set<String>
}

/// `CIRunActivityKeysProviding` over ActivityKit: active (or stale)
/// activities whose state isn't final.
struct ActivityKitCIRunActivityKeys: CIRunActivityKeysProviding {
    func activeRunKeys() -> Set<String> {
        Set(Activity<CIRunActivityAttributes>.activities
            .filter { ($0.activityState == .active || $0.activityState == .stale) && !$0.content.state.isFinal }
            .map(\.attributes.runKey))
    }
}

@MainActor
final class CIRunJobsReporter: CIRunJobsReporting {

    static let shared = CIRunJobsReporter()

    /// At most one send per run within this many seconds.
    static let minimumInterval: TimeInterval = 10

    private let injectedRelay: (any PushRelayClienting)?
    private let activities: any CIRunActivityKeysProviding
    private let now: () -> Date

    /// What was last sent per run key, and when.
    private struct Sent {
        var signature: [String]?
        var at: Date
    }
    private var lastSent: [String: Sent] = [:]
    private var inFlight: Set<String> = []

    init(relay: (any PushRelayClienting)? = nil,
         activities: any CIRunActivityKeysProviding = ActivityKitCIRunActivityKeys(),
         now: @escaping () -> Date = { Date() }) {
        self.injectedRelay = relay
        self.activities = activities
        self.now = now
    }

    /// Built on first use: the DEBUG fake data mode swaps the backends at
    /// launch, before.
    private var relay: any PushRelayClienting { injectedRelay ?? BackendEnvironment.pushRelay }

    @discardableResult
    func report(jobs: [CodePipelineJob], of run: CodePipelineRun, in repository: CodeRepository, accountId: String) -> Task<Void, Never>? {
        guard let request = prepare(jobs: jobs, of: run, in: repository, accountId: accountId) else { return nil }
        return Task { [weak self] in await self?.send(request) }
    }

    /// The request to send now, recorded as sent; `nil` when nothing is
    /// due (another host, a finished run, no activity, unchanged, too soon).
    func prepare(jobs: [CodePipelineJob], of run: CodePipelineRun, in repository: CodeRepository, accountId: String) -> PushRelayRunJobs? {
        guard repository.host == .github else { return nil }
        let runKey = CIRunActivityAttributes.runKey(accountId: accountId, repositoryId: repository.id, runId: run.id)
        guard run.isLive else {
            lastSent[runKey] = nil
            return nil
        }
        // ActivityKit first: in a unit-test host there is none, and the
        // real relay is never reached.
        guard activities.activeRunKeys().contains(runKey) else { return nil }
        let relay = relay
        guard relay.isConfigured, relay.isRegistered else { return nil }
        let relayJobs = Array(jobs.filter { $0.isPlaceholder != true }.compactMap(Self.relayJob).prefix(PushRelayRunJobs.maxJobs))
        guard !relayJobs.isEmpty else { return nil }
        let attempt = Self.attempt(of: jobs)
        let signature = ["attempt=\(attempt)"] + relayJobs.map { "\($0.id)=\($0.state.rawValue)" }
        guard !inFlight.contains(runKey) else { return nil }
        let date = now()
        if let last = lastSent[runKey] {
            if last.signature == signature { return nil }
            if date.timeIntervalSince(last.at) < Self.minimumInterval { return nil }
        }
        lastSent[runKey] = Sent(signature: signature, at: date)
        inFlight.insert(runKey)
        return PushRelayRunJobs(runKey: runKey, attempt: attempt, jobs: relayJobs)
    }

    /// `POST /v1/run-jobs`. 404 (the relay doesn't follow the run, or has
    /// no hook for the repository) is harmless; any other failure is
    /// logged and the same list is sent again on a later read.
    func send(_ request: PushRelayRunJobs) async {
        defer { inFlight.remove(request.runKey) }
        do {
            try await relay.reportRunJobs(request)
        } catch PushRelayError.notFound {
            Log.print.debug("[PushRelay] Run jobs: the relay doesn't follow this run (ignored)")
        } catch {
            lastSent[request.runKey]?.signature = nil
            Log.print.notice("[PushRelay] Run jobs not sent: \(PushRelayError.from(error).category, privacy: .public)")
        }
    }

    // MARK: - Mapping

    /// The run attempt the jobs belong to (GitHub lists the latest
    /// attempt's), 1 when unknown, within the relay's range.
    static func attempt(of jobs: [CodePipelineJob]) -> Int {
        let attempt = jobs.compactMap(\.attempt).max() ?? 1
        return min(max(attempt, PushRelayRunJobs.attemptRange.lowerBound), PushRelayRunJobs.attemptRange.upperBound)
    }

    /// `job` as the relay takes it; `nil` when its id or name can't be sent.
    static func relayJob(_ job: CodePipelineJob) -> PushRelayRunJobs.Job? {
        guard !job.id.isEmpty, job.id.count <= PushRelayRunJobs.maxIdLength else { return nil }
        let name = job.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        return PushRelayRunJobs.Job(id: job.id, name: String(name.prefix(PushRelayRunJobs.maxNameLength)),
                                    state: relayState(of: job),
                                    startedAt: job.startedAt.map { Int($0.timeIntervalSince1970) })
    }

    /// The relay's state of a GitHub job, the same mapping as the relay's
    /// own (`jobState` of its GitHub parser), from the job's GitHub
    /// `status` / `conclusion`: `rawStatus` holds the conclusion once the
    /// job completed, its status before.
    static func relayState(of job: CodePipelineJob) -> PushRelayRunJobs.State {
        if job.state == .completed {
            switch job.rawStatus {
            case "success":              return .succeeded
            case "failure", "timed_out": return .failed
            case "cancelled":            return .cancelled
            case "skipped":              return .skipped
            default:                     return .neutral
            }
        }
        switch job.rawStatus {
        case "queued", "requested", "pending": return .queued
        case "waiting":                        return .manual   // an environment waits for a reviewer
        case "in_progress":                    return .running
        default:
            // Not a GitHub status word (a cached job): its folded state.
            if job.hold == .manualApproval { return .manual }
            return job.state == .running ? .running : .queued
        }
    }
}
