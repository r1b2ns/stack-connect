import Foundation

// MARK: - Project pipeline subscriptions

/// The Azure DevOps service hook subscriptions shared by every turned-on
/// repository of a project: the pipeline events can only filter by project
/// (`AzureServiceHookEvent.filtersByRepository == false`), so one
/// subscription per pipeline event and project delivers to the relay's
/// project hook (`POST /v1/azure-project-hooks`), which fans each delivery
/// out to the repository hooks of that project. A subscription per
/// repository would deliver every build once per turned-on repository.
protocol AzureProjectServiceHookManaging: Sendable {
    /// Exactly one subscription per pipeline event of `config.events`,
    /// filtered by `projectId`, delivering to `config.url`: the missing ones
    /// are created (with `config.secret`), duplicates deleted (best effort).
    /// Those already there are kept (the relay's project hook secret is
    /// stable). A failed create removes the ones created before it.
    func ensureProjectWebhook(projectId: String, config: CodeHostWebhookConfig) async throws
    /// Whether the token's user may delete service hook subscriptions in
    /// `projectId` (Service Hooks "Delete subscriptions"). Throws when the
    /// check itself can't be made.
    func canDeleteServiceHookSubscriptions(projectId: String) async throws -> Bool
    /// Every HTTP service hook subscription filtering on `projectId`
    /// (pipeline and repository events alike), with its consumer URL and
    /// creator.
    func serviceHookSubscriptions(inProject projectId: String) async throws -> [AzureServiceHookSubscription]
    /// Deletes each of `subscriptionIds`; one already gone counts as
    /// deleted. Refused ones don't stop the others:
    /// `AzureServiceHookError.deleteRefused` once every delete ran.
    func deleteServiceHookSubscriptions(_ subscriptionIds: [String]) async throws
}

extension CodeHostProviderMaking {

    /// The project pipeline subscriptions side of `account` (Azure DevOps),
    /// or `nil` when its credentials are gone or its host has none.
    @MainActor
    func makeAzureProjectHookManager(for account: AccountModel, keychain: KeyStorable) -> (any AzureProjectServiceHookManaging)? {
        makeProvider(for: account, keychain: keychain) as? any AzureProjectServiceHookManaging
    }
}

extension AzureDevOpsCodeHostProvider: AzureProjectServiceHookManaging {

    func ensureProjectWebhook(projectId: String, config: CodeHostWebhookConfig) async throws {
        let wanted = AzureServiceHookEvent.ordered(config.events).filter { !$0.filtersByRepository }
        let current = try await serviceHookSubscriptions().filter { $0.consumerInputs?["url"] == config.url }
        var kept: Set<String> = []
        var duplicates: [String] = []
        for subscription in current {
            guard let subscriptionId = subscription.id, let eventType = subscription.eventType else { continue }
            if kept.contains(eventType) {
                duplicates.append(subscriptionId)
            } else {
                kept.insert(eventType)
            }
        }
        let missing = wanted.filter { !kept.contains($0.eventType) }
        if !missing.isEmpty {
            let target = AzureHookTarget(projectId: projectId, repositoryId: "", defaultBranch: nil)
            let auth = try await basicAuthInputs()
            var created: [String] = []
            do {
                for event in missing {
                    if let id = try await createSubscription(event, target: target, config: config, auth: auth).id {
                        created.append(id)
                    }
                }
            } catch {
                await deleteQuietly(created)
                throw error
            }
        }
        // Best effort: a duplicate only delivers twice (the relay dedups).
        await deleteQuietly(duplicates)
        Log.print.info("[CodeHosts] Azure DevOps project pipeline subscriptions ready (\(missing.count) added, \(kept.count) kept)")
    }

    func serviceHookSubscriptions(inProject projectId: String) async throws -> [AzureServiceHookSubscription] {
        try await serviceHookSubscriptions().filter { $0.projectId?.caseInsensitiveCompare(projectId) == .orderedSame }
    }

    func deleteServiceHookSubscriptions(_ subscriptionIds: [String]) async throws {
        try await deleteSubscriptions(subscriptionIds)
    }

    func canDeleteServiceHookSubscriptions(projectId: String) async throws -> Bool {
        let namespace = try await serviceHooksNamespace()
        let permissionURL = try url("/_apis/permissions/\(CodeHostHTTPClient.segment(namespace.namespaceId))/\(namespace.deleteBit)", query: [
            ("tokens", "PublisherSecurity/\(projectId)"),
            ("api-version", Self.apiVersion)
        ])
        let (data, response) = try await client.get(permissionURL)
        try Self.requireJSON(data, response: response)
        let answer = try CodeHostHTTPClient.decode(AzureList<Bool>.self, from: data)
        guard let allowed = answer.value.first else { throw CodeHostError.invalidResponse }
        if !allowed {
            Log.print.notice("[CodeHosts] Azure DevOps: the user can't delete service hook subscriptions in this project")
        }
        return allowed
    }

    /// The Service Hooks security namespace and its "DeleteSubscriptions"
    /// bit, read by name from `GET _apis/securitynamespaces` (cached per
    /// organization).
    func serviceHooksNamespace() async throws -> AzureServiceHooksNamespace {
        if let cached = await AzureServiceHooksNamespaceCache.shared.namespace(for: organization) {
            return cached
        }
        let listURL = try url("/_apis/securitynamespaces", query: [("api-version", Self.apiVersion)])
        let (data, response) = try await client.get(listURL)
        try Self.requireJSON(data, response: response)
        let namespaces = try CodeHostHTTPClient.decode(AzureList<AzureSecurityNamespace>.self, from: data).value
        guard let found = AzureServiceHooksNamespace.from(namespaces) else { throw CodeHostError.invalidResponse }
        await AzureServiceHooksNamespaceCache.shared.save(found, for: organization)
        return found
    }
}

// MARK: - Security namespace

/// `GET _apis/securitynamespaces` entry, as far as the app reads it.
struct AzureSecurityNamespace: Decodable, Equatable, Sendable {
    struct Action: Decodable, Equatable, Sendable {
        let bit: Int?
        let name: String?
    }

    let namespaceId: String?
    let name: String?
    let actions: [Action]?
}

/// The Service Hooks namespace id and the bit of its "DeleteSubscriptions"
/// action.
struct AzureServiceHooksNamespace: Equatable, Sendable {
    static let namespaceName = "ServiceHooks"
    static let deleteActionName = "DeleteSubscriptions"

    let namespaceId: String
    let deleteBit: Int

    static func from(_ namespaces: [AzureSecurityNamespace]) -> AzureServiceHooksNamespace? {
        guard let namespace = namespaces.first(where: { $0.name?.caseInsensitiveCompare(namespaceName) == .orderedSame }),
              let id = namespace.namespaceId, !id.isEmpty,
              let bit = namespace.actions?.first(where: { $0.name?.caseInsensitiveCompare(deleteActionName) == .orderedSame })?.bit,
              bit > 0 else { return nil }
        return AzureServiceHooksNamespace(namespaceId: id, deleteBit: bit)
    }
}

/// The Service Hooks namespace per organization, for the app's lifetime
/// (the provider is built per call).
actor AzureServiceHooksNamespaceCache {
    static let shared = AzureServiceHooksNamespaceCache()

    private var byOrganization: [String: AzureServiceHooksNamespace] = [:]

    func namespace(for organization: String) -> AzureServiceHooksNamespace? {
        byOrganization[organization.lowercased()]
    }

    func save(_ namespace: AzureServiceHooksNamespace, for organization: String) {
        byOrganization[organization.lowercased()] = namespace
    }

    func removeAll() {
        byOrganization = [:]
    }
}
