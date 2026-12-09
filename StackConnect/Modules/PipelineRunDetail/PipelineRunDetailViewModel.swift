import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol PipelineRunDetailViewModelProtocol: ObservableObject {
    var uiState: PipelineRunDetailUiState { get }
    /// Reads the jobs (and, for a live run, the run again), selects the
    /// failing job and loads its excerpt.
    func load() async
    /// Pull to refresh: `load()`, tracked.
    func refresh() async
    /// A job was tapped: selects it and, when it failed, loads its excerpt.
    /// Tapping the selected job again collapses it.
    func select(_ job: CodePipelineJob)
    /// While the run is live: reads it and its jobs again every
    /// `pollInterval` (jobs not started move as they start), until it ends
    /// or the screen goes away (the task is cancelled).
    func pollWhileLive() async
}

// MARK: - UiState

/// The failing step's last lines, loaded on demand (never stored).
enum PipelineRunExcerptState: Equatable {
    case idle
    case loading
    case loaded(String)
    /// The job has no log to show (expired, none written).
    case unavailable
    case failed(String)
}

/// Why a job shows no log: it hasn't started, or never will.
enum PipelineRunPendingNote: Equatable {
    /// "Hasn't started yet: runs after Test." (a stage, or the jobs it needs).
    case runsAfter(String)
    case awaitsApproval
    case notStarted
    case didNotRun
}

struct PipelineRunDetailUiState {
    var run: CodePipelineRun {
        didSet { overview = CodePipelineRunOverview(run: run, jobs: jobs) }
    }
    let repository: CodeRepository
    let account: AccountModel
    var jobs: [CodePipelineJob] = [] {
        didSet { overview = CodePipelineRunOverview(run: run, jobs: jobs) }
    }
    /// The jobs grouped by stage, each with its display state, and the
    /// header's counts (kept in step with `run` and `jobs`).
    private(set) var overview = CodePipelineRunOverview.empty
    var selectedJobId: String?
    var excerpt: PipelineRunExcerptState = .idle
    var isLoading = false
    var hasLoaded = false
    /// The first job was picked (or not) once: later loads (pull to refresh,
    /// polling) keep what the user opened or closed.
    var hasSelected = false
    /// Why the jobs couldn't be read (the header still shows).
    var jobsError: String?

    init(run: CodePipelineRun, repository: CodeRepository, account: AccountModel) {
        self.run = run
        self.repository = repository
        self.account = account
    }

    var selectedJob: CodePipelineJob? {
        jobs.first { $0.id == selectedJobId }
    }

    func state(of job: CodePipelineJob) -> CodePipelineJobDisplayState {
        overview.state(of: job)
    }

    /// What a job that hasn't run says instead of a log; `nil` for a job
    /// that started.
    func pendingNote(for job: CodePipelineJob) -> PipelineRunPendingNote? {
        switch state(of: job) {
        case .manual:
            return .awaitsApproval
        case .notRun:
            return .didNotRun
        case .waiting, .queued:
            if let needs = job.waitsFor, !needs.isEmpty {
                return .runsAfter(needs.formatted(.list(type: .and)))
            }
            if let stage = overview.previousStage(of: job) {
                return .runsAfter(stage)
            }
            return .notStarted
        default:
            return nil
        }
    }

    /// The commit, 7 characters.
    var shortSHA: String? {
        run.commitSHA.map { String($0.prefix(7)) }
    }

    /// Start to finish, or to `now` while it runs.
    func duration(now: Date) -> TimeInterval? {
        guard let start = run.startedAt else { return nil }
        let end = run.finishedAt ?? (run.isLive ? now : nil)
        return end.map { max(0, $0.timeIntervalSince(start)) }
    }

    /// The page "Open in …" opens: the run's, else the repository's.
    var webURL: URL? {
        CodeHostWebURL.sanitized(run.webURL) ?? CodeHostWebURL.sanitized(repository.webURL)
    }
}

// MARK: - Implementation

/// One CI run of a watched repository (plan `today.md` §8, prototype board
/// 2), read only (§11 default 4): header, jobs, the failing step's last lines
/// (loaded when its job is selected, kept in memory only) and the run on its
/// host.
@MainActor
final class PipelineRunDetailViewModel: PipelineRunDetailViewModelProtocol {

