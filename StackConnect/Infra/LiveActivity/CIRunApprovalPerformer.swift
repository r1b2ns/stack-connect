import ActivityKit
import Foundation

// MARK: - Activity updater

/// Reads and writes the content state of the CI run Live Activity of a run
/// (by `runKey`), in the app's process. Only used for the local
/// "submitting" state of an Approve / Reject tap: the relay owns every
/// other update.
@MainActor
protocol CIRunActivityUpdating: AnyObject {
    /// The state of the run's active activity; `nil` without one.
    func state(runKey: String) -> CIRunActivityAttributes.ContentState?
    /// Replaces the state of the run's active activity, keeping its stale
    /// date. Nothing happens without one.
    func update(runKey: String, to state: CIRunActivityAttributes.ContentState) async
}

/// `CIRunActivityUpdating` over ActivityKit (`Activity<CIRunActivityAttributes>.activities`).
@MainActor
final class ActivityKitCIRunActivityUpdater: CIRunActivityUpdating {

    private func activity(runKey: String) -> Activity<CIRunActivityAttributes>? {
        Activity<CIRunActivityAttributes>.activities.first {
            $0.attributes.runKey == runKey && $0.activityState == .active
        }
    }

    func state(runKey: String) -> CIRunActivityAttributes.ContentState? {
        activity(runKey: runKey)?.content.state
    }

    func update(runKey: String, to state: CIRunActivityAttributes.ContentState) async {
        guard let activity = activity(runKey: runKey) else { return }
        await activity.update(ActivityContent(state: state, staleDate: activity.content.staleDate))
    }
}

// MARK: - Performer


/// Runs the CI run Live Activity's Approve / Reject (`ApproveCIRunDeploymentIntent`,
/// `RejectCIRunDeploymentIntent`), in the app's process once the iPhone is
/// unlocked: turns the tap into the `DeploymentReviewRequest` the "Deploy
/// waiting for approval" push actions send, and hands it to the same
/// `DeploymentApprovalHandler` (so the review, its failure notice and its
/// analytics are the notification's, with `source` `live_activity`).
///
/// - GitHub: the run, no environment (every environment the user may approve).
/// - GitLab: the pipeline and its waiting job; the handler looks up the
///   job's blocked deployment (none: the job waits for a manual run only).
/// - Azure DevOps: the pending approval, whose id the relay sends in
///   `approvalJobId`; the handler approves or rejects it through the
///   Approvals API of the repository's project. Without an approval id the
///   tap is refused as `unavailable`.
///
/// Before the review is sent, the run's activity switches to a local
/// "submitting" state (`ContentState.submittingVerdict`: "Approving…" /
/// "Rejecting…", no buttons). A sent review leaves it for the relay's next
/// push to replace; any other outcome puts back the state from before the
/// tap (buttons again), unless the relay replaced it meanwhile.
@MainActor
final class CIRunApprovalPerformer {

    static let shared = CIRunApprovalPerformer()

    private let injectedHandler: DeploymentApprovalHandling?
    private let activities: CIRunActivityUpdating

    init(handler: DeploymentApprovalHandling? = nil, activities: CIRunActivityUpdating? = nil) {
        self.injectedHandler = handler
        self.activities = activities ?? ActivityKitCIRunActivityUpdater()
    }

    /// Read late: the handler's own dependencies are read late too.
    private var handler: DeploymentApprovalHandling { injectedHandler ?? DeploymentApprovalHandler.shared }

    @discardableResult
    func perform(_ action: CIRunApprovalAction) async -> DeploymentReviewOutcome {
        guard let request = Self.request(for: action) else {
            Log.print.error("[LiveActivity] Approval tap ignored: unreadable run key, or a host without approvals")
            return .unavailable
        }
        Log.print.info("[LiveActivity] Deployment \(request.state.rawValue, privacy: .public) from the Live Activity (\(request.host?.rawValue ?? "unknown", privacy: .public))")
        let submission = await showSubmitting(action)
        let outcome = await handler.handle(request)
        if case .reviewed = outcome { return outcome }
        if let submission {
            await restore(submission, runKey: action.runKey)
        }
        return outcome
    }

    // MARK: - Submitting state

    /// The states before and after the switch to "submitting".
    private struct Submission {
        let previous: CIRunActivityAttributes.ContentState
        let submitting: CIRunActivityAttributes.ContentState
    }

    /// The run's activity, while it waits for an approval, shows the review
    /// being sent; `nil` when there is no such activity.
    private func showSubmitting(_ action: CIRunApprovalAction) async -> Submission? {
        guard let previous = activities.state(runKey: action.runKey), previous.phase == .waitingForApproval else { return nil }
        let submitting = previous.submitting(action.verdict)
        await activities.update(runKey: action.runKey, to: submitting)
        return Submission(previous: previous, submitting: submitting)
    }

    /// The buttons back, only while the activity still shows this tap's
    /// "submitting" state (a relay push may have replaced it meanwhile).
    private func restore(_ submission: Submission, runKey: String) async {
        guard activities.state(runKey: runKey) == submission.submitting else { return }
        Log.print.info("[LiveActivity] Review not sent: Approve / Reject shown again")
        await activities.update(runKey: runKey, to: submission.previous)
    }

    /// The review a tap asks for; `nil` when the run key can't be read, or
    /// names an Azure DevOps run without an approval id.
    static func request(for action: CIRunApprovalAction) -> DeploymentReviewRequest? {
        guard let run = action.run else { return nil }
        let state: CodeDeploymentReviewState = action.verdict == .approve ? .approved : .rejected
        var request = DeploymentReviewRequest(accountId: run.accountId, repositoryId: run.repositoryId, runId: run.runId,
                                              environment: nil, state: state)
        request.source = .liveActivity
        switch request.host {
        case .github?:
            return request
        case .gitlab?:
            request.approvalJobId = action.approvalJobId.flatMap { $0.isEmpty ? nil : $0 }
            return request
        case .azureDevOps?:
            guard let approvalId = action.approvalJobId, !approvalId.isEmpty else { return nil }
            request.approvalJobId = approvalId
            return request
        case nil:
            return nil
        }
    }
}
