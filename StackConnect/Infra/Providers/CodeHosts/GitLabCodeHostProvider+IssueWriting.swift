import Foundation

/// GitLab REST v4 issue writes (plan `code-repositories-and-feed.md`,
/// phase 5): create (`POST /projects/:id/issues`), edit, close and reopen
/// (`PUT /projects/:id/issues/:iid`, `state_event=close|reopen`), comment
/// (`POST /issues/:iid/notes`), and the project's labels
/// (`GET /projects/:id/labels`). GitLab has no close reason. Assignees are
/// sent as user ids (`assignee_ids`), looked up by username
/// (`GET /users?username=`).
///
/// A write takes the `api` scope (`read_api` only reads: 403,
/// `.missingScope`) and the Reporter role in the project (Guests may only
/// open issues).
extension GitLabCodeHostProvider: CodeIssueWriting {

    func createIssue(_ draft: CodeIssueDraft, in repository: CodeRepository) async throws -> CodeIssue {
        let body = GitLabIssueWriteBody(title: draft.title, description: draft.body.isEmpty ? nil : draft.body,
                                        labels: draft.labels.isEmpty ? nil : draft.labels.joined(separator: ","),
                                        assigneeIds: draft.assignees.isEmpty ? nil : try await userIds(draft.assignees))
        let created = try await client.write(.post, try url("/projects/\(repository.externalId)/issues"), body: body,
                                             as: GitLabIssue.self)
        return Self.map(created)
    }

    func editIssue(number: Int, _ edit: CodeIssueEdit, in repository: CodeRepository) async throws -> CodeIssue {
        let body = GitLabIssueWriteBody(title: edit.title, description: edit.body,
                                        labels: edit.labels.map { $0.joined(separator: ",") },
                                        assigneeIds: try await edit.assignees.asyncMap(userIds),
                                        stateEvent: edit.state.map { $0 == .closed ? "close" : "reopen" })
        let updated = try await client.write(.put, try url("/projects/\(repository.externalId)/issues/\(number)"), body: body,
                                             as: GitLabIssue.self)
        return Self.map(updated)
    }

    func addIssueComment(_ body: String, number: Int, in repository: CodeRepository) async throws -> CodeIssueComment {
        let note = try await client.write(.post, try url("/projects/\(repository.externalId)/issues/\(number)/notes"),
                                          body: GitLabNoteBody(body: body), as: GitLabNote.self)
        return CodeIssueComment(id: String(note.id), author: note.author?.username, body: note.body ?? body,
                                createdAt: CodeHostDate.parse(note.createdAt), webURL: nil)
    }

    func issueLabels(in repository: CodeRepository) async throws -> [CodeLabel] {
        let (labels, _) = try await client.get([GitLabIssue.Label].self, from: try url("/projects/\(repository.externalId)/labels",
                                                                                        query: [("per_page", "100")]))
        return labels.map { CodeLabel(name: $0.name, colorHex: $0.color) }
    }

    /// The ids of `usernames` (one lookup each; an unknown one is left out).
    func userIds(_ usernames: [String]) async throws -> [Int] {
        var ids: [Int] = []
        for username in usernames {
            let (users, _) = try await client.get([GitLabUser].self, from: try url("/users", query: [("username", username)]))
            if let id = users.first?.id { ids.append(id) }
        }
        return ids
    }
}

private extension Optional {
    /// `transform` of the wrapped value, awaited.
    func asyncMap<Result>(_ transform: (Wrapped) async throws -> Result) async rethrows -> Result? {
        guard let value = self else { return nil }
        return try await transform(value)
    }
}

// MARK: - Wire types

/// The fields of a create or an edit; what isn't set stays out.
struct GitLabIssueWriteBody: Encodable {
    var title: String?
    var description: String?
    /// Comma-separated names.
    var labels: String?
    var assigneeIds: [Int]?
    /// "close" or "reopen".
    var stateEvent: String?

    enum CodingKeys: String, CodingKey {
        case title, description, labels
        case assigneeIds = "assignee_ids"
        case stateEvent = "state_event"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(title, forKey: .title)
        try container.encodeIfPresent(description, forKey: .description)
        try container.encodeIfPresent(labels, forKey: .labels)
        try container.encodeIfPresent(assigneeIds, forKey: .assigneeIds)
        try container.encodeIfPresent(stateEvent, forKey: .stateEvent)
    }
}
