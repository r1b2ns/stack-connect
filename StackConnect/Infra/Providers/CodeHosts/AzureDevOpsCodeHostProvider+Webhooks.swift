import Foundation

/// Azure DevOps service hooks (`/_apis/hooks/subscriptions`), the push
/// relay's data source for Azure DevOps (plan `push-subscription.md`,
/// "Phase 3 contract: Azure DevOps").
///
/// Azure has no repository webhook: each event type is its own service hook
/// subscription of the organization (Web Hooks consumer, HTTP POST action),
/// filtered by project (and repository, for the Git events). The app's
/// "webhook" of a repository is the group of subscriptions delivering to
/// the relay's hook URL: its id lists their ids (`id1,id2,…`), its events
/// are their event types.
///
/// Deliveries carry HTTP Basic auth: user name `stackconnect`, the relay's
/// secret as the password (a confidential input on Azure's side). Creating
/// subscriptions needs a token with "Service Hooks (Read & write)" and the
/// "View subscriptions" + "Edit subscriptions" permissions on the project;
/// removing them (rollback, updates, turning push off) needs "Delete
/// subscriptions". Edit alone still answers 403 (found on a device). The scope is what
/// `checkPushScopes` probes (listing answers 401 / 403 without it); once it
/// passed, a 401 / 403 on creating a subscription is the project permission:
/// `AzureServiceHookError.missingServiceHookPermissions`.
extension AzureDevOpsCodeHostProvider: CodeHostWebhookManaging {

    /// The Basic auth user name the subscriptions carry (the relay ignores
    /// it; the password is the secret).
    static let webhookUserName = "stackconnect"

    /// Adding an event creates a subscription, which needs the secret.
    var canAddEventsWithoutSecret: Bool { false }

    /// Every subscription delivering to an HTTP URL, grouped by URL.
    func webhooks(in repository: CodeRepository) async throws -> [CodeHostWebhook] {
        let subscriptions = try await serviceHookSubscriptions()
        var order: [String] = []
        var byURL: [String: [AzureServiceHookSubscription]] = [:]
        for subscription in subscriptions {
            guard let url = subscription.consumerInputs?["url"], !url.isEmpty else { continue }
            if byURL[url] == nil { order.append(url) }
            byURL[url, default: []].append(subscription)
        }
        return order.map { url in Self.webhook(url: url, subscriptions: byURL[url] ?? []) }
    }

    /// One subscription per event of `config`. A failure removes the ones
    /// created before it (no half webhook is left behind).
    func createWebhook(in repository: CodeRepository, config: CodeHostWebhookConfig) async throws -> CodeHostWebhook {
        let target = try await hookTarget(of: repository)
        let auth = try await basicAuthInputs()
        var created: [AzureServiceHookSubscription] = []
        do {
            for event in AzureServiceHookEvent.ordered(config.events) {
                created.append(try await createSubscription(event, target: target, config: config, auth: auth))
            }
        } catch {
            await deleteQuietly(created.compactMap(\.id))
            throw error
        }
        Log.print.info("[CodeHosts] Azure DevOps service hooks created (\(created.count) events)")
        return Self.webhook(url: config.url, subscriptions: created)
    }

    /// Brings the subscriptions delivering to `config.url` in line with
    /// `config.events`: the missing ones are created, the others (and
    /// duplicates) deleted. Those kept already carry the secret: the relay
    /// gives the same one for the same hook URL.
    func updateWebhook(id: String, in repository: CodeRepository, config: CodeHostWebhookConfig) async throws {
        let current = try await serviceHookSubscriptions().filter { $0.consumerInputs?["url"] == config.url }
        let wanted = Set(AzureServiceHookEvent.ordered(config.events).map(\.eventType))
        var kept: Set<String> = []
        var stale: [String] = []
        for subscription in current {
            guard let subscriptionId = subscription.id else { continue }
            if let eventType = subscription.eventType, wanted.contains(eventType), !kept.contains(eventType) {
                kept.insert(eventType)
            } else {
                stale.append(subscriptionId)
            }
        }
        let missing = AzureServiceHookEvent.ordered(config.events).filter { !kept.contains($0.eventType) }
        if !missing.isEmpty {
            let target = try await hookTarget(of: repository)
            let auth = try await basicAuthInputs()
            for event in missing {
                _ = try await createSubscription(event, target: target, config: config, auth: auth)
            }
        }
        try await deleteSubscriptions(stale)
        Log.print.info("[CodeHosts] Azure DevOps service hooks reconciled (\(missing.count) added, \(stale.count) removed)")
    }

