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
    /// The host refused to delete some of the webhooks the app created
    /// (Azure DevOps: 401 / 403 on a subscription, no "Delete
    /// subscriptions"): they stay on the host until an admin deletes them.
    /// Everything else (the relay hook, the device list) is done. Turning a
    /// repository off, changing its events, releasing its project and the
    /// stale cleanup treat it as done (`isDeleteRefusal`): once its relay
    /// hook is gone, Azure DevOps disables the subscription on its next
    /// delivery (the relay answers 410 Gone).
    case subscriptionsLeftOnHost(CodeHostKind)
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
        case .hostNotSupported, .missingCredentials, .missingPermission, .missingProjectPermission, .invalidToken, .rejected,
             .subscriptionsLeftOnHost:
            return false
        }
    }

    /// The failure left webhooks on the host while the rest of the removal
    /// went on (`subscriptionsLeftOnHost`).
    var leavesSubscriptionsOnHost: Bool {
        if case .subscriptionsLeftOnHost = self { return true }
        return false
    }

    /// Azure DevOps refused to delete some subscriptions (`deleteRefused`,
    /// mapped to `subscriptionsLeftOnHost`), and nothing else failed.
    static func isDeleteRefusal(_ error: Error) -> Bool {
        if let error = error as? AzureServiceHookError { return error == .deleteRefused }
        if case .subscriptionsLeftOnHost? = error as? CIWebhookError { return true }
        return false
    }

    /// For analytics (`error_category`) and logs.
    var analyticsCategory: AnalyticsErrorCategory {
        switch self {
        case .hostNotSupported, .rejected:      return .unknown
        case .missingCredentials, .invalidToken: return .invalidCredentials
        case .missingPermission, .missingProjectPermission, .subscriptionsLeftOnHost:
            return .forbidden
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
        case .subscriptionsLeftOnHost(let host):
            switch host {
            case .azureDevOps:
                return String(localized: "Azure DevOps didn't let you delete some service hook subscriptions, so they remain in this project. A project admin can delete them in Project Settings › Service hooks, or grant you Delete subscriptions.",
                              comment: "Settings › Push: turning an Azure DevOps repository off, the user lacked the permission to delete some service hook subscriptions: they stay on Azure DevOps. 'Project Settings', 'Service hooks' and 'Delete subscriptions' are Azure DevOps names: keep them as is.")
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
            case .attestationFailed:
                return PushRelayError.attestationFailedMessage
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
        case .missingPermission, .missingProjectPermission, .subscriptionsLeftOnHost:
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
        if let error = error as? AzureServiceHookError {
            switch error {
            case .missingServiceHookPermissions: return .missingProjectPermission(host)
            case .deleteRefused:                 return .subscriptionsLeftOnHost(host)
            }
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

    // MARK: Azure DevOps project pipeline subscriptions

    /// The last turned-on repository of Azure DevOps project `projectId` is
    /// off (or its account gone): the project's pipeline subscriptions
    /// (delivering to the relay's project hook, with `account`'s token,
    /// skipped without it) then the relay's project hook. None counts as
    /// removed. Subscriptions Azure refused to delete (no "Delete
    /// subscriptions") count as removed: the relay hook goes, and Azure
    /// disables them on their next delivery. Any other non-retryable
    /// failure: `CIWebhookError.subscriptionsLeftOnHost` once the relay hook
    /// is gone.
    func releaseAzureProject(projectId: String, repository: CodeRepository, account: AccountModel?) async throws
    /// After a re-registration: the relay's subscriptions in Azure DevOps
    /// project `projectId` that deliver to a hook the relay forgot. Those
    /// delivering to a URL of `keeping` (the hooks in use now) stay. Stale:
    /// a project hook URL stored before (`AzureProjectHookStore`), or, for
    /// installs that never stored one, a relay CI URL (`/ci/azure-project/`
    /// or `/ci/azure/` on the relay's host) created by this account's user.
    /// Never another tool's subscription, nor a teammate's. The number
    /// deleted.
    @discardableResult
    func removeStaleAzureSubscriptions(projectId: String, repository: CodeRepository, account: AccountModel,
                                       keeping: Set<String>) async throws -> Int
    /// The URL of the relay's project hook of `projectId` this device last
    /// stored, `nil` without one.
    func azureProjectHookURL(projectId: String) async -> String?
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
    /// The relay's base URL, to recognise its CI URLs on Azure DevOps.
    /// Compared in code only: never logged nor shown.
    private let relayBaseURL: URL?
    private lazy var projectHooks = AzureProjectHookStore(storage: storage)
    /// The relay answered 404 on `/v1/azure-project-hooks` (an older relay):
    /// Azure DevOps pipeline events stay per repository, as before, and the
    /// per-repository pipeline subscriptions are never migrated away.
    private(set) var projectHooksUnsupported = false

    /// How an Azure DevOps repository's subscriptions are laid out.
    private enum AzureLayout: Equatable {
        /// Pipeline events once per project (the relay's project hook), the
        /// repository's own events on its hook. `checkDeletePermission`:
        /// the user turns it on; whether they can delete subscriptions is
        /// read and kept on the subscription (`missingDeletePermission`,
        /// a warning on the row), never a refusal.
        case projectSet(checkDeletePermission: Bool)
        /// Every event on the repository's hook (older relay, or a user who
        /// can't delete subscriptions keeping the legacy layout).
        case perRepository
    }

    init(
        relay: (any PushRelayClienting)? = nil,
        providers: (any CodeHostProviderMaking)? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        storage: PersistentStorable? = nil,
        now: @escaping () -> Date = { Date() },
        relayBaseURL: URL? = PushRelayConfiguration.baseURL
    ) {
        self.relayBaseURL = relayBaseURL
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
        try await register(repository: repository, account: account, scope: scope, events: events,
                           layout: .projectSet(checkDeletePermission: true))
    }

    /// Azure DevOps (`layout`): in a project set, the delete permission
    /// first (when asked: only recorded, the registration goes on the same
    /// way without it), then the relay's repository hook, the project's
    /// pipeline set (relay project hook and its subscriptions), and only then
    /// the repository's own subscriptions, reconciled to its own events: the
    /// per-repository pipeline subscriptions of an older build go once the
    /// project set exists, never before.
    private func register(repository: CodeRepository, account: AccountModel, scope: CIPushScope, events: [String],
                          layout: AzureLayout) async throws -> CIPushSubscription {
        let host = repository.host
        guard Self.supportedHosts.contains(host) else { throw CIWebhookError.hostNotSupported(host) }
        guard let manager = factory.makeWebhookManager(for: account, keychain: keychain) else {
            throw CIWebhookError.missingCredentials
        }
        do {
            let request = try await hookRequest(repository: repository, account: account, scope: scope)
            let projectId = host == .azureDevOps ? request.externalProjectId.flatMap { $0.isEmpty ? nil : $0 } : nil
            // Without "Delete subscriptions" the alerts still work, and
            // still stop: turning them off deletes the relay hook, and Azure
            // disables a subscription whose delivery answers 410 Gone. Only
            // the disabled subscriptions stay listed: the row says so.
            var missingDeletePermission = false
            if let projectId, layout == .projectSet(checkDeletePermission: true),
               await azureDeletePermission(projectId: projectId, account: account) == false {
                missingDeletePermission = true
                Log.print.notice("[PushRelay] Azure DevOps: turned on without the Delete subscriptions permission (warning shown)")
            }
            try await relay.ensureRegistered(pushToStartToken: nil)
            let hook = try await relay.createHook(request)
            var projectHook: PushRelayAzureProjectHook?
            do {
                if let projectId, layout != .perRepository, !projectHooksUnsupported {
                    projectHook = try await ensureAzureProjectSet(projectId: projectId, account: account)
                }
                // Without a project set (older relay, legacy layout), the
                // pipeline events stay on the repository's hook.
                let repositoryEvents = projectHook == nil ? events : PushWebhookEvents.AzureDevOps.repositoryEvents(events)
                try await reconcile(hook, in: repository, events: repositoryEvents, manager: manager)
            } catch {
                // A hook created just now has no webhook behind it: it goes.
                if hook.isNew {
                    try? await relay.deleteHook(id: hook.hookId)
                }
                // So does a project set created just now for it.
                if let projectHook, projectHook.isNew {
                    try? await removeHostWebhook(url: projectHook.url, in: repository, account: account)
                    try? await relay.deleteAzureProjectHook(id: projectHook.hookId)
                }
                throw error
            }
            Log.print.info("[PushRelay] Webhook ready on \(host.rawValue, privacy: .public) (scope \(scope.rawValue, privacy: .public))")
            return CIPushSubscription(accountId: account.id, host: host, repositoryId: repository.id,
                                      repositoryName: repository.fullPath, scope: scope, hookId: hook.hookId,
                                      hookURL: hook.url, enabledAt: now(),
                                      externalId: request.externalRepositoryId,
                                      externalProjectId: request.externalProjectId,
                                      missingDeletePermission: missingDeletePermission ? true : nil)
        } catch {
            let mapped = CIWebhookError.from(error, host: host)
            Log.print.error("[PushRelay] Webhook not created: \(mapped.analyticsCategory.rawValue, privacy: .public)")
            throw mapped
        }
    }

    func unregister(_ subscription: CIPushSubscription, account: AccountModel?) async throws {
        let host = subscription.host
        var leftover: CIWebhookError?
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
                if host == .azureDevOps, CIWebhookError.isDeleteRefusal(mapped) {
                    // No "Delete subscriptions": done. The relay hook goes
                    // below, so Azure disables them on their next delivery.
                    Log.print.notice("[PushRelay] Azure DevOps refused to delete the subscriptions: disabled once the relay hook is gone")
                } else {
                    // Azure DevOps: subscriptions the token can't reach stay
                    // in the project; said on the row once the rest is done.
                    if host == .azureDevOps {
                        leftover = .subscriptionsLeftOnHost(host)
                    }
                    Log.print.notice("[PushRelay] Webhook left on the host: \(mapped.analyticsCategory.rawValue, privacy: .public)")
                }
            }
        }
        try await deleteRelayHook(id: subscription.hookId, host: host)
        Log.print.info("[PushRelay] Webhook removed on \(host.rawValue, privacy: .public)")
        if let leftover { throw leftover }
    }

    func releaseAzureProject(projectId: String, repository: CodeRepository, account: AccountModel?) async throws {
        guard relay.isRegistered, !projectHooksUnsupported else { return }
        let hooks: [PushRelayAzureProjectHookSummary]
        do {
            hooks = try await relay.azureProjectHooks()
        } catch PushRelayError.notFound {
            markProjectHooksUnsupported()
            return
        } catch {
            throw CIWebhookError.from(error, host: .azureDevOps)
        }
        guard let hook = hooks.first(where: { $0.externalProjectId.caseInsensitiveCompare(projectId) == .orderedSame }) else { return }
        var leftover: CIWebhookError?
        if let account {
            do {
                try await removeHostWebhook(url: hook.url, in: repository, account: account)
            } catch let mapped as CIWebhookError {
                // Azure didn't answer: the relay hook stays, so turning a
                // repository of the project on again reuses its subscriptions.
                if mapped.isRetryable { throw mapped }
                if CIWebhookError.isDeleteRefusal(mapped) {
                    // No "Delete subscriptions": done. The relay project hook
                    // goes below, so Azure disables them on their next delivery.
                    Log.print.notice("[PushRelay] Azure DevOps refused to delete the project subscriptions: disabled once the relay project hook is gone")
                } else {
                    leftover = .subscriptionsLeftOnHost(.azureDevOps)
                    Log.print.notice("[PushRelay] Azure DevOps project subscriptions left on the host: \(mapped.analyticsCategory.rawValue, privacy: .public)")
                }
            }
        }
        do {
            try await relay.deleteAzureProjectHook(id: hook.hookId)
        } catch PushRelayError.notFound, PushRelayError.notRegistered, PushRelayError.unauthorized {
            // Already gone.
        } catch {
            throw CIWebhookError.from(error, host: .azureDevOps)
        }
        await projectHooks.remove(projectId: projectId)
        Log.print.info("[PushRelay] Azure DevOps project pipeline subscriptions removed")
        if let leftover { throw leftover }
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
            if host == .azureDevOps {
                return try await updateAzureEvents(of: subscription, in: repository, account: account, events: events, manager: manager)
            }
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

    // MARK: - Azure DevOps

    /// Azure DevOps' `updateEvents`. A repository still carrying pipeline
    /// subscriptions on its own hook (an older build's layout) is migrated
    /// to the project set through `register` (the project set first, then
    /// the repository's pipeline subscriptions go), unless the relay has no
    /// project hooks or the user can't delete subscriptions: then it keeps
    /// the per-repository layout, reconciled as before.
    private func updateAzureEvents(of subscription: CIPushSubscription, in repository: CodeRepository, account: AccountModel,
                                   events: [String], manager: any CodeHostWebhookManaging) async throws -> Bool {
        let hooks = try await manager.webhooks(in: repository)
        let current = hooks.first(where: { $0.url == subscription.hookURL })
        let currentEvents = current?.events ?? []
        if PushWebhookEvents.AzureDevOps.containsPipeline(currentEvents) {
            if !projectHooksUnsupported, let projectId = subscription.externalProjectId, !projectId.isEmpty,
               await azureDeletePermission(projectId: projectId, account: account) != false {
                _ = try await register(repository: repository, account: account, scope: subscription.scope, events: events,
                                       layout: .projectSet(checkDeletePermission: false))
                Log.print.info("[PushRelay] Azure DevOps repository moved to its project's pipeline subscriptions")
                return true
            }
            guard !PushWebhookEvents.isUpToDate(currentEvents, wanted: events) else { return false }
            _ = try await register(repository: repository, account: account, scope: subscription.scope, events: events, layout: .perRepository)
            return true
        }
        if projectHooksUnsupported {
            // Not migrated, and the relay can't take a project set: every
            // event on the repository's hook, as before.
            guard !PushWebhookEvents.isUpToDate(currentEvents, wanted: events) else { return false }
            _ = try await register(repository: repository, account: account, scope: subscription.scope, events: events, layout: .perRepository)
            return true
        }
        let repositoryEvents = PushWebhookEvents.AzureDevOps.repositoryEvents(events)
        guard Set(currentEvents) != Set(repositoryEvents) else { return false }
        if let current, Set(repositoryEvents).isSubset(of: Set(currentEvents)) {
            do {
                try await manager.updateWebhookEvents(id: current.id, in: repository, events: repositoryEvents)
            } catch AzureServiceHookError.deleteRefused {
                // The muted events' subscriptions stay: the relay drops
                // what the alert preferences mute.
                Log.print.notice("[PushRelay] Azure DevOps refused to delete muted event subscriptions: the relay drops their deliveries")
            }
        } else {
            // A new event needs the secret: the relay gives the hook again.
            _ = try await register(repository: repository, account: account, scope: subscription.scope, events: events,
                                   layout: .projectSet(checkDeletePermission: false))
        }
        Log.print.info("[PushRelay] Webhook events updated on azureDevOps (\(repositoryEvents.count) repository events)")
        return true
    }

    /// The relay's project hook of `projectId` (created or found again) and
    /// exactly one subscription per pipeline event delivering to it. `nil`
    /// when the relay has no project hooks (404: an older relay).
    private func ensureAzureProjectSet(projectId: String, account: AccountModel) async throws -> PushRelayAzureProjectHook? {
        guard let manager = factory.makeAzureProjectHookManager(for: account, keychain: keychain) else {
            throw CIWebhookError.missingCredentials
        }
        let hook: PushRelayAzureProjectHook
        do {
            hook = try await relay.createAzureProjectHook(externalProjectId: projectId)
        } catch PushRelayError.notFound {
            markProjectHooksUnsupported()
            return nil
        }
        do {
            let config = CodeHostWebhookConfig(url: hook.url, secret: hook.secret, events: PushWebhookEvents.AzureDevOps.pipeline)
            try await manager.ensureProjectWebhook(projectId: projectId, config: config)
        } catch {
            if hook.isNew {
                try? await relay.deleteAzureProjectHook(id: hook.hookId)
            }
            throw error
        }
        // Kept so its subscriptions can be found again once the relay
        // forgets it (a re-registration).
        await projectHooks.save(projectId: projectId, hookId: hook.hookId, url: hook.url)
        return hook
    }

    /// Whether the user may delete service hook subscriptions in the
    /// project: `nil` when it couldn't be checked (allowed, logged).
    private func azureDeletePermission(projectId: String, account: AccountModel) async -> Bool? {
        guard let manager = factory.makeAzureProjectHookManager(for: account, keychain: keychain) else { return nil }
        do {
            return try await manager.canDeleteServiceHookSubscriptions(projectId: projectId)
        } catch {
            let category = CodeHostError.from(error).analyticsFailure.category.rawValue
            Log.print.notice("[PushRelay] Azure DevOps delete permission not checked (\(category, privacy: .public)): allowed")
            return nil
        }
    }

    func azureProjectHookURL(projectId: String) async -> String? {
        await projectHooks.record(projectId: projectId)?.url
    }

    func removeStaleAzureSubscriptions(projectId: String, repository: CodeRepository, account: AccountModel,
                                       keeping: Set<String>) async throws -> Int {
        guard let manager = factory.makeAzureProjectHookManager(for: account, keychain: keychain) else {
            throw CIWebhookError.missingCredentials
        }
        let previousURLs = Set(await projectHooks.record(projectId: projectId)?.previousURLs ?? [])
        // This account's user, for subscriptions no stored URL names (a
        // teammate's relay subscriptions on the same project stay).
        let userId = await azureUserId(repository: repository, account: account)
        do {
            let stale = try await manager.serviceHookSubscriptions(inProject: projectId).filter { subscription in
                guard subscription.id != nil, let url = subscription.consumerInputs?["url"], !keeping.contains(url) else { return false }
                if previousURLs.contains(url) { return true }
                guard let userId, Self.isRelayAzureURL(url, relayBaseURL: relayBaseURL) else { return false }
                return subscription.createdById?.caseInsensitiveCompare(userId) == .orderedSame
            }
            do {
                try await manager.deleteServiceHookSubscriptions(stale.compactMap(\.id))
            } catch AzureServiceHookError.deleteRefused {
                // Their relay hook is gone: Azure disables them on their
                // next delivery (410 Gone). Nothing to retry.
                Log.print.notice("[PushRelay] Azure DevOps refused to delete stale subscriptions: they disable themselves")
            }
            await projectHooks.forgetPreviousURLs(projectId: projectId)
            if !stale.isEmpty {
                Log.print.info("[PushRelay] Azure DevOps subscriptions of forgotten relay hooks removed: \(stale.count, privacy: .public)")
            }
            return stale.count
        } catch {
            throw CIWebhookError.from(error, host: .azureDevOps)
        }
    }

    /// The identity GUID of `account`'s user on Azure DevOps (lowercased),
    /// `nil` when it can't be read.
    private func azureUserId(repository: CodeRepository, account: AccountModel) async -> String? {
        guard let describer = factory.makePushHookDescriber(for: account, keychain: keychain),
              let details = try? await describer.pushHookDetails(for: repository) else { return nil }
        return details.actorIds.first
    }

    /// `value` is one of the relay's Azure DevOps delivery URLs
    /// (`<relay origin>/ci/azure-project/<id>` or `/ci/azure/<id>`).
    static func isRelayAzureURL(_ value: String, relayBaseURL: URL?) -> Bool {
        guard let relayBaseURL, let relayHost = relayBaseURL.host?.lowercased(), !relayHost.isEmpty,
              let components = URLComponents(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
              components.host?.lowercased() == relayHost,
              components.scheme?.lowercased() == (relayBaseURL.scheme?.lowercased() ?? "https"),
              components.port == relayBaseURL.port else { return false }
        for prefix in ["/ci/azure-project/", "/ci/azure/"] where components.path.hasPrefix(prefix) {
            let id = components.path.dropFirst(prefix.count)
            return !id.isEmpty && !id.contains("/")
        }
        return false
    }

    private func markProjectHooksUnsupported() {
        guard !projectHooksUnsupported else { return }
        projectHooksUnsupported = true
        Log.print.notice("[PushRelay] The relay has no Azure DevOps project hooks: pipeline events stay per repository")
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

    /// The repository's webhook for `hook.url` (`RelayWebhookPlan`): the one
    /// already delivering there is updated (events, secret, active); else a
    /// relay webhook left on a former relay host is updated to the new URL
    /// instead of piling up a new one; else one is created. Then the other
    /// leftover relay webhooks go, best effort. GitHub / GitLab: a token
    /// that can't list the webhooks (403 / 404) creates one; one that can't
    /// update a leftover creates one too, and can't-delete leaves it.
    private func reconcile(_ hook: PushRelayHook, in repository: CodeRepository, events: [String],
                           manager: any CodeHostWebhookManaging) async throws {
        let host = repository.host
        let existing: [CodeHostWebhook]
        do {
            existing = try await manager.webhooks(in: repository)
        } catch let error where host != .azureDevOps && Self.isPermissionRefusal(error) {
            Log.print.notice("[PushRelay] Webhooks not listed on \(host.rawValue, privacy: .public) (permission): creating one")
            existing = []
        }
        let plan = RelayWebhookPlan.make(relayURL: hook.url, existing: existing, host: host)
        var toDelete = plan.delete
        try await Self.withoutSecurityEventsOnRefusal(events) { events in
            let config = CodeHostWebhookConfig(url: hook.url, secret: hook.secret, events: events)
            if let match = plan.update {
                do {
                    try await manager.updateWebhook(id: match.id, in: repository, config: config)
                    if plan.reusesLeftover {
                        Log.print.info("[PushRelay] Webhook of a former relay host updated in place on \(host.rawValue, privacy: .public)")
                    }
                } catch AzureServiceHookError.deleteRefused {
                    // Every missing subscription was created; those Azure
                    // refused to delete stay (the relay drops muted events).
                    Log.print.notice("[PushRelay] Azure DevOps refused to delete some subscriptions while reconciling: kept")
                } catch let error where plan.reusesLeftover && Self.isPermissionRefusal(error) {
                    // The leftover can't be edited (or is gone): a new one,
                    // and the leftover is deleted below if allowed.
                    Log.print.notice("[PushRelay] Former relay webhook not updated (permission): creating one")
                    _ = try await manager.createWebhook(in: repository, config: config)
                    if !toDelete.contains(match) { toDelete.insert(match, at: 0) }
                }
            } else {
                _ = try await manager.createWebhook(in: repository, config: config)
            }
        }
        await deleteLeftoverWebhooks(toDelete, in: repository, host: host, manager: manager)
    }

    /// Relay webhooks no longer in use on the repository, best effort: a
    /// refusal is logged and the webhook stays.
    private func deleteLeftoverWebhooks(_ hooks: [CodeHostWebhook], in repository: CodeRepository, host: CodeHostKind,
                                        manager: any CodeHostWebhookManaging) async {
        guard !hooks.isEmpty else { return }
        var deleted = 0
        for leftover in hooks {
            do {
                try await manager.deleteWebhook(id: leftover.id, in: repository)
                deleted += 1
            } catch {
                let category = CodeHostError.from(error).analyticsFailure.category.rawValue
                Log.print.notice("[PushRelay] Leftover relay webhook not deleted on \(host.rawValue, privacy: .public): \(category, privacy: .public)")
            }
        }
        Log.print.info("[PushRelay] Leftover relay webhooks deleted on \(host.rawValue, privacy: .public): \(deleted, privacy: .public) of \(hooks.count, privacy: .public)")
    }

    /// 403 / 404 on the hooks endpoints: no webhook permission (or the
    /// webhook is gone).
    private static func isPermissionRefusal(_ error: Error) -> Bool {
        switch CodeHostError.from(error) {
        case .missingScope, .notFound: return true
        default:                       return false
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
