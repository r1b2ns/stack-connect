import Foundation

/// GitLab REST v4 To-Do writes (plan `code-repositories-and-feed.md`, phase
/// 6): one To-Do done (`POST /todos/:id/mark_as_done`), every pending one
/// done (`POST /todos/mark_as_done`, 204). They take the `api` scope: a
/// `read_api` token gets 403 (`.missingScope`). GitLab can't mute a To-Do.
///
/// Also the feed's repository lookup by path
/// (`GET /projects/:url-encoded-path`).
extension GitLabCodeHostProvider: CodeInboxWriting, CodeRepositoryLookup {

    func markRead(_ item: CodeInboxItem) async throws {
        _ = try await client.write(.post, try url("/todos/\(CodeHostHTTPClient.segment(item.id))/mark_as_done"))
    }

    func markAllRead() async throws {
        _ = try await client.write(.post, try url("/todos/mark_as_done"))
    }

    func repository(path: String) async throws -> CodeRepository {
        guard !path.isEmpty else { throw CodeHostError.notFound }
        let (project, _) = try await client.get(GitLabProject.self, from: try url("/projects/\(CodeHostHTTPClient.segment(path))"))
        return Self.map(project)
    }
}
