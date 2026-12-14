import ActivityKit
import Foundation

// Compiled into BOTH the app and the widget extension (project.yml lists this
// file in the extension's sources): the StackConnect relay starts, updates
// and ends the Live Activity over APNs push (it encodes this type as JSON,
// a shared contract: `LiveActivityPushPayloadTests`), the extension draws it
// (`CIRunLiveActivity`). Keep it free of app types: the extension can't see
// them (the stage strip, `StackStageStrip`, the host badge, `StackHostBadge`,
// and the status pill, `StackCapsuleBadge`, are compiled into both too).
// Every value the lock screen needs is copied in here, ready to draw.

/// A Live Activity that follows one CI/CD run (a GitHub Actions workflow
/// run, a GitLab pipeline, an Azure DevOps build) on the lock screen and in
/// the Dynamic Island (flag `ciLiveActivity`). Started (push-to-start, iOS
/// 17.2+), updated and ended only by APNs push from the StackConnect relay,
/// fed by the webhooks of the repositories turned on in Settings › Push; the
/// app never starts or updates one itself (`LiveActivityTokenObserver`
/// forwards the push tokens). Dates in the JSON are seconds since 2001-01-01
/// (ActivityKit decodes with a default `JSONDecoder`).
struct CIRunActivityAttributes: ActivityAttributes {

    /// The code host of the run. Raw values match `CodeHostKind`.
    enum Host: String, Codable, Hashable, Sendable {
        case github
        case gitlab
        case azureDevOps

        /// Brand names: the same in every language.
        var displayName: String {
            switch self {
            case .github:      return "GitHub"
            case .gitlab:      return "GitLab"
            case .azureDevOps: return "Azure DevOps"
            }
        }

        /// The badge's letters and tint, as in the app (`CodeHostBadge`).
        var brand: StackCodeHostBrand {
            switch self {
            case .github:      return .github
            case .gitlab:      return .gitlab
            case .azureDevOps: return .azureDevOps
            }
        }
    }

    /// Where the run is, folded for the lock screen.
    enum Phase: String, Codable, Hashable, Sendable {
        case queued
        case running
        /// Nothing runs and a stage waits for someone to approve it.
        case waitingForApproval
        case succeeded
        case failed
        case cancelled
        /// Completed, neither passed nor failed (skipped, neutral).
        case finished

        /// The run ended: the activity shows its final state and is never
        /// updated again.
        var isFinal: Bool {
            switch self {
            case .queued, .running, .waitingForApproval: return false
            case .succeeded, .failed, .cancelled, .finished: return true
            }
        }
    }

    /// What changes while the run goes on.
    struct ContentState: Codable, Hashable, Sendable {
        var phase: Phase
        /// The stage (or job) the run is at, when the app read its stages.
        var currentStep: String?
        /// 1-based position of `currentStep` among `stepCount` steps.
        var stepIndex: Int?
        var stepCount: Int?
        /// Finished steps / all steps (0...1), when the stages are known.
        var completedFraction: Double?
        /// When the run started (elapsed time counts from here).
        var startedAt: Date?
        /// When the run is expected to end (median of the workflow's previous
        /// runs): the progress bar fills on its own until then. `nil` when
        /// unknown, or already past at the time of the update.
        var expectedEndAt: Date?
        /// When the run ended (final states).
        var finishedAt: Date?
        /// When the relay wrote this state.
        var updatedAt: Date
        /// The run's stages (or jobs) as the Home's Running Pipelines widget
        /// draws them (`TodayRunPresentation.stages`): one capsule each, the
        /// current one highlighted. `nil` (or empty) when unknown, and in
        /// states written by builds before it existed (an absent key decodes
        /// as `nil`): the lock screen falls back to the progress bar.
        var stages: [StackStageStrip.Stage]?
        /// The stage the run is at ("build"), for "build · build_app · 41:23".
        var currentStage: String?
        /// The job running in it ("build_app"), when it says more than the
        /// stage.
        var currentJob: String?
        /// VoiceOver's reading of the strip ("build, stage 2 of 3"), written
        /// by the relay (English for now).
        var stagesLabel: String?
        /// The job waiting while `phase` is `waitingForApproval` (GitLab: the
        /// manual / blocked deploy job; GitHub: the job waiting on its
        /// environment), what the lock screen's Approve / Reject buttons
        /// review (`ApproveCIRunDeploymentIntent`). `nil` when unknown, and in
        /// states written by relays before it existed.
        var approvalJobId: String?
        /// Set only by the app, never by the relay: the user tapped Approve
        /// or Reject and the review is being sent (`CIRunApprovalPerformer`).
        /// The buttons give way to "Approving…" / "Rejecting…" until the
        /// relay's next push, which carries no such key (it decodes as
        /// `nil`) and so replaces it; a failed review restores the state
        /// from before the tap.
        var submittingVerdict: CIRunApprovalVerdict?

