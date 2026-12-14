import Foundation

// MARK: - Errors

/// Why a repository's webhook could not be created or removed. Each case
/// reads as a localized message on its repository's row in Settings › Push.
enum CIWebhookError: Error, Equatable, Sendable {
    /// The relay doesn't take this host.
    case hostNotSupported(CodeHostKind)
    /// The account's token is gone from the Keychain.
    case missingCredentials
    /// 403 / 404 on the hooks endpoints: the token lacks the webhook
    /// permission, or the user isn't an admin of the repository.
    case missingPermission(CodeHostKind)
    /// The token has the scope (the scope probe passed), but the host refused
    /// the webhook for the user's own permission in the project (Azure
    /// DevOps: "View subscriptions", "Edit subscriptions" and "Delete
    /// subscriptions": creating needs View + Edit, the rollback and turning
    /// push off need Delete; Edit alone still answers 403). A new token
    /// doesn't help: an admin does.
    case missingProjectPermission(CodeHostKind)
    /// 401: the token was refused.
    case invalidToken(CodeHostKind)
    /// The host refused the webhook itself (422).
    case rejected(CodeHostKind)
    /// A code host failure worth a retry (5xx, rate limit, network).
    case codeHost(CodeHostError, CodeHostKind)
    /// The relay failed.
    case relay(PushRelayError)

    var isRetryable: Bool {
        switch self {
        case .codeHost: return true
        case .relay(let error): return error.isRetryable
        case .hostNotSupported, .missingCredentials, .missingPermission, .missingProjectPermission, .invalidToken, .rejected:
            return false
        }
    }

    /// For analytics (`error_category`) and logs.
    var analyticsCategory: AnalyticsErrorCategory {
        switch self {
        case .hostNotSupported, .rejected:      return .unknown
        case .missingCredentials, .invalidToken: return .invalidCredentials
        case .missingPermission, .missingProjectPermission: return .forbidden
        case .codeHost(let error, _):           return error.analyticsFailure.category
        case .relay(let error):
            switch error {
            case .offline, .network:            return .network
            case .unauthorized, .notRegistered: return .invalidCredentials
            default:                            return .server
            }
        }
    }

    var message: String {
        switch self {
        case .hostNotSupported(let host):
            return String(localized: "Live CI runs for \(host.displayName) are coming soon.",
                          comment: "Settings › Push: a repository of a host the push service doesn't support yet. The placeholder is GitLab or Azure DevOps.")
        case .missingCredentials:
            return String(localized: "This account's token is missing. Connect the account again, then try again.",
                          comment: "Settings › Push: the code host account's token is gone from the Keychain.")
        case .missingPermission(let host):
            switch host {
            case .github:
                return String(localized: "GitHub didn't allow a webhook here. You need to be an admin of this repository, and your token needs the admin:repo_hook scope (classic token) or the Webhooks: Read and write permission (fine-grained token).",
                              comment: "Settings › Push: GitHub answered 403/404 when creating the repository webhook. admin:repo_hook and 'Webhooks: Read and write' are GitHub names: keep them as is.")
            case .azureDevOps:
                return String(localized: "Azure DevOps didn't allow service hooks here. Your token needs the Service Hooks (Read & write) scope, and you need the View subscriptions, Edit subscriptions and Delete subscriptions permissions in this project.",
                              comment: "Settings › Push: Azure DevOps refused to create the service hook subscriptions (permission). Creating needs View and Edit subscriptions, removing needs Delete subscriptions. 'Service Hooks (Read & write)', 'View subscriptions', 'Edit subscriptions' and 'Delete subscriptions' are Azure DevOps names: keep them as is.")
            case .gitlab:
                return String(localized: "\(host.displayName) didn't allow a webhook here. Check that your token can manage webhooks and that you can administer this repository.",
                              comment: "Settings › Push: the host refused to create the webhook (permission). The placeholder is GitLab or Azure DevOps.")
            }
        case .missingProjectPermission(let host):
            switch host {
            case .azureDevOps:
                return String(localized: "Your token is fine, but you can't create service hooks in this project. A project admin can grant you View subscriptions, Edit subscriptions and Delete subscriptions in Project Settings › Service hooks › Security, or make you a Project Administrator.",
                              comment: "Settings › Push: Azure DevOps refused to create the service hook subscriptions although the token has the scope: the user lacks the project permissions (View, Edit and Delete subscriptions). 'View subscriptions', 'Edit subscriptions', 'Delete subscriptions', 'Project Settings', 'Service hooks', 'Security' and 'Project Administrator' are Azure DevOps names: keep them as is.")
            case .github, .gitlab:
                return CIWebhookError.missingPermission(host).message
            }
        case .invalidToken(let host):
            return CodeHostError.invalidToken.message(host: host)
        case .rejected(let host):
            return String(localized: "\(host.displayName) refused the webhook. Try again later.",
                          comment: "Settings › Push: the host refused the webhook (422). The placeholder is GitHub, GitLab or Azure DevOps.")
        case .codeHost(let error, let host):
            return error.message(host: host)
        case .relay(let error):
            switch error {
            case .offline:
                return CodeHostError.offline.message(host: .github)
            case .unauthorized, .notRegistered:
                return String(localized: "This device is no longer set up for live CI runs. Turn the repository off and on again.",
                              comment: "Settings › Push: the push service no longer knows this device.")
            case .notConfigured:
                return PushRelayError.notConfiguredMessage
            case .notSupported:
                return String(localized: "Live CI runs aren't available for this repository yet.",
                              comment: "Settings › Push: the push service doesn't support this repository's host yet.")
            default:
                return String(localized: "StackConnect's push service didn't answer. Try again in a moment.",
                              comment: "Settings › Push: the push service failed (server error, rate limit, network).")
            }
        }
    }

