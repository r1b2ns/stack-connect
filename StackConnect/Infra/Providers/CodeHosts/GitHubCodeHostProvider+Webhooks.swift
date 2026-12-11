import Foundation

/// GitHub repository webhooks (`/repos/{owner}/{repo}/hooks`), the CI Live
/// Activity's data source (plan `push-subscription.md` §2.1). Classic
/// tokens need `admin:repo_hook`, fine-grained ones "Webhooks: Read and
/// write"; the user must be a repository admin. GitHub answers 404 when
/// either is missing.
extension GitHubCodeHostProvider: CodeHostWebhookManaging {

    /// The first page of 100 (a repository has at most 20 webhooks per
    /// event on GitHub).
    func webhooks(in repository: CodeRepository) async throws -> [CodeHostWebhook] {
        let (hooks, _) = try await client.get([GitHubWebhook].self, from: try hooksURL(repository, query: [("per_page", "100")]))
        return hooks.map(Self.map)
    }

    func createWebhook(in repository: CodeRepository, config: CodeHostWebhookConfig) async throws -> CodeHostWebhook {
        let hook = try await client.write(.post, try hooksURL(repository),
                                          body: GitHubWebhookBody(name: "web", config: config),
                                          as: GitHubWebhook.self)
        return Self.map(hook)
    }

    func updateWebhook(id: String, in repository: CodeRepository, config: CodeHostWebhookConfig) async throws {
        _ = try await client.write(.patch, try hookURL(id, in: repository), body: GitHubWebhookBody(name: nil, config: config))
    }

    /// `PATCH` with `events` (and `active`) only: GitHub keeps `config`, so
    /// the secret is untouched.
    func updateWebhookEvents(id: String, in repository: CodeRepository, events: [String]) async throws {
        _ = try await client.write(.patch, try hookURL(id, in: repository), body: GitHubWebhookEventsBody(events: events))
    }

    /// A webhook already gone counts as deleted.
    func deleteWebhook(id: String, in repository: CodeRepository) async throws {
        do {
            _ = try await client.write(.delete, try hookURL(id, in: repository))
        } catch CodeHostError.notFound {
            return
        }
    }

    private func hooksURL(_ repository: CodeRepository, query: [(String, String)] = []) throws -> URL {
        try url("/repos/\(repository.fullPath)/hooks", query: query)
    }

    private func hookURL(_ id: String, in repository: CodeRepository) throws -> URL {
        try url("/repos/\(repository.fullPath)/hooks/\(CodeHostHTTPClient.segment(id))")
    }

    static func map(_ hook: GitHubWebhook) -> CodeHostWebhook {
        CodeHostWebhook(id: String(hook.id), url: hook.config?.url, events: hook.events ?? [], isActive: hook.active ?? false)
    }
}

// MARK: - Wire types

struct GitHubWebhook: Decodable {
    struct Config: Decodable {
        let url: String?
    }

    let id: Int
    let active: Bool?
    let events: [String]?
    let config: Config?
}

/// `POST` (with `name: "web"`) and `PATCH` (without) of a repository
/// webhook: JSON deliveries signed with `secret`, TLS checked.
struct GitHubWebhookBody: Encodable {
    struct Config: Encodable {
        let url: String
        let contentType = "json"
        let secret: String
        let insecureSSL = "0"

        enum CodingKeys: String, CodingKey {
            case url, secret
            case contentType = "content_type"
            case insecureSSL = "insecure_ssl"
        }
    }

    let name: String?
    let active = true
    let events: [String]
    let config: Config

    init(name: String?, config: CodeHostWebhookConfig) {
        self.name = name
        self.events = config.events
        self.config = Config(url: config.url, secret: config.secret)
    }

    enum CodingKeys: String, CodingKey {
        case name, active, events, config
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(name, forKey: .name)
        try container.encode(active, forKey: .active)
        try container.encode(events, forKey: .events)
        try container.encode(config, forKey: .config)
    }
}

/// `PATCH` of a repository webhook's events only (no `config`, which
/// GitHub would replace, secret included).
struct GitHubWebhookEventsBody: Encodable {
    let active = true
    let events: [String]

    enum CodingKeys: String, CodingKey {
        case active, events
    }
}
