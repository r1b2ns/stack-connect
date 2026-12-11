import Foundation

/// GitHub Actions deployment reviews
/// (`/repos/{owner}/{repo}/actions/runs/{run_id}/pending_deployments`), for
/// the "Deploy waiting for approval" push's actions.
extension GitHubCodeHostProvider: CodeHostDeploymentReviewing {

    func pendingDeployments(runId: String, in repository: CodeRepository) async throws -> [CodePendingDeployment] {
        let (deployments, _) = try await client.get([GitHubPendingDeployment].self, from: try pendingDeploymentsURL(runId, in: repository))
        return deployments.compactMap { deployment in
            guard let environment = deployment.environment, let id = environment.id else { return nil }
            return CodePendingDeployment(environmentId: id, environmentName: environment.name ?? "",
                                         currentUserCanApprove: deployment.currentUserCanApprove ?? false)
        }
    }

    /// `POST` (200 with the deployments created; 422 once already reviewed).
    func reviewDeployments(runId: String, environmentIds: [Int], state: CodeDeploymentReviewState, comment: String,
                           in repository: CodeRepository) async throws {
        let body = GitHubDeploymentReviewBody(environmentIds: environmentIds, state: state.rawValue, comment: comment)
        _ = try await client.write(.post, try pendingDeploymentsURL(runId, in: repository), body: body)
    }

    private func pendingDeploymentsURL(_ runId: String, in repository: CodeRepository) throws -> URL {
        try url("/repos/\(repository.fullPath)/actions/runs/\(CodeHostHTTPClient.segment(runId))/pending_deployments")
    }
}

// MARK: - Wire types

struct GitHubPendingDeployment: Decodable {
    struct Environment: Decodable {
        let id: Int?
        let name: String?
    }

    let environment: Environment?
    let currentUserCanApprove: Bool?

    enum CodingKeys: String, CodingKey {
        case environment
        case currentUserCanApprove = "current_user_can_approve"
    }
}

struct GitHubDeploymentReviewBody: Encodable {
    let environmentIds: [Int]
    let state: String
    let comment: String

    enum CodingKeys: String, CodingKey {
        case environmentIds = "environment_ids"
        case state, comment
    }
}