    /// The permission to ask a manager or admin for ("Ask an Admin" on the
    /// repository's row): the webhook role / service hook permission when
    /// the host refused it; `nil` for every other failure.
    var permissionKind: CodeHostPermissionKind? {
        switch self {
        case .missingPermission, .missingProjectPermission:
            return .manageWebhooks
        case .hostNotSupported, .missingCredentials, .invalidToken, .rejected, .codeHost, .relay:
            return nil
        }
    }

    /// The request "Ask an Admin" shares for `repository`; `nil` when this
    /// failure isn't about a permission.
    func permissionRequest(for repository: CodeRepository) -> CodeHostPermissionRequest? {
        permissionKind.map { CodeHostPermissionRequest(kind: $0, repository: repository) }
    }

    static func from(_ error: Error, host: CodeHostKind) -> CIWebhookError {
        if let error = error as? CIWebhookError { return error }
        if let error = error as? PushRelayError {
            return error == .notSupported ? .hostNotSupported(host) : .relay(error)
        }
        if error is AzureServiceHookError {
            return .missingProjectPermission(host)
        }
        switch CodeHostError.from(error) {
        case .invalidToken:
            return .invalidToken(host)
        case .missingScope, .notFound, .organizationNotFound, .instanceNotFound:
            return .missingPermission(host)
        case .actionRejected:
            return .rejected(host)
        case let other:
            return .codeHost(other, host)
        }
    }
}

// MARK: - Registrar

/// Creates and removes the webhook that feeds the relay in one repository
/// (plan `push-subscription.md` §2.1, Phase 2 T3), with the user's own
/// token: it never leaves the device.
@MainActor
protocol CIWebhookRegistering: AnyObject {
    /// The relay's hook (created, or found again), then the host's webhook
    /// (updated when one already delivers to that URL, else created) with
    /// `events` (`PushWebhookEvents.events(for:)`).
    func register(repository: CodeRepository, account: AccountModel, scope: CIPushScope, events: [String]) async throws -> CIPushSubscription
    /// The host's webhook (found by URL; skipped without `account` or its
    /// token), then the relay's hook. Already gone counts as removed.
    func unregister(_ subscription: CIPushSubscription, account: AccountModel?) async throws
    /// Sets the events of the repository's webhook (found by URL) to
    /// `events` (the alert categories on changed, or Phase 3 added events):
    /// `true` when it was patched. A webhook already up to date
    /// (`PushWebhookEvents.isUpToDate`), or gone, is left alone.
    @discardableResult
    func updateEvents(of subscription: CIPushSubscription, account: AccountModel, events: [String]) async throws -> Bool

    // MARK: Account deletion (`CIPushSubscriptionManaging.removeAll(of:repositories:)`)