    /// Deletes the subscriptions of webhook `id` whose event isn't in
    /// `events`. Adding one needs the secret: `CodeHostError.actionRejected`
    /// (the registrar reconciles through `updateWebhook` instead, see
    /// `canAddEventsWithoutSecret`).
    func updateWebhookEvents(id: String, in repository: CodeRepository, events: [String]) async throws {
        let ids = Set(Self.subscriptionIds(in: id))
        let current = try await serviceHookSubscriptions().filter { $0.id.map(ids.contains) ?? false }
        let wanted = Set(events)
        try await deleteSubscriptions(current.compactMap { subscription in
            guard let subscriptionId = subscription.id, let eventType = subscription.eventType, !wanted.contains(eventType) else { return nil }
            return subscriptionId
        })
        let present = Set(current.compactMap(\.eventType))
        if !wanted.subtracting(present).isEmpty {
            throw CodeHostError.actionRejected
        }
    }

    /// Every subscription of webhook `id`; one already gone counts as
    /// deleted. A refused one (401 / 403: no "Delete subscriptions") doesn't
    /// stop the others: `AzureServiceHookError.deleteRefused` once they ran.
    func deleteWebhook(id: String, in repository: CodeRepository) async throws {
        try await deleteSubscriptions(Self.subscriptionIds(in: id))
    }

    // MARK: - Subscriptions

    /// `GET /_apis/hooks/subscriptions?consumerId=webHooks&consumerActionId=httpRequest`.
    func serviceHookSubscriptions() async throws -> [AzureServiceHookSubscription] {
        let listURL = try url("/_apis/hooks/subscriptions", query: [
            ("consumerId", AzureServiceHookEvent.consumerId),
            ("consumerActionId", AzureServiceHookEvent.consumerActionId),
            ("api-version", Self.apiVersion)
        ])
        let (data, response) = try await client.get(listURL)
        try Self.requireJSON(data, response: response)
        return try CodeHostHTTPClient.decode(AzureList<AzureServiceHookSubscription>.self, from: data).value
    }

    func createSubscription(_ event: AzureServiceHookEvent, target: AzureHookTarget, config: CodeHostWebhookConfig,
                                    auth: AzureBasicAuthInputs) async throws -> AzureServiceHookSubscription {
        let body = AzureServiceHookSubscriptionBody(event: event, target: target, url: config.url, secret: config.secret, auth: auth)
        let createURL = try url("/_apis/hooks/subscriptions", query: [("api-version", Self.apiVersion)])
        do {
            return try await client.write(.post, createURL, body: body, as: AzureServiceHookSubscription.self)
        } catch CodeHostError.invalidToken, CodeHostError.missingScope {
            // The token read the subscriptions just before (scope probe,
            // `webhooks(in:)`): the refusal is the user's project
            // permission, not the token's scope. The error body isn't read
            // (the shared client drops it): the failing call tells them apart.
            Log.print.notice("[CodeHosts] Azure DevOps refused the subscription: View/Edit/Delete subscriptions permissions missing")
            throw AzureServiceHookError.missingServiceHookPermissions
        }
    }

    /// One already gone counts as deleted; 401 / 403 (the user lacks the
    /// project's "Delete subscriptions", Edit alone answers 403) is
    /// `AzureServiceHookError.deleteRefused`.
    private func deleteSubscription(id subscriptionId: String) async throws {
        let deleteURL = try url("/_apis/hooks/subscriptions/\(CodeHostHTTPClient.segment(subscriptionId))",
                                query: [("api-version", Self.apiVersion)])
        do {
            _ = try await client.write(.delete, deleteURL)
        } catch CodeHostError.notFound {
            return
        } catch CodeHostError.invalidToken, CodeHostError.missingScope {
            throw AzureServiceHookError.deleteRefused
        }
    }

