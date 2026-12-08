import SwiftUI

// MARK: - Factory

@MainActor
struct PipelineRunDetailViewFactory {
    static func build(run: CodePipelineRun, repository: CodeRepository, account: AccountModel) -> some View {
        PipelineRunDetailEntry(run: run, repository: repository, account: account)
    }
}

// MARK: - Entry

private struct PipelineRunDetailEntry: View {
    @StateObject private var viewModel: PipelineRunDetailViewModel

    init(run: CodePipelineRun, repository: CodeRepository, account: AccountModel) {
        _viewModel = StateObject(wrappedValue: PipelineRunDetailViewModel(run: run, repository: repository, account: account))
    }

    var body: some View {
        PipelineRunDetailView(viewModel: viewModel)
    }
}

// MARK: - View

/// A CI run (plan `today.md` §8, prototype board 2): what ran where and how
/// it ended, its jobs (a tap selects one), the selected job's steps and, when
/// it failed, the last lines of its failing step; the run on its host.
struct PipelineRunDetailView<ViewModel: PipelineRunDetailViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel

    private var state: PipelineRunDetailUiState { viewModel.uiState }
    private var run: CodePipelineRun { state.run }

    var body: some View {
        List {
            buildHeaderSection()
            buildJobsSection()
            if let job = state.selectedJob {
                buildSelectedJobSection(job)
            }
            buildOpenSection()
        }
        .listStyle(.insetGrouped)
        .navigationTitle(run.name ?? PipelineRunDetailCopy.untitled)
        .navigationBarTitleDisplayMode(.inline)
        .trackScreen(.pipelineRunDetail)
        .task { await viewModel.load() }
        .refreshable { await viewModel.refresh() }
    }

    // MARK: - Header

    private func buildHeaderSection() -> some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                CodeHostBadge(host: state.repository.host, size: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text(run.name ?? PipelineRunDetailCopy.untitled)
                        .font(.headline)
                    Text(state.repository.fullPath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    StackPipelineStatusPill(status: run.status)
                        .accessibilityIdentifier("pipelineRunDetail.status")
                }
            }
            if let title = run.title {
                Text(title)
                    .font(.subheadline)
                    .lineLimit(3)
            }
            if let branch = run.branch {
                LabeledContent(PipelineRunDetailCopy.branch) {
                    Text(branch).lineLimit(1)
                }
            }
            if let sha = state.shortSHA {
                LabeledContent(PipelineRunDetailCopy.commit) {
                    Text(sha)
                        .font(.body.monospaced())
                        .textSelection(.enabled)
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
                        Text(Duration.seconds(duration.rounded()).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated)))
                            .monospacedDigit()
                    }
                }
            }
            if let started = run.startedAt {
                LabeledContent(PipelineRunDetailCopy.started) {
                    Text(started.formatted(.relative(presentation: .named)))
                }
            }
        }
    }

    // MARK: - Jobs

    @ViewBuilder
    private func buildJobsSection() -> some View {
        Section {
            if let error = state.jobsError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
            } else if !state.hasLoaded || (state.isLoading && state.jobs.isEmpty) {
                ProgressView()
                    .frame(maxWidth: .infinity)
            } else if state.jobs.isEmpty {
                Text(PipelineRunDetailCopy.noJobs)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(state.jobs) { job in
                    buildJobRow(job)
                }
            }
        } header: {
            Text(PipelineRunDetailCopy.jobs)
        }
    }

    private func buildJobRow(_ job: CodePipelineJob) -> some View {
        StackTrackedButton(.pipelineJob, on: .pipelineRunDetail) {
            viewModel.select(job)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: job.id == state.selectedJobId ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(job.id == state.selectedJobId ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(job.name)
                        .font(.body)
                        .lineLimit(1)
                    if let stage = job.stage {
                        Text(stage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                StackPipelineStatusPill(status: job.status)
            }
            .contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
        .accessibilityAddTraits(job.id == state.selectedJobId ? .isSelected : [])
        .accessibilityIdentifier("pipelineRunDetail.job.\(job.id)")
    }

    // MARK: - Selected job

    @ViewBuilder
    private func buildSelectedJobSection(_ job: CodePipelineJob) -> some View {
        Section {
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
                .accessibilityElement(children: .combine)
                .accessibilityValue(step.status.title)
            }
            if job.status == .failed {
                buildExcerpt(job)
            }
        } header: {
            Text(job.name)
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
        Text(verbatim: host.badgeText)
            .font(.system(size: size * 0.36, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(host.providerType.color.gradient, in: RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .accessibilityLabel(Text(verbatim: host.displayName))
    }
}

extension CodeHostKind {
    /// The badge's two letters (brand abbreviations, never translated).
    var badgeText: String {
        switch self {
        case .github:      return "GH"
        case .gitlab:      return "GL"
        case .azureDevOps: return "Az"
        }
    }
}

// MARK: - Copy

enum PipelineRunDetailCopy {
    static let untitled = String(localized: "today.runDetail.untitled", defaultValue: "Pipeline",
                                 comment: "Run detail: title of a CI run whose workflow has no name.")
    static let branch = String(localized: "today.runDetail.branch", defaultValue: "Branch",
                               comment: "Run detail: the branch the CI run ran on.")
    static let commit = String(localized: "today.runDetail.commit", defaultValue: "Commit",
                               comment: "Run detail: the commit (short SHA) the CI run built.")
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
