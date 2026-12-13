import Foundation

/// Azure DevOps pipeline approvals (`PATCH {project}/_apis/pipelines/approvals`),
/// for the "Deploy waiting for approval" push's actions and the CI run Live
/// Activity's Approve / Reject (plan `push-subscription.md`, "Phase 3
/// contract: Azure DevOps").
extension AzureDevOpsCodeHostProvider: CodeHostPipelineApproving {

    /// `[{approvalId, status, comment}]`. Azure answers 401 / 403 for a
    /// token without "Build (Read & execute)", and 400 with its reason when
    /// it refuses (not an approver, already completed, own run): mapped by
    /// `approvalError(hostMessage:)`.
    func submitPipelineApproval(approvalId: String, projectId: String, state: CodeDeploymentReviewState,
                                comment: String) async throws {
        let approvalsURL = try url("/\(CodeHostHTTPClient.segment(projectId))/_apis/pipelines/approvals",
                                   query: [("api-version", Self.apiVersion)])
        let body = [AzureApprovalUpdate(approvalId: approvalId, status: state.rawValue, comment: comment)]
        do {
            _ = try await client.pullRequestWrite(.patch, approvalsURL, body: body)
        } catch CodePullRequestWriteError.actionRejected(let message) {
            throw Self.approvalError(hostMessage: message)
        }
    }

    /// Azure's English reasons. A run the user started, on a check that
    /// forbids approving one's own runs; a user who isn't one of the
    /// approvers; anything else: the approval isn't pending anymore.
    static func approvalError(hostMessage: String?) -> Error {
        let message = hostMessage?.lowercased() ?? ""
        if message.contains("own run") || message.contains("requested the run") || message.contains("run they") {
            return CodeDeploymentApprovalError.selfApprovalNotAllowed
        }
        if message.contains("not authorized") || message.contains("permission") || message.contains("not an approver")
            || message.contains("not allowed") || message.contains("does not have") {
            return CodeDeploymentApprovalError.notAllowed
        }
        return CodeHostError.actionRejected
    }
}

// MARK: - Wire types

/// One entry of the Approvals `PATCH` body.
struct AzureApprovalUpdate: Encodable, Equatable {
    let approvalId: String
    /// `approved` or `rejected`.
    let status: String
    let comment: String
}