    /// The relay's CI hooks of this device's owner (`GET /v1/hooks`):
    /// empty when the device never registered (it has none then).
    func relayHooks() async throws -> [PushRelayHookSummary]
    /// The relay's hook `id` alone. Already gone counts as removed.
    func deleteRelayHook(id: String) async throws
    /// The host's webhook delivering to `url` in `repository`, with
    /// `account`'s token. No token, or no such webhook, counts as removed.
    func removeHostWebhook(url: String, in repository: CodeRepository, account: AccountModel) async throws
}

/// GitHub, GitLab and Azure DevOps (plan `push-subscription.md`, "Phase 3
/// contract", "Phase 3 contract: GitLab" and "Phase 3 contract: Azure
/// DevOps"). The events it is given are the host's own
/// (`PushWebhookEvents.events(for:host:)`): GitHub event names, GitLab
/// project hook flags, or Azure DevOps service hook event types (one
/// subscription each).
@MainActor
final class CodeHostCIWebhookRegistrar: CIWebhookRegistering {

    /// The hosts whose repositories can be turned on in Settings › Push.
    static let supportedHosts: Set<CodeHostKind> = [.github, .gitlab, .azureDevOps]

    private let relay: any PushRelayClienting
    private let providers: (any CodeHostProviderMaking)?
    private let keychain: KeyStorable
    private let storage: PersistentStorable
    private let now: () -> Date

    init(
        relay: (any PushRelayClienting)? = nil,
        providers: (any CodeHostProviderMaking)? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        storage: PersistentStorable? = nil,
        now: @escaping () -> Date = { Date() }
    ) {
        self.relay = relay ?? BackendEnvironment.pushRelay
        self.providers = providers
        self.keychain = keychain
        self.storage = storage ?? SwiftDataStorable.shared
        self.now = now
    }

    private var factory: any CodeHostProviderMaking {
        providers ?? BackendEnvironment.codeHostProviders
    }

    func register(repository: CodeRepository, account: AccountModel, scope: CIPushScope, events: [String]) async throws -> CIPushSubscription {
        let host = repository.host
        guard Self.supportedHosts.contains(host) else { throw CIWebhookError.hostNotSupported(host) }
        guard let manager = factory.makeWebhookManager(for: account, keychain: keychain) else {
            throw CIWebhookError.missingCredentials
        }
        do {
            let request = try await hookRequest(repository: repository, account: account, scope: scope)
            try await relay.ensureRegistered(pushToStartToken: nil)
            let hook = try await relay.createHook(request)
            do {
                try await reconcile(hook, in: repository, events: events, manager: manager)
            } catch {
                // A hook created just now has no webhook behind it: it goes.
                if hook.isNew {
                    try? await relay.deleteHook(id: hook.hookId)
                }
                throw error
            }
            Log.print.info("[PushRelay] Webhook ready on \(host.rawValue, privacy: .public) (scope \(scope.rawValue, privacy: .public))")
            return CIPushSubscription(accountId: account.id, host: host, repositoryId: repository.id,
                                      repositoryName: repository.fullPath, scope: scope, hookId: hook.hookId,
                                      hookURL: hook.url, enabledAt: now(),
                                      externalId: request.externalRepositoryId,
                                      externalProjectId: request.externalProjectId)
        } catch {
            let mapped = CIWebhookError.from(error, host: host)
            Log.print.error("[PushRelay] Webhook not created: \(mapped.analyticsCategory.rawValue, privacy: .public)")
            throw mapped
        }
    }

    func unregister(_ subscription: CIPushSubscription, account: AccountModel?) async throws {
        let host = subscription.host
        if let account {
            do {
                try await removeHostWebhook(url: subscription.hookURL, in: Self.repository(of: subscription), account: account)
            } catch let mapped as CIWebhookError {
                // Turning a repository off: retry a host that didn't answer
                // (the relay hook stays until then). A webhook the token can
                // no longer see stays on the host, delivering to a hook the
                // relay forgets below (refused there). Account deletion
                // doesn't wait for the host (`removeAll(of:repositories:)`).
                if mapped.isRetryable { throw mapped }
                Log.print.notice("[PushRelay] Webhook left on the host: \(mapped.analyticsCategory.rawValue, privacy: .public)")
            }
        }
        try await deleteRelayHook(id: subscription.hookId, host: host)
        Log.print.info("[PushRelay] Webhook removed on \(host.rawValue, privacy: .public)")
    }

