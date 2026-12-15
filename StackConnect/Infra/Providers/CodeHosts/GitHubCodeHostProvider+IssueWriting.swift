import Foundation

/// GitHub REST v3 issue writes (plan `code-repositories-and-feed.md`,
/// phase 5): create (`POST /repos/{r}/issues`), edit, close and reopen
/// (`PATCH /repos/{r}/issues/{n}`, `state` with `state_reason`
/// `completed` / `not_planned` / `reopened`), comment
/// (`POST /issues/{n}/comments`), and the labels a new issue can take
/// (`GET /repos/{r}/labels`).
///
/// Permissions: classic tokens need `public_repo` (public repositories) or
/// `repo`; fine-grained tokens "Issues: Read and write". Without them
/// GitHub answers 403 (`.missingScope`), or 404 for a fine-grained token
/// that can't see the repository. Labels and assignees the user may not set
/// (no triage role) are silently dropped by GitHub.
extension GitHubCodeHostProvider: CodeIssueWriting {

    func createIssue(_ draft: CodeIssueDraft, in repository: CodeRepository) async throws -> CodeIssue {
        let body = GitHubIssueWriteBody(title: draft.title, body: draft.body.isEmpty ? nil : draft.body,
                                        labels: draft.labels.isEmpty ? nil : draft.labels,
                                        assignees: draft.assignees.isEmpty ? nil : draft.assignees)
        let created = try await client.write(.post, try url("/repos/\(repository.fullPath)/issues"), body: body, as: GitHubIssue.self)
        return Self.map(created)
    }

    func editIssue(number: Int, _ edit: CodeIssueEdit, in repository: CodeRepository) async throws -> CodeIssue {
        let body = GitHubIssueWriteBody(title: edit.title, body: edit.body, labels: edit.labels, assignees: edit.assignees,
                                        state: edit.state.map { $0 == .closed ? "closed" : "open" },
                                        stateReason: edit.state.map { Self.stateReason($0, closeReason: edit.closeReason) })
        let updated = try await client.write(.patch, try url("/repos/\(repository.fullPath)/issues/\(number)"), body: body,
                                             as: GitHubIssue.self)
        return Self.map(updated)
    }

    /// `completed` unless closed as not planned; `reopened` when opening.
    static func stateReason(_ state: CodeIssueState, closeReason: CodeIssueCloseReason?) -> String {
        guard state == .closed else { return "reopened" }
        switch closeReason {
        case .notPlanned?: return "not_planned"
        case .duplicate?:  return "duplicate"
        case .completed?, nil: return "completed"
        }
    }

    func addIssueComment(_ body: String, number: Int, in repository: CodeRepository) async throws -> CodeIssueComment {
        let comment = try await client.write(.post, try url("/repos/\(repository.fullPath)/issues/\(number)/comments"),
                                             body: GitHubCommentBody(body: body), as: GitHubIssueComment.self)
        return CodeIssueComment(id: String(comment.id), author: comment.user?.login, body: comment.body ?? body,
                                createdAt: CodeHostDate.parse(comment.createdAt), webURL: CodeHostWebURL.parse(comment.htmlURL))
    }

    func issueLabels(in repository: CodeRepository) async throws -> [CodeLabel] {
        let (labels, _) = try await client.get([GitHubIssue.Label].self, from: try url("/repos/\(repository.fullPath)/labels",
                                                                                        query: [("per_page", "100")]))
        return labels.compactMap { label in label.name.map { CodeLabel(name: $0, colorHex: label.color) } }
    }
}

// MARK: - Wire types

/// The fields of a create or an edit; what isn't set stays out (GitHub reads
/// `null` as "clear").
struct GitHubIssueWriteBody: Encodable {
    var title: String?
    var body: String?
    var labels: [String]?
    var assignees: [String]?
    var state: String?
    var stateReason: String?

    enum CodingKeys: String, CodingKey {
        case title, body, labels, assignees, state
        case stateReason = "state_reason"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(title, forKey: .title)
        try container.encodeIfPresent(body, forKey: .body)
        try container.encodeIfPresent(labels, forKey: .labels)
        try container.encodeIfPresent(assignees, forKey: .assignees)
        try container.encodeIfPresent(state, forKey: .state)
        try container.encodeIfPresent(stateReason, forKey: .stateReason)
    }
}