    @Published private(set) var uiState: PipelineRunDetailUiState

    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking
    /// Excerpts already read, by job id (this screen's life only).
    private var excerpts: [String: PipelineRunExcerptState] = [:]
    /// How often a live run is read again (`pollWhileLive`).
    private let pollInterval: Duration
    private var provider: (any CodeHostProviding)?
    /// The excerpt being read, if any (tests await it).
    private(set) var excerptTask: Task<Void, Never>?

    init(
        run: CodePipelineRun,
        repository: CodeRepository,
        account: AccountModel,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        pollInterval: Duration = TodayLiveRefresher.interval
    ) {
        self.uiState = PipelineRunDetailUiState(run: run, repository: repository, account: account)
        self.pollInterval = pollInterval
        self.keychain = keychain
        self.analytics = analytics
        self.providers = providers ?? BackendEnvironment.codeHostProviders
    }

    func load() async {
        await performLoad()
    }

    func refresh() async {
        excerpts = [:]
        await performLoad()
        let failed = uiState.jobsError != nil
        analytics.track(.action(.refresh, on: .pipelineRunDetail, result: failed ? .failure : .success))
    }

    func select(_ job: CodePipelineJob) {
        if uiState.selectedJobId == job.id {
            uiState.selectedJobId = nil
            excerptTask = nil
            uiState.excerpt = .idle
            return
        }
        uiState.selectedJobId = job.id
        loadExcerptIfNeeded(for: job)
    }

    func pollWhileLive() async {
        while uiState.run.isLive, !Task.isCancelled {
            do {
                try await Task.sleep(for: pollInterval)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await performLoad()
        }
    }

    // MARK: - Loading

    private func performLoad() async {
        guard let provider = provider ?? providers.makeProvider(for: uiState.account, keychain: keychain) else {
            uiState.jobsError = String(localized: "No credentials found for this account.")
            uiState.hasLoaded = true
            return
        }
        self.provider = provider
        uiState.isLoading = true
        defer {
            uiState.isLoading = false
            uiState.hasLoaded = true
        }
        let repository = uiState.repository
        if uiState.run.isLive, let fresh = try? await provider.pipelineRun(id: uiState.run.id, in: repository) {
            uiState.run = fresh
        }
        do {
            uiState.jobs = try await provider.pipelineJobs(of: uiState.run, in: repository)
            uiState.jobsError = nil
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[PipelineRunDetail] Jobs failed: \(codeHostError.category, privacy: .public)")
            uiState.jobsError = codeHostError.message(host: repository.host)
            return
        }
        let selected = uiState.hasSelected ? uiState.selectedJob : Self.defaultJob(in: uiState.jobs)
        uiState.selectedJobId = selected?.id
        uiState.hasSelected = true
        if let selected {
            loadExcerptIfNeeded(for: selected)
            await excerptTask?.value
        } else {
            uiState.excerpt = .idle
        }
    }

    /// The job to show first: the first that failed the run, else the
    /// first that failed (allowed to), else none (the stages show every job
    /// with its state; a tap opens one).
    static func defaultJob(in jobs: [CodePipelineJob]) -> CodePipelineJob? {
        jobs.first { $0.status == .failed && !$0.allowsFailure }
            ?? jobs.first { $0.status == .failed }
    }

    private func loadExcerptIfNeeded(for job: CodePipelineJob) {
        excerptTask = nil
        guard job.status == .failed else {
            uiState.excerpt = .idle
            return
        }
        if let cached = excerpts[job.id] {
            uiState.excerpt = cached
            return
        }
        guard let provider else { return }
        uiState.excerpt = .loading
        let repository = uiState.repository
        excerptTask = Task {
            let state: PipelineRunExcerptState
            do {
                let text = try await provider.failingLogExcerpt(of: job, in: repository)
                state = text.map(PipelineRunExcerptState.loaded) ?? .unavailable
            } catch {
                let codeHostError = CodeHostError.from(error)
                Log.print.error("[PipelineRunDetail] Excerpt failed: \(codeHostError.category, privacy: .public)")
                state = .failed(codeHostError.message(host: repository.host))
            }
            if case .failed = state {} else { excerpts[job.id] = state }
            // Another job may have been selected meanwhile.
            if uiState.selectedJobId == job.id {
                uiState.excerpt = state
            }
        }
    }
}