    /// Each of `subscriptionIds`. Refused ones don't stop the others: once
    /// every delete ran, `deleteRefused` when any was refused. Any other
    /// failure stops at once.
    func deleteSubscriptions(_ subscriptionIds: [String]) async throws {
        var refused = 0
        for subscriptionId in subscriptionIds {
            do {
                try await deleteSubscription(id: subscriptionId)
            } catch AzureServiceHookError.deleteRefused {
                refused += 1
            }
        }
        if refused > 0 {
            Log.print.notice("[CodeHosts] Azure DevOps refused to delete \(refused) service hook subscriptions: Delete subscriptions permission missing")
            throw AzureServiceHookError.deleteRefused
        }
    }

    func deleteQuietly(_ subscriptionIds: [String]) async {
        for subscriptionId in subscriptionIds {
            try? await deleteSubscription(id: subscriptionId)
        }
    }

    static func subscriptionIds(in webhookId: String) -> [String] {
        webhookId.split(separator: ",").map(String.init).filter { !$0.isEmpty }
    }

    static func webhook(url: String, subscriptions: [AzureServiceHookSubscription]) -> CodeHostWebhook {
        let events = Array(Set(subscriptions.compactMap(\.eventType)))
        let ordered = PushWebhookEvents.AzureDevOps.all.filter(events.contains) + events.filter { !PushWebhookEvents.AzureDevOps.all.contains($0) }.sorted()
        // Azure puts a failing subscription "on probation" (still
        // delivering), then disables it.
        let isActive = subscriptions.allSatisfy { ["enabled", "onprobation"].contains(($0.status ?? "enabled").lowercased()) }
        return CodeHostWebhook(id: subscriptions.compactMap(\.id).joined(separator: ","), url: url, events: ordered, isActive: isActive)
    }

    // MARK: - Basic auth input names

    /// The Web Hooks consumer's Basic auth input ids, as the organization
    /// reports them (`GET _apis/hooks/consumers/webHooks/actions/httpRequest`
    /// → `inputDescriptors`): the contract assumes `basicAuthUsername` /
    /// `basicAuthPassword`, Microsoft's consumer table names
    /// `basicAuthCredentials`. A probe that fails for another reason than the
    /// token keeps the contract's names.
    func basicAuthInputs() async throws -> AzureBasicAuthInputs {
        let actionURL = try url("/_apis/hooks/consumers/\(AzureServiceHookEvent.consumerId)/actions/\(AzureServiceHookEvent.consumerActionId)",
                                query: [("api-version", Self.apiVersion)])
        do {
            let (data, response) = try await client.get(actionURL)
            try Self.requireJSON(data, response: response)
            let action = try CodeHostHTTPClient.decode(AzureConsumerAction.self, from: data)
            return AzureBasicAuthInputs.from(inputIds: (action.inputDescriptors ?? []).compactMap(\.id))
        } catch CodeHostError.invalidToken {
            throw CodeHostError.invalidToken
        } catch CodeHostError.missingScope {
            throw CodeHostError.missingScope
        } catch {
            Log.print.notice("[CodeHosts] Azure DevOps consumer inputs not read: contract names used")
            return .contract
        }
    }

    // MARK: - Repository and project

    /// The repository's GUID and its project's GUID
    /// (`GET {project}/_apis/git/repositories/{repository}`), with its
    /// default branch.
    func hookTarget(of repository: CodeRepository) async throws -> AzureHookTarget {
        let reference = repository.externalId.isEmpty ? repository.name : repository.externalId
        let repositoryURL = try url(projectPath(repository) + "/_apis/git/repositories/\(CodeHostHTTPClient.segment(reference))",
                                    query: [("api-version", Self.apiVersion)])
        let (data, response) = try await client.get(repositoryURL)
        try Self.requireJSON(data, response: response)
        let found = try CodeHostHTTPClient.decode(AzureRepository.self, from: data)
        guard let projectId = found.project?.id, !projectId.isEmpty else { throw CodeHostError.invalidResponse }
        return AzureHookTarget(projectId: projectId, repositoryId: found.id,
                               defaultBranch: found.defaultBranch?.removingPrefix("refs/heads/"))
    }
}

// MARK: - Relay hook details

extension AzureDevOpsCodeHostProvider: CodeHostPushHookDescribing {