    func relayHooks() async throws -> [PushRelayHookSummary] {
        guard relay.isRegistered else { return [] }
        do {
            return try await relay.hooks()
        } catch {
            throw CIWebhookError.from(error, host: .github)
        }
    }

    func deleteRelayHook(id: String) async throws {
        try await deleteRelayHook(id: id, host: .github)
    }

    func removeHostWebhook(url: String, in repository: CodeRepository, account: AccountModel) async throws {
        let host = repository.host
        guard Self.supportedHosts.contains(host), let manager = factory.makeWebhookManager(for: account, keychain: keychain) else { return }
        do {
            // Azure DevOps lists the organization's service hooks: every
            // subscription delivering to `url` goes, whatever repository.
            let hooks = try await manager.webhooks(in: repository)
            for hook in hooks where hook.url == url {
                try await manager.deleteWebhook(id: hook.id, in: repository)
            }
        } catch {
            throw CIWebhookError.from(error, host: host)
        }
    }

    @discardableResult
    func updateEvents(of subscription: CIPushSubscription, account: AccountModel, events: [String]) async throws -> Bool {
        let host = subscription.host
        guard Self.supportedHosts.contains(host) else { return false }
        guard let manager = factory.makeWebhookManager(for: account, keychain: keychain) else {
            throw CIWebhookError.missingCredentials
        }
        let repository = Self.repository(of: subscription)
        do {
            let hooks = try await manager.webhooks(in: repository)
            guard let match = hooks.first(where: { $0.url == subscription.hookURL }), !PushWebhookEvents.isUpToDate(match.events, wanted: events) else {
                return false
            }
            if !manager.canAddEventsWithoutSecret && !Set(events).isSubset(of: Set(match.events)) {
                // Azure DevOps: a new event is a new subscription, which
                // needs the secret. The relay gives the same hook (id and
                // secret) again, and the subscriptions are reconciled.
                _ = try await register(repository: Self.repository(of: subscription), account: account,
                                       scope: subscription.scope, events: events)
                Log.print.info("[PushRelay] Webhook events updated on \(host.rawValue, privacy: .public) (\(events.count) events)")
                return true
            }
            try await Self.withoutSecurityEventsOnRefusal(events) { events in
                try await manager.updateWebhookEvents(id: match.id, in: repository, events: events)
            }
            Log.print.info("[PushRelay] Webhook events updated on \(host.rawValue, privacy: .public) (\(events.count) events)")
            return true
        } catch {
            let mapped = CIWebhookError.from(error, host: host)
            Log.print.notice("[PushRelay] Webhook events not updated: \(mapped.analyticsCategory.rawValue, privacy: .public)")
            throw mapped
        }
    }

    // MARK: - Private

    /// The relay's hook `id`; already gone (or the device no longer known
    /// there, so are its hooks) counts as removed. `host` maps the error.
    private func deleteRelayHook(id: String, host: CodeHostKind) async throws {
        do {
            try await relay.deleteHook(id: id)
        } catch PushRelayError.notFound, PushRelayError.notRegistered, PushRelayError.unauthorized {
            // Already gone.
        } catch {
            throw CIWebhookError.from(error, host: host)
        }
    }

    /// `config.url` already on the host: updated (events, secret, active);
    /// else created.
    private func reconcile(_ hook: PushRelayHook, in repository: CodeRepository, events: [String],
                           manager: any CodeHostWebhookManaging) async throws {
        let existing = try await manager.webhooks(in: repository)
        let match = existing.first(where: { $0.url == hook.url })
        try await Self.withoutSecurityEventsOnRefusal(events) { events in
            let config = CodeHostWebhookConfig(url: hook.url, secret: hook.secret, events: events)
            if let match {
                try await manager.updateWebhook(id: match.id, in: repository, config: config)
            } else {
                _ = try await manager.createWebhook(in: repository, config: config)
            }
        }
    }

