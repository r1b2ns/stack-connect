import SwiftUI

// MARK: - Factory

@MainActor
struct PipelineRunDetailViewFactory {
    /// `jobId`: the job opened first (the Feed's failing job); else the
    /// first failing one.
    static func build(run: CodePipelineRun, repository: CodeRepository, account: AccountModel, jobId: String? = nil) -> some View {
        PipelineRunDetailEntry(run: run, repository: repository, account: account, jobId: jobId)
    }
}

// MARK: - Entry

private struct PipelineRunDetailEntry: View {
    @StateObject private var viewModel: PipelineRunDetailViewModel

    init(run: CodePipelineRun, repository: CodeRepository, account: AccountModel, jobId: String?) {
        _viewModel = StateObject(wrappedValue: PipelineRunDetailViewModel(run: run, repository: repository, account: account,
                                                                          initialJobId: jobId))
    }

    var body: some View {
        PipelineRunDetailView(viewModel: viewModel)
    }
}

// MARK: - View

/// A CI run (plan `today.md` §8, prototype board 2; code navigation phase 4,
/// board RunDetail): what ran where and how it ended, then the whole run
/// stage by stage — every job, the ones not started yet included, each with
/// its own state. A tap opens a job under its row: its steps and, when it
/// failed, the last lines of its failing step; a job that hasn't run says
/// what it waits for. A live run is read again while on screen. The run on
/// its host.
///
/// With `codeHostCIWrites` (code navigation phase 5): Restart Failed /
/// Restart All / Cancel Run between the header and the stages, each after a
/// confirmation anchored to its own button (a popover on iOS 26); the run
/// then reloads and is polled again.
struct PipelineRunDetailView<ViewModel: PipelineRunDetailViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel

    private var state: PipelineRunDetailUiState { viewModel.uiState }
    private var run: CodePipelineRun { state.run }

    var body: some View {
        List {
            buildHeaderSection()
            buildActionsSection()
            buildStageSections()
            buildOpenSection()
        }
        .listStyle(.insetGrouped)
        .navigationTitle(run.name ?? PipelineRunDetailCopy.untitled)
        .navigationBarTitleDisplayMode(.inline)
        .trackScreen(.pipelineRunDetail)
        .task { await viewModel.load() }
        // Again after a write action made the run live (`pollRound`).
        .task(id: state.pollRound) { await viewModel.pollWhileLive() }
        .refreshable { await viewModel.refresh() }
        .codeCIActions(viewModel.ciActions)
    }

    // MARK: - Header

    private func buildHeaderSection() -> some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                CodeHostBadge(host: state.repository.host, size: 44)
                VStack(alignment: .leading, spacing: 4) {
                    buildRunTitle()
                        .font(.headline)
                    Text(state.repository.fullPath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    StackPipelineStatusPill(status: run.status)
                        .accessibilityIdentifier("pipelineRunDetail.status")
                    if let summary = PipelineRunDetailCopy.summary(state.overview) {
                        Text(summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("pipelineRunDetail.summary")
                    }
                }
            }
            if let title = run.title {
                Text(title)
                    .font(.subheadline)
                    .lineLimit(3)
            }
            if let branch = run.branch {
                LabeledContent(PipelineRunDetailCopy.branch) {
                    StackCopyPillButton(value: branch, copiedTitle: CodeBrowsingCopy.copied, isCopied: state.isBranchCopied,
                                        accessibilityLabel: PipelineRunDetailCopy.copyBranch, truncatesMiddle: true) {
                        viewModel.copyBranch()
                    }
                    .accessibilityIdentifier("pipelineRunDetail.copyBranch")
                }
            }
            if let sha = state.shortSHA {
                LabeledContent(PipelineRunDetailCopy.commit) {
                    StackCopyPillButton(value: sha, copiedTitle: CodeBrowsingCopy.copied, isCopied: state.isSHACopied,
                                        accessibilityLabel: CodeBrowsingCopy.copySHA) {
                        viewModel.copySHA()
                    }
                    .accessibilityIdentifier("pipelineRunDetail.copySHA")
                }
            }
            if let author = run.author {
                LabeledContent(PipelineRunDetailCopy.triggeredBy) {
                    Text(author).lineLimit(1)
                }
            }
            TimelineView(.periodic(from: .now, by: 1)) { context in
                if let duration = state.duration(now: context.date) {
                    LabeledContent(PipelineRunDetailCopy.duration) {
                        Text(Duration.seconds(duration.rounded()).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated).locale(.app)))
                            .monospacedDigit()
                    }
                }
            }
            if let started = run.startedAt {
                LabeledContent(PipelineRunDetailCopy.started) {
                    Text(started.formatted(.relative(presentation: .named).locale(.app)))
                }
            }
        }
    }

    /// "UI Tests #811".
    private func buildRunTitle() -> Text {
        let title = Text(run.name ?? PipelineRunDetailCopy.untitled)
        guard let number = run.runNumber else { return title }
        return title + Text(verbatim: " #\(number)").fontWeight(.regular).foregroundStyle(.secondary)
    }

    // MARK: - Actions

    /// Restart Failed (a failed run) and Restart All (a finished run), or
    /// Cancel Run (a live run); only with `codeHostCIWrites`. Always shown
    /// then: a read-only token gets the "This token only reads" sheet.
    @ViewBuilder
    private func buildActionsSection() -> some View {
        let actions = viewModel.ciActions.state
        if actions.isEnabled, state.canRestartFailed || state.canRestartAll || state.canCancel {
            Section {
                HStack(spacing: 10) {
                    if state.canRestartFailed {
                        StackTrackedButton(.restartFailedJobs, on: .pipelineRunDetail) {
                            viewModel.requestRestartFailed()
                        } label: {
                            Label(CodeCIActionsCopy.restartFailed, systemImage: "arrow.clockwise")
                                .fontWeight(.semibold)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("pipelineRunDetail.restartFailed")
                        .codeCIConfirmation(viewModel.ciActions, for: .restartFailed)
                    }
                    if state.canRestartAll {
                        StackTrackedButton(.restartAllJobs, on: .pipelineRunDetail) {
                            viewModel.requestRestartAll()
                        } label: {
                            Label(CodeCIActionsCopy.restartAll, systemImage: "arrow.triangle.2.circlepath")
                                .fontWeight(.semibold)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("pipelineRunDetail.restartAll")
                        .codeCIConfirmation(viewModel.ciActions, for: .restartAll)
                    }
                    if state.canCancel {
                        StackTrackedButton(.cancelRun, on: .pipelineRunDetail, role: .destructive) {
                            viewModel.requestCancel()
                        } label: {
                            Label(CodeCIActionsCopy.cancelRun, systemImage: "stop.circle")
                                .fontWeight(.semibold)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("pipelineRunDetail.cancel")
                        .codeCIConfirmation(viewModel.ciActions, for: .cancel)
                    }
                }
                .controlSize(.large)
                .labelStyle(.titleOnly)
                .disabled(actions.isPerforming)
                .overlay {
                    if actions.isPerforming {
                        ProgressView()
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
            }
        }
    }

    // MARK: - Stages

    @ViewBuilder
    private func buildStageSections() -> some View {
        if let error = state.jobsError {
            Section {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
            } header: {
                Text(PipelineRunDetailCopy.jobs)
            }
        } else if !state.hasLoaded || (state.isLoading && state.jobs.isEmpty) {
            Section {
                ProgressView()
                    .frame(maxWidth: .infinity)
            } header: {
                Text(PipelineRunDetailCopy.jobs)
            }
        } else if state.jobs.isEmpty {
            Section {
                Text(PipelineRunDetailCopy.noJobs)
                    .foregroundStyle(.secondary)
            } header: {
                Text(PipelineRunDetailCopy.jobs)
            }
        } else {
            ForEach(state.overview.stages) { stage in
                Section {
                    ForEach(stage.jobs) { job in
                        buildJobRow(job, state: stage.state(of: job))
                        if job.id == state.selectedJobId {
                            buildSelectedJob(job)
                        }
                    }
                } header: {
                    buildStageHeader(stage)
                }
            }
        }
    }

    /// "Stage · Build" and the stage's summary; "Jobs" without stages.
    private func buildStageHeader(_ stage: CodePipelineStageGroup) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let name = stage.name {
                Text(PipelineRunDetailCopy.stage(name))
                    .lineLimit(1)
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    Image(systemName: stage.summary.glyph)
                        .imageScale(.small)
                        .accessibilityHidden(true)
                    Text(stage.summary.stageTitle)
                        .textCase(nil)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(stage.summary.textStyle)
            } else {
                Text(PipelineRunDetailCopy.jobs)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("pipelineRunDetail.stage.\(stage.id)")
    }

    private func buildJobRow(_ job: CodePipelineJob, state jobState: CodePipelineJobDisplayState) -> some View {
        let isSelected = job.id == state.selectedJobId
        let isMuted = jobState == .waiting || jobState == .notRun || jobState == .manual
        return StackTrackedButton(.pipelineJob, on: .pipelineRunDetail) {
            viewModel.select(job)
        } label: {
            HStack(spacing: 12) {
                StackPipelineJobStateIcon(state: jobState)
                VStack(alignment: .leading, spacing: 2) {
                    Text(job.name)
                        .font(.body)
                        .foregroundStyle(isMuted ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                        .lineLimit(2)
                    Text(jobState.title(hasStages: state.overview.hasStages))
                        .font(.caption)
                        .foregroundStyle(jobState.textStyle)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                if let duration = jobDuration(job) {
                    Text(duration)
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isSelected ? 90 : 0))
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("pipelineRunDetail.job.\(job.id)")
    }

    /// "3m 10s"; to now while it runs; nothing before it starts.
    private func jobDuration(_ job: CodePipelineJob) -> String? {
        guard let start = job.startedAt else { return nil }
        let end = job.finishedAt ?? (job.state == .running ? Date() : nil)
        guard let end else { return nil }
        let seconds = max(0, end.timeIntervalSince(start)).rounded()
        return Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow).locale(.app))
    }

    // MARK: - Selected job

    private static func noteIcon(_ note: PipelineRunPendingNote) -> String {
        switch note {
        case .awaitsApproval: return "hand.raised"
        case .didNotRun:      return "minus.circle"
        case .runsAfter, .notStarted: return "hourglass"
        }
    }

    /// Under the selected job's row: its steps, then the failing step's last
    /// lines, or what a job that hasn't run waits for.
    @ViewBuilder
    private func buildSelectedJob(_ job: CodePipelineJob) -> some View {
        ForEach(job.steps, id: \.number) { step in
            HStack(spacing: 10) {
                Image(systemName: step.status.systemImage)
                    .foregroundStyle(step.status.color)
                    .accessibilityHidden(true)
                Text(step.name)
                    .font(.subheadline)
                    .lineLimit(2)
                Spacer(minLength: 8)
            }
            .padding(.leading, 36)
            .accessibilityElement(children: .combine)
            .accessibilityValue(step.status.title)
        }
        if let note = state.pendingNote(for: job) {
            Label(PipelineRunDetailCopy.note(note), systemImage: Self.noteIcon(note))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.leading, 36)
                .accessibilityIdentifier("pipelineRunDetail.pendingNote")
        } else if job.status == .failed {
            buildExcerpt(job)
                .padding(.leading, 36)
        }
    }

    @ViewBuilder
    private func buildExcerpt(_ job: CodePipelineJob) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let step = job.failingStep {
                Text(PipelineRunDetailCopy.failingStep(step.name))
                    .font(.subheadline.weight(.semibold))
            } else {
                Text(PipelineRunDetailCopy.lastLines)
                    .font(.subheadline.weight(.semibold))
            }
            switch state.excerpt {
            case .idle, .loading:
                ProgressView()
                    .frame(maxWidth: .infinity, alignment: .leading)
            case .loaded(let text):
                ScrollView(.horizontal) {
                    Text(text)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(10)
                }
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityIdentifier("pipelineRunDetail.excerpt")
            case .unavailable:
                Text(PipelineRunDetailCopy.noLog)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: - Open

    @ViewBuilder
    private func buildOpenSection() -> some View {
        if let url = state.webURL {
            Section {
                StackExternalLink(
                    title: PipelineRunDetailCopy.openIn(state.repository.host),
                    systemImage: "safari",
                    destination: url,
                    button: .openPipelineRun,
                    screen: .pipelineRunDetail
                )
                .accessibilityIdentifier("pipelineRunDetail.open")
            }
        }
    }
}

// MARK: - Host badge

/// "GH", "GL" or "Az" on the host's colour: the code host of a Today card
/// or of the run detail (prototype board 1).
struct CodeHostBadge: View {

    let host: CodeHostKind
    var size: CGFloat = 40

    var body: some View {
        StackHostBadge(brand: host.brand, size: size, accessibilityName: host.displayName)
    }
}

extension CodeHostKind {
    /// The host's badge letters and tint (`StackCodeHostBrand`, shared with
    /// the CI run Live Activity).
    var brand: StackCodeHostBrand {
        switch self {
        case .github:      return .github
        case .gitlab:      return .gitlab
        case .azureDevOps: return .azureDevOps
        }
    }

    /// The badge's two letters (brand abbreviations, never translated).
    var badgeText: String { brand.badgeText }
}

// MARK: - Copy

enum PipelineRunDetailCopy {
    static let untitled = String(localized: "today.runDetail.untitled", defaultValue: "Pipeline",
                                 comment: "Run detail: title of a CI run whose workflow has no name.")
    static let branch = String(localized: "today.runDetail.branch", defaultValue: "Branch",
                               comment: "Run detail: the branch the CI run ran on.")
    static let commit = String(localized: "today.runDetail.commit", defaultValue: "Commit",
                               comment: "Run detail: the commit (short SHA) the CI run built.")
    static let copyBranch = String(localized: "today.runDetail.copyBranch", defaultValue: "Copy Branch",
                                   comment: "Run detail, VoiceOver: the button showing the run's branch, which copies its name.")
    static let triggeredBy = String(localized: "today.runDetail.triggeredBy", defaultValue: "Triggered By",
                                    comment: "Run detail: who started the CI run (a login or a name).")
    static let duration = String(localized: "today.runDetail.duration", defaultValue: "Duration",
                                 comment: "Run detail: how long the CI run took (or has been running).")
    static let started = String(localized: "today.runDetail.started", defaultValue: "Started",
                                comment: "Run detail: when the CI run started, as a relative date (e.g. 5 minutes ago).")
    static let jobs = String(localized: "today.runDetail.jobs", defaultValue: "Jobs",
                             comment: "Run detail: section listing the jobs of the CI run.")
    static let noJobs = String(localized: "today.runDetail.noJobs", defaultValue: "No jobs yet.",
                               comment: "Run detail: the CI run has no job to show (not started).")
    static let lastLines = String(localized: "today.runDetail.lastLines", defaultValue: "Last lines of the log",
                                  comment: "Run detail: title above the end of a failed job's log.")
    static let noLog = String(localized: "today.runDetail.noLog", defaultValue: "No log to show for this job.",
                              comment: "Run detail: the failed job's log is gone (expired) or was never written.")

    static func stage(_ name: String) -> String {
        String(localized: "code.stage.title", defaultValue: "Stage · \(name)",
               comment: "Run detail: header of a CI stage's jobs. The placeholder is the stage's name, e.g. Build.")
    }

    /// "Failed jobs: 2 of 7 · Deploy not run".
    static func summary(_ overview: CodePipelineRunOverview) -> String? {
        var parts: [String] = []
        switch overview.jobsSummary {
        case .failed(let failed, let total)?:
            parts.append(String(localized: "code.run.failedJobs", defaultValue: "Failed jobs: \(failed) of \(total)",
                                comment: "Run detail: how many jobs of a failed CI run failed. Arguments: failed jobs, all jobs."))
        case .finished(let finished, let total)?:
            parts.append(String(localized: "code.run.finishedJobs", defaultValue: "Finished jobs: \(finished) of \(total)",
                                comment: "Run detail: how many jobs of a live or canceled CI run are done. Arguments: done jobs, all jobs."))
        case .total(let total)?:
            parts.append(String(localized: "code.run.jobCount", defaultValue: "\(total) jobs",
                                comment: "Run detail: how many jobs a passed CI run has."))
        case nil:
            break
        }
        if !overview.notRunStages.isEmpty {
            let stages = overview.notRunStages.formatted(.list(type: .and).locale(.app))
            parts.append(String(localized: "code.run.stagesNotRun", defaultValue: "\(stages) not run",
                                comment: "Run detail: the stages of a finished CI run that never ran. The placeholder is one or more stage names, e.g. Deploy."))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func note(_ note: PipelineRunPendingNote) -> String {
        switch note {
        case .runsAfter(let previous):
            return String(localized: "code.job.runsAfter", defaultValue: "Hasn't started yet: runs after \(previous).",
                          comment: "Run detail: a CI job not started yet. The placeholder is the stage or the jobs it waits for, e.g. Test.")
        case .awaitsApproval:
            return String(localized: "code.job.awaitsApproval", defaultValue: "Hasn't started yet: it waits for someone to approve or start it.",
                          comment: "Run detail: a CI job that waits for a manual approval or a manual start.")
        case .notStarted:
            return String(localized: "code.job.notStarted", defaultValue: "Hasn't started yet.",
                          comment: "Run detail: a CI job queued, not started yet.")
        case .didNotRun:
            return String(localized: "code.job.didNotRun", defaultValue: "This job didn't run: the run ended before it.",
                          comment: "Run detail: a CI job that never ran because the run failed or was canceled before it.")
        }
    }

    static func failingStep(_ name: String) -> String {
        String(localized: "today.runDetail.failingStep", defaultValue: "Failing step: \(name)",
               comment: "Run detail: title above the last lines of the step that failed. The argument is the step's name.")
    }

    static func openIn(_ host: CodeHostKind) -> String {
        let name = host.displayName
        return String(localized: "today.runDetail.openIn", defaultValue: "Open in \(name)",
                      comment: "Run detail: opens the CI run in the browser. The argument is GitHub, GitLab or Azure DevOps.")
    }
}
