#if DEBUG
import Foundation

/// Settings › Push in the fake data mode: every GitHub and GitLab repository accepts
/// its webhook, nothing is kept (no call leaves the device).
extension FakeCodeHostProvider: CodeHostWebhookManaging {

    func webhooks(in repository: CodeRepository) async throws -> [CodeHostWebhook] {
        []
    }

    func createWebhook(in repository: CodeRepository, config: CodeHostWebhookConfig) async throws -> CodeHostWebhook {
        CodeHostWebhook(id: "1", url: config.url, events: config.events, isActive: true)
    }

    func updateWebhook(id: String, in repository: CodeRepository, config: CodeHostWebhookConfig) async throws {}

    func updateWebhookEvents(id: String, in repository: CodeRepository, events: [String]) async throws {}

    func deleteWebhook(id: String, in repository: CodeRepository) async throws {}
}
#endif
