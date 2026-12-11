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
/// never leaves the device). Only GitHub for now; GitLab and Azure DevOps
/// come later.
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
}

extension CodeHostProviderMaking {

    /// The webhook side of `account`, or `nil` when its credentials are gone
    /// from the Keychain or its host has none yet.
    @MainActor
    func makeWebhookManager(for account: AccountModel, keychain: KeyStorable) -> (any CodeHostWebhookManaging)? {
        makeProvider(for: account, keychain: keychain) as? any CodeHostWebhookManaging
    }
}
