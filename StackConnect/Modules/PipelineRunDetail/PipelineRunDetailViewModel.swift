import Combine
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
    /// Copies the run's branch; its button shows "Copied" for a moment.
    func copyBranch()
    /// Copies the run's full commit SHA (the button shows the short one);
    /// it shows "Copied" for a moment.
    func copySHA()

    // MARK: CI write actions (flag `codeHostCIWrites`)

    /// Confirmation, read-only sheet, token update, errors and toasts of the
    /// write actions (`.codeCIActions(_:)`; the confirmation is anchored to
    /// each button with `.codeCIConfirmation(_:for:)`).
    var ciActions: CodeCIActionCenter { get }
    /// "Restart Failed": its confirmation (or the read-only sheet).
    func requestRestartFailed()
    /// "Restart All": its confirmation (or the read-only sheet).
    func requestRestartAll()
    /// "Cancel Run": its confirmation (or the read-only sheet).
    func requestCancel()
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
    /// Bumped when a write action made the run live again: the view starts
    /// polling anew (`pollWhileLive` ends once a run is over).
    var pollRound = 0
    /// The Branch button shows "Copied".
    var isBranchCopied = false
    /// The Commit button shows "Copied".
    var isSHACopied = false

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
                return .runsAfter(needs.formatted(.list(type: .and).locale(.app)))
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

    // MARK: Write actions

    /// The jobs that failed (placeholders never ran).
    var failedJobs: [CodePipelineJob] {
        jobs.filter { $0.status == .failed && $0.isPlaceholder != true }
    }

    /// Azure DevOps retries stages: the stages holding a failed job, in
    /// order.
    var failedStages: [String] {
        var stages: [String] = []
        for job in failedJobs {
            if let stage = job.stage, !stages.contains(stage) { stages.append(stage) }
        }
        return stages
    }

    /// "Restart Failed": a finished run that failed.
    var canRestartFailed: Bool {
        run.state == .completed && run.conclusion == .failed
    }

    /// "Restart All": any finished run.
    var canRestartAll: Bool {
        run.state == .completed
    }

    /// "Cancel Run": a queued or running run.
    var canCancel: Bool {
        run.isLive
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
    let ciActions: CodeCIActionCenter

    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let providers: any CodeHostProviderMaking
    private let pasteboard: CodePasteboardWriting
    private let copiedDuration: Duration
    /// Puts the Branch / Commit button back after `copiedDuration` (tests
    /// await them).
    private(set) var branchCopiedResetTask: Task<Void, Never>?
    private(set) var shaCopiedResetTask: Task<Void, Never>?
    /// Excerpts already read, by job id (this screen's life only).
    private var excerpts: [String: PipelineRunExcerptState] = [:]
    /// The job to open first instead of `defaultJob(in:)` (the Feed's "CI
    /// failed" names the failing job), when the run has it.
    private let initialJobId: String?
    /// How often a live run is read again (`pollWhileLive`).
    private let pollInterval: Duration
    private var provider: (any CodeHostProviding)?
    /// Sends a live GitHub run's jobs to the relay for its CI Live Activity.
    private let jobsReporter: (any CIRunJobsReporting)?
    /// The excerpt being read, if any (tests await it).
    private(set) var excerptTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    init(
        run: CodePipelineRun,
        repository: CodeRepository,
        account: AccountModel,
        initialJobId: String? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        pollInterval: Duration = TodayLiveRefresher.interval,
        featureFlags: FeatureFlags = .shared,
        accessCache: CodeHostWriteAccessCache? = nil,
        pasteboard: CodePasteboardWriting = SystemCodePasteboard(),
        copiedDuration: Duration = .seconds(1.5),
        jobsReporter: (any CIRunJobsReporting)? = nil
    ) {
        self.uiState = PipelineRunDetailUiState(run: run, repository: repository, account: account)
        self.jobsReporter = jobsReporter
        self.initialJobId = initialJobId
        self.pasteboard = pasteboard
        self.copiedDuration = copiedDuration
        self.pollInterval = pollInterval
        self.keychain = keychain
        self.analytics = analytics
        let providers = providers ?? BackendEnvironment.codeHostProviders
        self.providers = providers
        let runner = CodeCIActionRunner(account: account, repository: repository, featureFlags: featureFlags, keychain: keychain,
                                        analytics: analytics, providers: providers, accessCache: accessCache)
        self.ciActions = CodeCIActionCenter(runner: runner, screen: .pipelineRunDetail)
        // The buttons read the center's state: re-render with it.
        ciActions.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    func load() async {
        async let access: Void = ciActions.loadWriteAccess()
        await performLoad()
        await access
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

    // MARK: - Copy

    func copyBranch() {
        guard let branch = uiState.run.branch, !branch.isEmpty else { return }
        pasteboard.copy(branch)
        uiState.isBranchCopied = true
        analytics.track(.buttonTap(.copyBranch, on: .pipelineRunDetail))
        branchCopiedResetTask?.cancel()
        branchCopiedResetTask = resetAfterCopy(\.isBranchCopied)
    }

    func copySHA() {
        guard let sha = uiState.run.commitSHA, !sha.isEmpty else { return }
        pasteboard.copy(sha)
        uiState.isSHACopied = true
        analytics.track(.buttonTap(.copySha, on: .pipelineRunDetail))
        shaCopiedResetTask?.cancel()
        shaCopiedResetTask = resetAfterCopy(\.isSHACopied)
    }

    /// Clears a "Copied" flag after `copiedDuration`, unless cancelled by a
    /// new copy.
    private func resetAfterCopy(_ flag: WritableKeyPath<PipelineRunDetailUiState, Bool>) -> Task<Void, Never> {
        let duration = copiedDuration
        return Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.uiState[keyPath: flag] = false
        }
    }

    // MARK: - Write actions

    func requestRestartFailed() {
        let state = uiState
        guard state.canRestartFailed else { return }
        let title = CodeCIActionsCopy.runTitle(state.run)
        let confirmation: CodeCIConfirmation
        if state.repository.host == .azureDevOps {
            let count = state.failedStages.count
            let message = count > 0
                ? [CodeCIActionsCopy.failedStagesRunAgain(count), CodeCIActionsCopy.passedStagesStay].joined(separator: " ")
                : CodeCIActionsCopy.failedStagesOfRunAgain(title)
            confirmation = CodeCIConfirmation(kind: .restartFailed, title: CodeCIActionsCopy.restartFailedStagesTitle, message: message,
                                              confirmTitle: count > 0 ? CodeCIActionsCopy.restartStagesButton(count)
                                                                      : CodeCIActionsCopy.restartFailedStagesButton)
        } else {
            let count = state.failedJobs.count
            var parts: [String] = []
            if count > 0 {
                parts.append(CodeCIActionsCopy.failedJobsRunAgain(count))
                if !state.overview.notRunStages.isEmpty {
                    parts.append(CodeCIActionsCopy.thenStagesRun(state.overview.notRunStages))
                }
                parts.append(CodeCIActionsCopy.passedJobsStay)
            } else {
                parts.append(CodeCIActionsCopy.failedJobsOfRunAgain(title))
            }
            confirmation = CodeCIConfirmation(kind: .restartFailed, title: CodeCIActionsCopy.restartFailedTitle,
                                              message: parts.joined(separator: " "),
                                              confirmTitle: count > 0 ? CodeCIActionsCopy.restartJobsButton(count)
                                                                      : CodeCIActionsCopy.restartFailedJobsButton)
        }
        ciActions.request(.restartFailed(state.run), confirmation: confirmation) { [weak self] _ in
            guard let self else { return }
            ciActions.showToast(CodeCIActionsCopy.restartingFailed(title))
            await reloadAfterAction(replacingWith: nil)
        }
    }

    func requestRestartAll() {
        let state = uiState
        guard state.canRestartAll else { return }
        let title = CodeCIActionsCopy.runTitle(state.run)
        let branch = state.run.branch ?? state.repository.defaultBranch ?? ""
        let message = state.repository.host == .github
            ? CodeCIActionsCopy.everyJobRunsAgain(title, branch: branch)
            : CodeCIActionsCopy.newRunStarts(state.run.name ?? PipelineRunDetailCopy.untitled, branch: branch)
        let confirmation = CodeCIConfirmation(kind: .restartAll, title: CodeCIActionsCopy.restartAllTitle, message: message,
                                              confirmTitle: CodeCIActionsCopy.restartAllButton)
        ciActions.request(.restartAll(state.run), confirmation: confirmation) { [weak self] newRun in
            guard let self else { return }
            if let newRun {
                ciActions.showToast(CodeCIActionsCopy.queued(CodeCIActionsCopy.runTitle(newRun)))
            } else {
                ciActions.showToast(CodeCIActionsCopy.restarting(title))
            }
            await reloadAfterAction(replacingWith: newRun)
        }
    }

    func requestCancel() {
        let state = uiState
        guard state.canCancel else { return }
        let title = CodeCIActionsCopy.runTitle(state.run)
        let confirmation = CodeCIConfirmation(kind: .cancel, title: CodeCIActionsCopy.cancelTitle,
                                              message: CodeCIActionsCopy.cancelMessage(title),
                                              confirmTitle: CodeCIActionsCopy.cancelRun)
        ciActions.request(.cancel(state.run), confirmation: confirmation) { [weak self] _ in
            guard let self else { return }
            ciActions.showToast(CodeCIActionsCopy.cancelling(title))
            await reloadAfterAction(replacingWith: nil)
        }
    }

    /// After an action: the new run in place of this one (GitLab / Azure
    /// DevOps restart all), else this run read again whatever its state;
    /// then its jobs, and polling resumes.
    private func reloadAfterAction(replacingWith newRun: CodePipelineRun?) async {
        excerpts = [:]
        excerptTask = nil
        if let newRun {
            var fresh = PipelineRunDetailUiState(run: newRun, repository: uiState.repository, account: uiState.account)
            fresh.pollRound = uiState.pollRound
            uiState = fresh
        }
        await performLoad(refreshingRun: true)
        uiState.pollRound += 1
    }

    // MARK: - Loading

    private func performLoad(refreshingRun: Bool = false) async {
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
        if uiState.run.isLive || refreshingRun, let fresh = try? await provider.pipelineRun(id: uiState.run.id, in: repository) {
            uiState.run = fresh
        }
        do {
            uiState.jobs = try await provider.pipelineJobs(of: uiState.run, in: repository)
            uiState.jobsError = nil
            (jobsReporter ?? CIRunJobsReporter.shared).report(jobs: uiState.jobs, of: uiState.run, in: repository,
                                                              accountId: uiState.account.id)
        } catch {
            let codeHostError = CodeHostError.from(error)
            Log.print.error("[PipelineRunDetail] Jobs failed: \(codeHostError.category, privacy: .public)")
            uiState.jobsError = codeHostError.message(host: repository.host)
            return
        }
        let preferred = initialJobId.flatMap { id in uiState.jobs.first { $0.id == id } }
        let selected = uiState.hasSelected ? uiState.selectedJob : (preferred ?? Self.defaultJob(in: uiState.jobs))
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
