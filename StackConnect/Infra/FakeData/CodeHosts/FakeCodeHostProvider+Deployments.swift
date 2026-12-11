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
#endif