    /// `write` with `events`; when GitHub refuses a list with security
    /// events (422, the repository has no security features for this
    /// token), once more without them. A list without them (every GitLab
    /// list) is not retried.
    private static func withoutSecurityEventsOnRefusal(_ events: [String], _ write: ([String]) async throws -> Void) async throws {
        do {
            try await write(events)
        } catch CodeHostError.actionRejected where PushWebhookEvents.containsSecurity(events) {
            Log.print.notice("[PushRelay] Security events refused: webhook set without them")
            try await write(PushWebhookEvents.withoutSecurity(events))
        }
    }

    /// The relay's hook request for `repository`. GitLab adds the user id
    /// and the project id; Azure DevOps reads from the host the repository
    /// and project GUIDs, the default branch and the user's identity GUID
    /// and unique name (`CodeHostPushHookDescribing`).
    private func hookRequest(repository: CodeRepository, account: AccountModel, scope: CIPushScope) async throws -> PushRelayHookRequest {
        let host = repository.host
        var request: PushRelayHookRequest
        if host == .azureDevOps {
            guard let describer = factory.makePushHookDescriber(for: account, keychain: keychain) else {
                throw CIWebhookError.missingCredentials
            }
            let details = try await describer.pushHookDetails(for: repository)
            request = PushRelayHookRequest(host: host.rawValue, accountId: account.id, repositoryId: repository.id,
                                           repositoryName: repository.fullPath, scope: scope, actorLogins: details.actorLogins,
                                           actorIds: details.actorIds, externalRepositoryId: details.externalRepositoryId)
            request.externalProjectId = details.externalProjectId
            request.defaultBranch = details.defaultBranch
            return request
        }
        let actor = try await actorIdentity(of: account, host: host)
        let externalId = repository.externalId.isEmpty ? nil : repository.externalId
        request = PushRelayHookRequest(
            host: host.rawValue,
            accountId: account.id,
            repositoryId: repository.id,
            repositoryName: repository.fullPath,
            scope: scope,
            actorLogins: actor.logins,
            // GitLab only: the relay matches deliveries on the project id
            // and names merge request authors by user id.
            actorIds: host == .gitlab ? actor.ids.map(String.init) : nil,
            externalRepositoryId: host == .gitlab ? externalId : nil
        )
        return request
    }

    /// Who "mine" is on the relay: the login (lowercased) and, on GitLab,
    /// the numeric user id.
    private struct ActorIdentity {
        let logins: [String]
        let ids: [Int]
    }

    /// Today's stored user, else `GET /user`. GitLab also needs the user id:
    /// a stored user without it (written before it was kept) is read again.
    private func actorIdentity(of account: AccountModel, host: CodeHostKind) async throws -> ActorIdentity {
        let snapshot = (try? await storage.fetch(CodeHostAccountSnapshot.self, id: CodeHostAccountSnapshot.storageId(accountId: account.id))) ?? nil
        if let user = snapshot?.user, let identity = Self.identity(of: user, host: host) {
            return identity
        }
        guard let provider = factory.makeProvider(for: account, keychain: keychain) else {
            throw CIWebhookError.missingCredentials
        }
        let user = try await provider.currentUser()
        return Self.identity(of: user, host: host) ?? ActorIdentity(logins: [user.login.lowercased()], ids: [])
    }

    /// `nil` when `user` lacks what `host` needs (a login; on GitLab, a
    /// numeric id too).
    private static func identity(of user: CodeHostUser, host: CodeHostKind) -> ActorIdentity? {
        guard !user.login.isEmpty else { return nil }
        let logins = [user.login.lowercased()]
        guard host == .gitlab else { return ActorIdentity(logins: logins, ids: []) }
        guard let id = user.id.flatMap(Int.init), id > 0 else { return nil }
        return ActorIdentity(logins: logins, ids: [id])
    }

    /// Enough of the repository for the hooks endpoints: its full path and,
    /// on GitLab, the project id (Azure DevOps: the repository GUID) when
    /// stored (else the path is used).
    static func repository(of subscription: CIPushSubscription) -> CodeRepository {
        CodeRepository(host: subscription.host, externalId: subscription.externalId ?? "", fullPath: subscription.repositoryName,
                       name: subscription.repositoryName.split(separator: "/").last.map(String.init) ?? subscription.repositoryName,
                       visibility: .private)
    }
}
