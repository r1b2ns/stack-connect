import Foundation

/// GitLab deployment approvals (`/projects/:id/deployments/:id/approval`)
/// and manual jobs (`/projects/:id/jobs/:id/play`), for the "Deploy waiting
/// for approval" push's actions.
extension GitLabCodeHostProvider: CodeHostDeploymentApproving {

    func deploymentApprovalStatus(deploymentId: String, projectId: String) async throws -> CodeDeploymentApprovalStatus {
        let (deployment, _) = try await client.get(GitLabDeployment.self, from: try deploymentURL(deploymentId, projectId: projectId))
        return CodeDeploymentApprovalStatus(status: deployment.status ?? "", pendingApprovalCount: deployment.pendingApprovals)
    }

    /// `POST .../approval` (201). GitLab answers 400 with its reason when it
    /// refuses (self-approval, not an approver, already approved): mapped
    /// by `approvalError(hostMessage:)`.
    func submitDeploymentApproval(deploymentId: String, projectId: String, state: CodeDeploymentReviewState,
                                  comment: String) async throws {
        let url = try deploymentURL(deploymentId, projectId: projectId, suffix: "/approval")
        let body = GitLabDeploymentApprovalBody(status: state.rawValue, comment: comment.isEmpty ? nil : comment)
        do {
            _ = try await client.pullRequestWrite(.post, url, body: body)
        } catch CodePullRequestWriteError.actionRejected(let message) {
            throw Self.approvalError(hostMessage: message)
        }
    }

    func playJob(id jobId: String, projectId: String) async throws {
        let url = try url("/projects/\(CodeHostHTTPClient.segment(projectId))/jobs/\(CodeHostHTTPClient.segment(jobId))/play")
        _ = try await client.write(.post, url)
    }

    /// GitLab's English reasons (`Deployments::ApprovalService`): "You
    /// cannot approve your own deployment…", "You don't have permission to
    /// review this deployment…". Anything else: the deployment isn't
    /// waiting for this review anymore.
    static func approvalError(hostMessage: String?) -> Error {
        let message = hostMessage?.lowercased() ?? ""
        if message.contains("your own deployment") {
            return CodeDeploymentApprovalError.selfApprovalNotAllowed
        }
        if message.contains("permission") || message.contains("not allowed") {
            return CodeDeploymentApprovalError.notAllowed
        }
        return CodeHostError.actionRejected
    }

    private func deploymentURL(_ deploymentId: String, projectId: String, suffix: String = "") throws -> URL {
        try url("/projects/\(CodeHostHTTPClient.segment(projectId))/deployments/\(CodeHostHTTPClient.segment(deploymentId))\(suffix)")
    }
}

// MARK: - Wire types

/// The parts of a deployment an approval reads. `pending_approval_count`
/// (GitLab 16.x+) first; on older instances, the rules of
/// `approval_summary` (required approvals minus the approvals given).
struct GitLabDeployment: Decodable {
    struct ApprovalSummary: Decodable {
        struct Rule: Decodable {
            struct Approval: Decodable {
                let status: String?
            }

            let requiredApprovals: Int?
            let deploymentApprovals: [Approval]?

            enum CodingKeys: String, CodingKey {
                case requiredApprovals = "required_approvals"
                case deploymentApprovals = "deployment_approvals"
            }
        }

        let rules: [Rule]?
    }

    let status: String?
    let pendingApprovalCount: Int?
    let approvalSummary: ApprovalSummary?

    enum CodingKeys: String, CodingKey {
        case status
        case pendingApprovalCount = "pending_approval_count"
        case approvalSummary = "approval_summary"
    }

    var pendingApprovals: Int {
        if let pendingApprovalCount { return max(0, pendingApprovalCount) }
        return (approvalSummary?.rules ?? []).reduce(0) { total, rule in
            let approved = (rule.deploymentApprovals ?? []).filter { $0.status == "approved" }.count
            return total + max(0, (rule.requiredApprovals ?? 0) - approved)
        }
    }
}

struct GitLabDeploymentApprovalBody: Encodable {
    let status: String
    let comment: String?
}
