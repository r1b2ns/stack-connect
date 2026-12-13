import Foundation

/// GitLab project webhooks (`/projects/:id/hooks`), the push relay's data
/// source for GitLab (plan `push-subscription.md`, "Phase 3 contract:
/// GitLab"). They need a token with the `api` scope and the Maintainer role
/// in the project: GitLab answers 403 (`CodeHostError.missingScope`)
/// otherwise.
///
/// A webhook's `events` are GitLab's hook flags
/// (`PushWebhookEvents.GitLab`): the ones set to `true`. The relay's secret
/// goes in `token` (GitLab sends it back in `X-Gitlab-Token`; it signs
/// nothing). TLS is always checked.
extension GitLabCodeHostProvider: CodeHostWebhookManaging {

    /// The first page of 100.
    func webhooks(in repository: CodeRepository) async throws -> [CodeHostWebhook] {
        let (hooks, _) = try await client.get([GitLabWebhook].self, from: try hooksURL(repository, query: [("per_page", "100")]))
        return hooks.map(Self.map)
    }

    func createWebhook(in repository: CodeRepository, config: CodeHostWebhookConfig) async throws -> CodeHostWebhook {
        let body = GitLabWebhookBody(url: config.url, token: config.secret, events: config.events)
        return Self.map(try await client.write(.post, try hooksURL(repository), body: body, as: GitLabWebhook.self))
    }

    /// `PUT` with the URL, the secret and every flag.
    func updateWebhook(id: String, in repository: CodeRepository, config: CodeHostWebhookConfig) async throws {
        let body = GitLabWebhookBody(url: config.url, token: config.secret, events: config.events)
        _ = try await client.write(.put, try hookURL(id, in: repository), body: body)
    }

    /// GitLab's `PUT` needs the URL: read from the hook first. Without
    /// `token` GitLab keeps the secret (the device never stores it).
    func updateWebhookEvents(id: String, in repository: CodeRepository, events: [String]) async throws {
        let (hook, _) = try await client.get(GitLabWebhook.self, from: try hookURL(id, in: repository))
        guard let url = hook.url, !url.isEmpty else { throw CodeHostError.invalidResponse }
        _ = try await client.write(.put, try hookURL(id, in: repository), body: GitLabWebhookBody(url: url, token: nil, events: events))
    }

    /// A webhook already gone counts as deleted.
    func deleteWebhook(id: String, in repository: CodeRepository) async throws {
        do {
            _ = try await client.write(.delete, try hookURL(id, in: repository))
        } catch CodeHostError.notFound {
            return
        }
    }

    // MARK: - URLs

    /// The project as the hooks endpoints take it: its numeric id, else its
    /// URL-encoded path (`group%2Fapp`, which GitLab accepts too) for a
    /// repository known by its path only.
    static func projectReference(_ repository: CodeRepository) -> String {
        repository.externalId.isEmpty ? CodeHostHTTPClient.segment(repository.fullPath) : repository.externalId
    }

    private func hooksURL(_ repository: CodeRepository, query: [(String, String)] = []) throws -> URL {
        try url("/projects/\(Self.projectReference(repository))/hooks", query: query)
    }

    private func hookURL(_ id: String, in repository: CodeRepository) throws -> URL {
        try url("/projects/\(Self.projectReference(repository))/hooks/\(CodeHostHTTPClient.segment(id))")
    }

    static func map(_ hook: GitLabWebhook) -> CodeHostWebhook {
        // GitLab disables a failing hook for a while (`disabled_until`); it
        // comes back on its own.
        CodeHostWebhook(id: String(hook.id), url: hook.url, events: hook.enabledEvents, isActive: hook.disabledUntil == nil)
    }
}

// MARK: - Wire types

struct GitLabWebhook: Decodable {
    let id: Int
    let url: String?
    let disabledUntil: String?
    /// Every flag of `PushWebhookEvents.GitLab.all` GitLab sent, by name.
    let flags: [String: Bool]

    /// The flags set to `true`, in `PushWebhookEvents.GitLab.all`'s order.
    var enabledEvents: [String] {
        PushWebhookEvents.GitLab.all.filter { flags[$0] == true }
    }

    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        id = try container.decode(Int.self, forKey: Key(stringValue: "id"))
        url = try container.decodeIfPresent(String.self, forKey: Key(stringValue: "url"))
        disabledUntil = try? container.decodeIfPresent(String.self, forKey: Key(stringValue: "disabled_until"))
        var flags: [String: Bool] = [:]
        for name in PushWebhookEvents.GitLab.all {
            if let value = try? container.decodeIfPresent(Bool.self, forKey: Key(stringValue: name)) {
                flags[name] = value
            }
        }
        self.flags = flags
    }
}

/// `POST` / `PUT` of a project hook: every flag the app knows set
/// explicitly (`true` when in `events`), push events off, TLS checked. No
/// `token` keeps the current secret on a `PUT`.
struct GitLabWebhookBody: Encodable {
    let url: String
    let token: String?
    let events: [String]

    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        try container.encode(url, forKey: Key(stringValue: "url"))
        try container.encodeIfPresent(token, forKey: Key(stringValue: "token"))
        try container.encode(false, forKey: Key(stringValue: "push_events"))
        let wanted = Set(events)
        for name in PushWebhookEvents.GitLab.all {
            try container.encode(wanted.contains(name), forKey: Key(stringValue: name))
        }
        try container.encode(true, forKey: Key(stringValue: "enable_ssl_verification"))
    }
}
