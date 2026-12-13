#if DEBUG
import Foundation

/// Deployment reviews in the fake data mode: one "production" deployment
/// waiting for the user; reviews are accepted and forgotten (no call leaves
/// the device).
extension FakeCodeHostProvider: CodeHostDeploymentReviewing {

    func pendingDeployments(runId: String, in repository: CodeRepository) async throws -> [CodePendingDeployment] {
        [CodePendingDeployment(environmentId: 1, environmentName: "production", currentUserCanApprove: true)]
    }

    func reviewDeployments(runId: String, environmentIds: [Int], state: CodeDeploymentReviewState, comment: String,
                           in repository: CodeRepository) async throws {}
}

/// GitLab deployment approvals in the fake data mode: one deployment
/// waiting for one approval; approvals and jobs are accepted and forgotten.
extension FakeCodeHostProvider: CodeHostDeploymentApproving {

    func deploymentApprovalStatus(deploymentId: String, projectId: String) async throws -> CodeDeploymentApprovalStatus {
        CodeDeploymentApprovalStatus(status: "blocked", pendingApprovalCount: 1)
    }

    func submitDeploymentApproval(deploymentId: String, projectId: String, state: CodeDeploymentReviewState,
                                  comment: String) async throws {}

    func playJob(id jobId: String, projectId: String) async throws {}
}

/// The Live Activity's GitLab lookup in the fake data mode: every waiting
/// job has a blocked deployment.
extension FakeCodeHostProvider: CodeHostBlockedDeploymentFinding {

    func blockedDeploymentId(jobId: String?, pipelineId: String, projectId: String) async throws -> String? {
        "1"
    }
}

/// Azure DevOps pipeline approvals in the fake data mode: accepted and
/// forgotten.
extension FakeCodeHostProvider: CodeHostPipelineApproving {

    func submitPipelineApproval(approvalId: String, projectId: String, state: CodeDeploymentReviewState,
                                comment: String) async throws {}
}
#endif
