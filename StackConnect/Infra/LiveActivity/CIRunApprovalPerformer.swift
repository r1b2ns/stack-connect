import Foundation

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
/// - Azure DevOps: no approvals from the Live Activity (the relay never sets
///   `waitingForApproval` for it); refused as `unavailable`.
@MainActor
final class CIRunApprovalPerformer {

    static let shared = CIRunApprovalPerformer()

    private let injectedHandler: DeploymentApprovalHandling?

    init(handler: DeploymentApprovalHandling? = nil) {
        self.injectedHandler = handler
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
        return await handler.handle(request)
    }

    /// The review a tap asks for; `nil` when the run key can't be read or
    /// names a host without Live Activity approvals.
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
        case .azureDevOps?, nil:
            return nil
        }
    }
}
