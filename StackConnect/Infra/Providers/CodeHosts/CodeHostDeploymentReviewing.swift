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

// MARK: - Deployment approvals (GitLab)

/// A deployment as an approval needs to see it (GitLab:
/// `GET /projects/:id/deployments/:deployment_id`).
struct CodeDeploymentApprovalStatus: Equatable, Sendable {
    /// GitLab's raw status ("blocked", "running", "success", …).
    let status: String
    /// Approvals still missing before it can go on (0 when it needs none,
    /// or has them all).
    let pendingApprovalCount: Int

    /// Waiting: for approvals, or for someone to run its manual job.
    var isBlocked: Bool { status == "blocked" }
    /// Waiting for approvals (not only for a manual job).
    var awaitsApproval: Bool { isBlocked && pendingApprovalCount > 0 }
}

/// Why GitLab refused an approval, when it says why.
enum CodeDeploymentApprovalError: Error, Equatable, Sendable {
    /// The user started the deployment, and the protected environment
    /// doesn't allow self-approval.
    case selfApprovalNotAllowed
    /// The user isn't an approver of the protected environment.
    case notAllowed
}

/// Deployment approvals (plan `push-subscription.md`, "Phase 3 contract:
/// GitLab"): the "Approve" / "Reject" actions of a GitLab "Deploy waiting
/// for approval" push run on the device with the user's own token. GitLab
/// only (protected environments with required approvals).
///
/// Permissions: the token needs the `api` scope, and its user must be an
/// approver of the protected environment; playing the job needs the
/// Developer role (and the right to deploy to the environment).
protocol CodeHostDeploymentApproving: Sendable {
    /// The deployment `deploymentId` of project `projectId`.
    func deploymentApprovalStatus(deploymentId: String, projectId: String) async throws -> CodeDeploymentApprovalStatus
    /// Approves or rejects it. Throws `CodeDeploymentApprovalError` when
    /// GitLab says why it refused, else `CodeHostError`.
    func submitDeploymentApproval(deploymentId: String, projectId: String, state: CodeDeploymentReviewState,
                                  comment: String) async throws
    /// Starts the manual job `jobId` (`POST /jobs/:id/play`).
    func playJob(id jobId: String, projectId: String) async throws
}

extension CodeHostProviderMaking {

    /// The deployment approval side of `account`, or `nil` when its
    /// credentials are gone from the Keychain or its host has none.
    @MainActor
    func makeDeploymentApprover(for account: AccountModel, keychain: KeyStorable) -> (any CodeHostDeploymentApproving)? {
        guard let credentials = CodeHostCredentials.load(accountId: account.id, keychain: keychain) else { return nil }
        return makeDeploymentApprover(credentials: credentials)
    }
}

/// Finds the deployment a CI job waits on (GitLab), for the CI run Live
/// Activity's Approve / Reject: its state names the pipeline and the job
/// waiting, not the deployment an approval is sent to.
protocol CodeHostBlockedDeploymentFinding: Sendable {
    /// The id of the blocked deployment of job `jobId` in project
    /// `projectId`; without a job, the newest blocked deployment of pipeline
    /// `pipelineId`. `nil` when none is blocked: the job waits to be run by
    /// hand, not for an approval (or it isn't waiting anymore).
    func blockedDeploymentId(jobId: String?, pipelineId: String, projectId: String) async throws -> String?
}

extension CodeHostProviderMaking {

    /// The blocked deployment lookup of `account`, or `nil` when its
    /// credentials are gone from the Keychain or its host has none.
    @MainActor
    func makeBlockedDeploymentFinder(for account: AccountModel, keychain: KeyStorable) -> (any CodeHostBlockedDeploymentFinding)? {
        guard let credentials = CodeHostCredentials.load(accountId: account.id, keychain: keychain) else { return nil }
        return makeBlockedDeploymentFinder(credentials: credentials)
    }
}

// MARK: - Pipeline approvals (Azure DevOps)

/// Azure DevOps pipeline approvals (plan `push-subscription.md`, "Phase 3
/// contract: Azure DevOps"): the "Approve" / "Reject" actions of a "Deploy
/// waiting for approval" push, and of a CI run Live Activity waiting for an
/// approval, run on the device with the user's own token
/// (`PATCH {project}/_apis/pipelines/approvals`).
///
/// Permissions: the token needs the "Build (Read & execute)" scope, and its
/// user must be an approver of the stage's check (environment or
/// resource). Azure DevOps answers 401 / 403 otherwise, or 400 with its
/// reason.
protocol CodeHostPipelineApproving: Sendable {
    /// Approves or rejects the pending approval `approvalId` of project
    /// `projectId` (its GUID, or its name). Throws
    /// `CodeDeploymentApprovalError` when the host says why it refused,
    /// else `CodeHostError`.
    func submitPipelineApproval(approvalId: String, projectId: String, state: CodeDeploymentReviewState,
                                comment: String) async throws
}

extension CodeHostProviderMaking {

    /// The pipeline approval side of `account`, or `nil` when its
    /// credentials are gone from the Keychain or its host has none.
    @MainActor
    func makePipelineApprover(for account: AccountModel, keychain: KeyStorable) -> (any CodeHostPipelineApproving)? {
        makeProvider(for: account, keychain: keychain) as? any CodeHostPipelineApproving
    }
}