        var isFinal: Bool { phase.isFinal }

        /// Approve / Reject are drawn only while a stage waits for an
        /// approval, the state is current and no review is being sent: a
        /// stale activity (not updated for a while) may show a decision
        /// already taken, and a final one has nothing left to approve.
        func showsApprovalActions(isStale: Bool) -> Bool {
            phase == .waitingForApproval && !isStale && submittingVerdict == nil
        }

        /// "Approving…" / "Rejecting…" in the buttons' place.
        var showsSubmission: Bool {
            phase == .waitingForApproval && submittingVerdict != nil
        }

        /// This state while the review `verdict` is being sent.
        func submitting(_ verdict: CIRunApprovalVerdict) -> Self {
            var state = self
            state.submittingVerdict = verdict
            return state
        }

        /// The stages to draw; empty when unknown.
        var knownStages: [StackStageStrip.Stage] { stages ?? [] }

        /// The stage strip is drawn (else the progress bar): it already
        /// names the current stage.
        var showsStageStrip: Bool { !knownStages.isEmpty }

        /// The names before the time in the status line ("build_app · 4:03"):
        /// empty once final. Next to the stage strip (`showsStageStrip`),
        /// which already names the stage, only the job, when it says more
        /// than the stage (Azure DevOps stages and jobs often share a name;
        /// the lock screen drew "✈️ Preflight App Store C…" twice). Without
        /// the strip: stage · job, else `currentStep`. A job named like its
        /// stage is never repeated.
        func statusLineNames(showsStageStrip: Bool) -> [String] {
            guard !isFinal else { return [] }
            let stage = Self.nonEmpty(currentStage)
            let highlighted = Self.nonEmpty(knownStages.first(where: \.isHighlighted)?.title)
            var job = Self.nonEmpty(currentJob)
            if let name = job, name == stage || (showsStageStrip && name == highlighted) {
                job = nil
            }
            if showsStageStrip {
                return job.map { [$0] } ?? []
            }
            let names = [stage, job].compactMap { $0 }
            return names.isEmpty ? [Self.nonEmpty(currentStep)].compactMap { $0 } : names
        }

        /// `value` without surrounding spaces, or `nil` when nothing is left.
        private static func nonEmpty(_ value: String?) -> String? {
            guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
            return trimmed
        }

        /// The final duration, when both ends are known.
        var duration: TimeInterval? {
            guard let startedAt, let finishedAt, finishedAt >= startedAt else { return nil }
            return finishedAt.timeIntervalSince(startedAt)
        }
    }

    /// One activity per run: "<accountId>|<repositoryId>|<runId>".
    let runKey: String
    let accountId: String
    /// `CodeRepository.id` ("github:owner/name").
    let repositoryId: String
    let runId: String
    let host: Host
    /// The repository's full path ("owner/name").
    let repositoryName: String
    /// The workflow / pipeline / definition name.
    let workflowName: String
    /// The branch (or tag) the run is on.
    let ref: String?
    /// "#812", when the host gives a number.
    let runNumber: String?
    /// What a tap opens: the run's detail in the app
    /// (`stackconnect://run/<accountId>/<repositoryId>/<runId>`).
    let deepLink: URL
    /// The run's title as the Home's Running Pipelines widget writes it
    /// ("Release #808": `TodayRunPresentation.title`). Optional, like the
    /// two below: attributes encoded by builds before them still decode
    /// (`displayTitle` falls back to the workflow name).
    var title: String? = nil
    /// "push by avery on release/3.2" (`TodayRunPresentation.triggerLine`).
    var triggerLine: String? = nil
    /// The repository's own name ("trailhead-ios"), for the footer.
    var repositoryShortName: String? = nil

    /// The title line: `title`, else the workflow name.
    var displayTitle: String { title ?? workflowName }

    /// "GitLab · trailhead-android", as the widget's footer.
    var footerLine: String { "\(host.displayName) · \(repositoryShortName ?? repositoryName)" }

    static func runKey(accountId: String, repositoryId: String, runId: String) -> String {
        "\(accountId)|\(repositoryId)|\(runId)"
    }
}