    /// Where Azure DevOps keeps the token owner's profile (its email), when
    /// `connectionData` names none.
    static let profileURL = URL(string: "https://app.vssps.visualstudio.com/_apis/profile/profiles/me")!

    func pushHookDetails(for repository: CodeRepository) async throws -> CodeHostPushHookDetails {
        let target = try await hookTarget(of: repository)
        let identity = await authenticatedIdentity()
        return CodeHostPushHookDetails(
            externalRepositoryId: target.repositoryId,
            externalProjectId: target.projectId,
            defaultBranch: target.defaultBranch,
            actorIds: identity.id.map { [$0.lowercased()] } ?? [],
            actorLogins: identity.uniqueName.map { [$0.lowercased()] } ?? []
        )
    }

    /// The token owner's identity GUID and unique name (email):
    /// `_apis/connectionData` (`authenticatedUser.id`, its `Account`
    /// property), else the profile's email address. Best effort: what can't
    /// be read is `nil`.
    func authenticatedIdentity() async -> (id: String?, uniqueName: String?) {
        var id: String?
        var uniqueName: String?
        if let connectionURL = try? url("/_apis/connectionData"),
           let (connection, _) = try? await client.get(AzureConnectionIdentity.self, from: connectionURL) {
            id = connection.authenticatedUser?.id.flatMap { $0.isEmpty ? nil : $0 }
            uniqueName = connection.authenticatedUser?.uniqueName
        }
        if uniqueName == nil,
           let profileURL = CodeHostHTTPClient.url(Self.profileURL, path: "", query: [("api-version", Self.apiVersion)]),
           let (profile, _) = try? await client.get(AzureProfile.self, from: profileURL) {
            uniqueName = profile.emailAddress.flatMap { $0.contains("@") ? $0 : nil }
        }
        return (id, uniqueName)
    }
}

// MARK: - Push scopes

extension AzureDevOpsCodeHostProvider: CodeHostPushScopeChecking {

    /// Lists the organization's Web Hooks subscriptions: a token without
    /// "Service Hooks (Read & write)" gets 401 / 403 (or the sign-in page).
    /// Approval rights ("Build (Read & execute)") show at approve time.
    func checkPushScopes() async throws -> CodeHostPushScopeCheck {
        do {
            _ = try await serviceHookSubscriptions()
            return .granted
        } catch CodeHostError.invalidToken, CodeHostError.missingScope {
            Log.print.notice("[CodeHosts] Azure DevOps token can't manage service hooks")
            return .missing
        }
    }
}

// MARK: - Errors

/// Why Azure DevOps refused a service hook subscription the token could
/// otherwise manage.
enum AzureServiceHookError: Error, Equatable, Sendable {
    /// 401 / 403 on `POST /_apis/hooks/subscriptions` after the subscriptions
    /// were listed: the user lacks the project's Service Hooks security
    /// permissions (namespace `cb594ebe-87dd-4fc9-ac2c-6a10a4c92046`):
    /// "View subscriptions" (bit 1) and "Edit subscriptions" (bit 2) to
    /// create, "Delete subscriptions" (bit 4) to remove. Edit alone still
    /// answers 403.
    case missingServiceHookPermissions
    /// 401 / 403 on `DELETE /_apis/hooks/subscriptions/{id}`: the user lacks
    /// "Delete subscriptions" (bit 4). The subscriptions stay on Azure
    /// DevOps until a project admin deletes them.
    case deleteRefused
}

// MARK: - Wire types

/// The repository a hook is for: the ids the subscriptions filter on.
struct AzureHookTarget: Equatable, Sendable {
    let projectId: String
    let repositoryId: String
    let defaultBranch: String?
}

/// One event type the app subscribes to, with its publisher (plan
/// `push-subscription.md`, "Phase 3 contract: Azure DevOps", subscriptions
/// table).
struct AzureServiceHookEvent: Equatable, Sendable {
    static let consumerId = "webHooks"
    static let consumerActionId = "httpRequest"

    let eventType: String
    let publisherId: String
    let resourceVersion: String
    /// Git events also filter on the repository (`publisherInputs.repository`);
    /// pipeline events can't (the relay filters them).
    let filtersByRepository: Bool

