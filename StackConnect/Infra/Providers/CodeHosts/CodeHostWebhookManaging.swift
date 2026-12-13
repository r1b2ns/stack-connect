import Foundation

/// A repository webhook on a code host, as far as the app cares: its id and
/// where it delivers.
struct CodeHostWebhook: Equatable, Sendable {
    let id: String
    /// The delivery URL (`config.url` on GitHub); `nil` when the host hides
    /// it.
    let url: String?
    let events: [String]
    let isActive: Bool
}

/// What a webhook the app creates must carry.
struct CodeHostWebhookConfig: Equatable, Sendable {
    let url: String
    /// The HMAC secret the host signs every delivery with (the relay's).
    let secret: String
    let events: [String]
}

/// The webhook side of a code host account (plan `push-subscription.md`
/// §2.1): the app creates, in each repository the user turns on in Settings
/// › Push, the webhook that feeds the relay, with the user's own token (it
/// never leaves the device): GitHub and GitLab repository webhooks, Azure
/// DevOps service hook subscriptions.
///
/// Permissions: GitHub needs, on a classic token, `admin:repo_hook`; on a
/// fine-grained token, the repository permission "Webhooks: Read and
/// write"; and the user must be an admin of the repository. Without them
/// the hooks endpoints answer 404 (or 403): `CodeHostError.notFound` /
/// `.missingScope`.
protocol CodeHostWebhookManaging: Sendable {
    func webhooks(in repository: CodeRepository) async throws -> [CodeHostWebhook]
    func createWebhook(in repository: CodeRepository, config: CodeHostWebhookConfig) async throws -> CodeHostWebhook
    func updateWebhook(id: String, in repository: CodeRepository, config: CodeHostWebhookConfig) async throws
    /// Replaces the events of a webhook only, keeping its URL and secret
    /// (the device never stores the secret).
    func updateWebhookEvents(id: String, in repository: CodeRepository, events: [String]) async throws
    func deleteWebhook(id: String, in repository: CodeRepository) async throws
    /// `false` when an event can only be added to an existing webhook with
    /// its secret (Azure DevOps: one service hook subscription per event,
    /// each created with the relay's secret, which the device never
    /// stores). The registrar then asks the relay for the hook again
    /// (same id and secret) and reconciles it instead of
    /// `updateWebhookEvents`. Default `true`.
    var canAddEventsWithoutSecret: Bool { get }
}

extension CodeHostWebhookManaging {
    var canAddEventsWithoutSecret: Bool { true }
}

// MARK: - Relay hook details (Azure DevOps)

/// What the relay's hook needs to know of a repository besides its path,
/// on a host whose deliveries name it by ids the app doesn't store
/// (Azure DevOps, plan `push-subscription.md`, "Phase 3 contract: Azure
/// DevOps").
struct CodeHostPushHookDetails: Equatable, Sendable {
    /// The Git repository GUID.
    let externalRepositoryId: String
    /// The project GUID.
    let externalProjectId: String
    /// Without `refs/heads/`; `nil` for an empty repository.
    let defaultBranch: String?
    /// The token owner's identity GUID (lowercased), when readable.
    let actorIds: [String]
    /// The token owner's unique name (email, lowercased), when readable.
    let actorLogins: [String]
}

/// Reads `CodeHostPushHookDetails` from the host (Azure DevOps).
protocol CodeHostPushHookDescribing: Sendable {
    func pushHookDetails(for repository: CodeRepository) async throws -> CodeHostPushHookDetails
}

// MARK: - Push scopes (Azure DevOps)

/// Whether the token may do what push needs on its host.
enum CodeHostPushScopeCheck: Equatable, Sendable {
    case granted
    /// The token reads, but can't manage the webhooks (Azure DevOps:
    /// "Service Hooks (Read & write)" is missing).
    case missing
}

/// A cheap probe of the token's push scopes, asked only when push is
/// turned on for an account (Azure DevOps personal access tokens carry
/// scopes that reading doesn't need).
protocol CodeHostPushScopeChecking: Sendable {
    func checkPushScopes() async throws -> CodeHostPushScopeCheck
}

extension CodeHostProviderMaking {

    /// The relay hook details side of `account`, or `nil` when its
    /// credentials are gone or its host needs none (GitHub, GitLab).
    @MainActor
    func makePushHookDescriber(for account: AccountModel, keychain: KeyStorable) -> (any CodeHostPushHookDescribing)? {
        makeProvider(for: account, keychain: keychain) as? any CodeHostPushHookDescribing
    }

    /// The push scope probe of `account`, or `nil` when its credentials are
    /// gone or its host has no scopes to check (GitHub, GitLab).
    @MainActor
    func makePushScopeChecker(for account: AccountModel, keychain: KeyStorable) -> (any CodeHostPushScopeChecking)? {
        makeProvider(for: account, keychain: keychain) as? any CodeHostPushScopeChecking
    }
}

extension CodeHostProviderMaking {

    /// The webhook side of `account`, or `nil` when its credentials are gone
    /// from the Keychain or its host has none yet.
    @MainActor
    func makeWebhookManager(for account: AccountModel, keychain: KeyStorable) -> (any CodeHostWebhookManaging)? {
        makeProvider(for: account, keychain: keychain) as? any CodeHostWebhookManaging
    }
}
