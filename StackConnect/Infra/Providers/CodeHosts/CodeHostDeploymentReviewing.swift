import Foundation

/// One deployment of a run waiting for a reviewer (an environment with
/// required reviewers).
struct CodePendingDeployment: Equatable, Sendable {
    /// The environment's id on the host (what the review is sent with).
    let environmentId: Int
    let environmentName: String
    /// The token's user is one of the environment's reviewers.
    let currentUserCanApprove: Bool
}

/// What a deployment review decides.
enum CodeDeploymentReviewState: String, Sendable {
    case approved
    case rejected
}

/// Deployment reviews (plan `push-subscription.md`, Phase 3): the "Approve"
/// / "Reject" actions of a "Deploy waiting for approval" push run on the
/// device with the user's own token. GitHub only for now
/// (`/actions/runs/{id}/pending_deployments`).
///
/// Permissions: the token's user must be a required reviewer of the
/// environment; a fine-grained token needs "Deployments: Read and write"
/// (and "Actions: Read"), a classic one `repo`.
protocol CodeHostDeploymentReviewing: Sendable {
    /// The deployments of run `runId` waiting for a review.
    func pendingDeployments(runId: String, in repository: CodeRepository) async throws -> [CodePendingDeployment]
    /// Approves or rejects the deployments of run `runId` to
    /// `environmentIds`.
    func reviewDeployments(runId: String, environmentIds: [Int], state: CodeDeploymentReviewState, comment: String,
                           in repository: CodeRepository) async throws
}

extension CodeHostProviderMaking {

    /// The deployment review side of `account`, or `nil` when its
    /// credentials are gone from the Keychain or its host has none.
    @MainActor
    func makeDeploymentReviewer(for account: AccountModel, keychain: KeyStorable) -> (any CodeHostDeploymentReviewing)? {
        makeProvider(for: account, keychain: keychain) as? any CodeHostDeploymentReviewing
    }
}