    /// Every event of `PushWebhookEvents.AzureDevOps.all`.
    static let catalog: [AzureServiceHookEvent] = [
        AzureServiceHookEvent(eventType: "ms.vss-pipelines.run-state-changed-event", publisherId: "pipelines", resourceVersion: "5.1-preview.1", filtersByRepository: false),
        AzureServiceHookEvent(eventType: "ms.vss-pipelines.stage-state-changed-event", publisherId: "pipelines", resourceVersion: "5.1-preview.1", filtersByRepository: false),
        AzureServiceHookEvent(eventType: "ms.vss-pipelines.job-state-changed-event", publisherId: "pipelines", resourceVersion: "5.1-preview.1", filtersByRepository: false),
        AzureServiceHookEvent(eventType: "build.complete", publisherId: "tfs", resourceVersion: "2.0", filtersByRepository: false),
        AzureServiceHookEvent(eventType: "ms.vss-pipelinechecks-events.approval-pending", publisherId: "pipelines", resourceVersion: "5.1-preview.1", filtersByRepository: false),
        AzureServiceHookEvent(eventType: "ms.vss-pipelinechecks-events.approval-completed", publisherId: "pipelines", resourceVersion: "5.1-preview.1", filtersByRepository: false),
        AzureServiceHookEvent(eventType: "git.pullrequest.created", publisherId: "tfs", resourceVersion: "1.0", filtersByRepository: true),
        AzureServiceHookEvent(eventType: "git.pullrequest.updated", publisherId: "tfs", resourceVersion: "1.0", filtersByRepository: true),
        AzureServiceHookEvent(eventType: "git.pullrequest.merged", publisherId: "tfs", resourceVersion: "1.0", filtersByRepository: true),
        AzureServiceHookEvent(eventType: "ms.vss-code.git-pullrequest-comment-event", publisherId: "tfs", resourceVersion: "2.0", filtersByRepository: true),
        AzureServiceHookEvent(eventType: "git.push", publisherId: "tfs", resourceVersion: "1.0", filtersByRepository: true)
    ]

    /// The known events among `eventTypes`, in the catalog's order, once
    /// each.
    static func ordered(_ eventTypes: [String]) -> [AzureServiceHookEvent] {
        let wanted = Set(eventTypes)
        return catalog.filter { wanted.contains($0.eventType) }
    }
}

/// The input ids the Web Hooks consumer takes for HTTP Basic auth.
enum AzureBasicAuthInputs: Equatable, Sendable {
    /// Two inputs: the user name and the password.
    case separate(username: String, password: String)
    /// One input holding `user:password`.
    case combined(String)

    /// The contract's (`basicAuthUsername` / `basicAuthPassword`).
    static let contract = AzureBasicAuthInputs.separate(username: "basicAuthUsername", password: "basicAuthPassword")

    /// From the consumer action's `inputDescriptors` ids: the contract's
    /// pair; else `basicAuthCredentials`; else any user name / password
    /// pair; else the contract's.
    static func from(inputIds: [String]) -> AzureBasicAuthInputs {
        let ids = Set(inputIds)
        if ids.contains("basicAuthUsername") && ids.contains("basicAuthPassword") {
            return .contract
        }
        if ids.contains("basicAuthCredentials") {
            return .combined("basicAuthCredentials")
        }
        let password = inputIds.first { $0.lowercased().contains("password") }
        let username = inputIds.first { $0.lowercased().contains("username") }
        if let password, let username {
            return .separate(username: username, password: password)
        }
        return .contract
    }

    /// The consumer inputs carrying `username` and `password`.
    func inputs(username: String, password: String) -> [String: String] {
        switch self {
        case let .separate(usernameId, passwordId):
            return [usernameId: username, passwordId: password]
        case .combined(let id):
            return [id: "\(username):\(password)"]
        }
    }
}

/// `POST /_apis/hooks/subscriptions`.
struct AzureServiceHookSubscriptionBody: Encodable {
    let publisherId: String
    let eventType: String
    let resourceVersion: String
    let consumerId = AzureServiceHookEvent.consumerId
    let consumerActionId = AzureServiceHookEvent.consumerActionId
    let publisherInputs: [String: String]
    let consumerInputs: [String: String]

