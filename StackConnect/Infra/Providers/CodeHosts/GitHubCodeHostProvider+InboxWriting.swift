import Foundation

/// GitHub REST v3 inbox writes (plan `code-repositories-and-feed.md`, phase
/// 6): mark a thread read (`PATCH /notifications/threads/{id}`, 205), mark
/// every notification read (`PUT /notifications` with `last_read_at`, 202 or
/// 205), mute a thread (`PUT /notifications/threads/{id}/subscription` with
/// `ignored: true`). Notifications only answer classic tokens with the
/// `notifications` scope (a fine-grained token gets 403, `.missingScope`).
/// Each write forgets the polled answers (`pollingCache`), so the next read
/// isn't the cached one.
///
/// Also the feed's lookups: a repository by path (`GET /repos/{path}`) and a
/// release by id (`GET /repos/{r}/releases/{id}`).
extension GitHubCodeHostProvider: CodeInboxWriting, CodeInboxMuting, CodeRepositoryLookup, CodeReleaseLookup {

    func markRead(_ item: CodeInboxItem) async throws {
        _ = try await client.write(.patch, try url("/notifications/threads/\(CodeHostHTTPClient.segment(item.id))"))
        pollingCache.invalidate(headers: client.headers)
    }

    func markAllRead() async throws {
        let body = GitHubMarkNotificationsReadBody(lastReadAt: Self.isoTimestamp(client.now()), read: true)
        _ = try await client.write(.put, try url("/notifications"), body: body)
        pollingCache.invalidate(headers: client.headers)
    }

    func mute(_ item: CodeInboxItem) async throws {
        _ = try await client.write(.put, try url("/notifications/threads/\(CodeHostHTTPClient.segment(item.id))/subscription"),
                                   body: GitHubThreadSubscriptionBody(ignored: true))
        pollingCache.invalidate(headers: client.headers)
    }

    /// `2026-12-15T18:04:00Z`: what `last_read_at` takes.
    static func isoTimestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    // MARK: - Lookups

    func repository(path: String) async throws -> CodeRepository {
        let segments = path.split(separator: "/").map { CodeHostHTTPClient.segment(String($0)) }
        guard segments.count == 2 else { throw CodeHostError.notFound }
        let (repository, _) = try await client.get(GitHubRepository.self, from: try url("/repos/\(segments.joined(separator: "/"))"))
        return Self.map(repository)
    }

    func release(id: String, in repository: CodeRepository) async throws -> CodeRelease? {
        do {
            let (release, _) = try await client.get(GitHubReleaseDetail.self, from: try url(
                "/repos/\(repository.fullPath)/releases/\(CodeHostHTTPClient.segment(id))"
            ))
            return Self.map(release)
        } catch CodeHostError.notFound {
            return nil
        }
    }
}

// MARK: - Wire types

struct GitHubMarkNotificationsReadBody: Encodable {
    let lastReadAt: String
    let read: Bool

    enum CodingKeys: String, CodingKey {
        case read
        case lastReadAt = "last_read_at"
    }
}

struct GitHubThreadSubscriptionBody: Encodable {
    let ignored: Bool
}
