import ActivityKit
import Foundation

// Compiled into BOTH the app and the widget extension (project.yml lists this
// file in the extension's sources): the app starts and updates the Live
// Activity (`CILiveActivityCenter`), the extension draws it
// (`CIRunLiveActivity`). Keep it free of app types: the extension can't see
// them. Every value the lock screen needs is copied in here, ready to draw.

/// A Live Activity that follows one CI/CD run (a GitHub Actions workflow
/// run, a GitLab pipeline, an Azure DevOps build) on the lock screen and in
/// the Dynamic Island (flag `ciLiveActivity`). Started and updated by the app
/// only (foreground and background refresh syncs): no push, no server.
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
        /// When the app wrote this state.
        var updatedAt: Date

        var isFinal: Bool { phase.isFinal }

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

    static func runKey(accountId: String, repositoryId: String, runId: String) -> String {
        "\(accountId)|\(repositoryId)|\(runId)"
    }
}