    init(event: AzureServiceHookEvent, target: AzureHookTarget, url: String, secret: String, auth: AzureBasicAuthInputs) {
        publisherId = event.publisherId
        eventType = event.eventType
        resourceVersion = event.resourceVersion
        var publisherInputs = ["projectId": target.projectId]
        if event.filtersByRepository {
            publisherInputs["repository"] = target.repositoryId
        }
        self.publisherInputs = publisherInputs
        var consumerInputs = [
            "url": url,
            "resourceDetailsToSend": "all",
            "messagesToSend": "none",
            "detailedMessagesToSend": "none"
        ]
        consumerInputs.merge(auth.inputs(username: AzureDevOpsCodeHostProvider.webhookUserName, password: secret)) { _, new in new }
        self.consumerInputs = consumerInputs
    }

    enum CodingKeys: String, CodingKey {
        case publisherId, eventType, resourceVersion, consumerId, consumerActionId, publisherInputs, consumerInputs
    }
}

/// A service hook subscription, as far as the app reads it. Confidential
/// inputs (the password) come back masked.
struct AzureServiceHookSubscription: Decodable, Equatable {
    let id: String?
    let eventType: String?
    let status: String?
    let consumerInputs: [String: String]?
    /// `publisherInputs.projectId`: the project GUID the subscription
    /// filters on.
    let projectId: String?
    /// `createdBy.id`: the identity GUID of the user who created it.
    let createdById: String?

    enum CodingKeys: String, CodingKey {
        case id, eventType, status, consumerInputs, publisherInputs, createdBy
    }

    private struct Creator: Decodable {
        let id: String?
    }

    init(id: String?, eventType: String?, status: String?, consumerInputs: [String: String]?,
         projectId: String? = nil, createdById: String? = nil) {
        self.id = id
        self.eventType = eventType
        self.status = status
        self.consumerInputs = consumerInputs
        self.projectId = projectId
        self.createdById = createdById
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id)
        eventType = try container.decodeIfPresent(String.self, forKey: .eventType)
        status = try? container.decodeIfPresent(String.self, forKey: .status)
        // Inputs are strings; anything else is dropped.
        let raw = (try? container.decodeIfPresent([String: AzureLooseString].self, forKey: .consumerInputs)) ?? nil
        consumerInputs = raw?.compactMapValues(\.value)
        let publisher = (try? container.decodeIfPresent([String: AzureLooseString].self, forKey: .publisherInputs)) ?? nil
        projectId = publisher?["projectId"]?.value
        createdById = ((try? container.decodeIfPresent(Creator.self, forKey: .createdBy)) ?? nil)?.id
    }
}

/// A JSON value kept when it is a string.
struct AzureLooseString: Decodable, Equatable {
    let value: String?

    init(from decoder: Decoder) throws {
        value = try? decoder.singleValueContainer().decode(String.self)
    }
}

/// `GET _apis/hooks/consumers/{consumer}/actions/{action}`.
struct AzureConsumerAction: Decodable {
    struct InputDescriptor: Decodable {
        let id: String?
    }

    let inputDescriptors: [InputDescriptor]?
}

/// `_apis/connectionData`: the token owner's id and unique name (the
/// `Account` property).
struct AzureConnectionIdentity: Decodable {
    struct User: Decodable {
        struct Properties: Decodable {
            struct Value: Decodable {
                let value: String?

                enum CodingKeys: String, CodingKey {
                    case value = "$value"
                }
            }

            let account: Value?

            enum CodingKeys: String, CodingKey {
                case account = "Account"
            }
        }

        let id: String?
        let properties: Properties?

        enum CodingKeys: String, CodingKey {
            case id, properties
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try? container.decodeIfPresent(String.self, forKey: .id)
            // Other properties have other shapes: only `Account` is read,
            // and an unreadable one is left out.
            properties = (try? container.decodeIfPresent(Properties.self, forKey: .properties)) ?? nil
        }

        var uniqueName: String? {
            guard let value = properties?.account?.value?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }
            return value
        }
    }

    let authenticatedUser: User?
}

/// `_apis/profile/profiles/me`.
struct AzureProfile: Decodable {
    let emailAddress: String?
}
