import Foundation

// MARK: - Errors

/// Why a repository's webhook could not be created or removed. Each case
/// reads as a localized message on its repository's row in Settings › Push.
enum CIWebhookError: Error, Equatable, Sendable {
    /// The relay doesn't take this host yet (GitLab, Azure DevOps).
    case hostNotSupported(CodeHostKind)
    /// The account's token is gone from the Keychain.
    case missingCredentials
    /// 403 / 404 on the hooks endpoints: the token lacks the webhook
    /// permission, or the user isn't an admin of the repository.
    case missingPermission(CodeHostKind)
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
        case .hostNotSupported, .missingCredentials, .missingPermission, .invalidToken, .rejected: return false
        }
    }

    /// For analytics (`error_category`) and logs.
    var analyticsCategory: AnalyticsErrorCategory {
        switch self {
        case .hostNotSupported, .rejected:      return .unknown
        case .missingCredentials, .invalidToken: return .invalidCredentials
        case .missingPermission:                return .forbidden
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
            case .gitlab, .azureDevOps:
                return String(localized: "\(host.displayName) didn't allow a webhook here. Check that your token can manage webhooks and that you can administer this repository.",
                              comment: "Settings › Push: the host refused to create the webhook (permission). The placeholder is GitLab or Azure DevOps.")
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
            case .notSupported:
                return String(localized: "Live CI runs aren't available for this repository yet.",
                              comment: "Settings › Push: the push service doesn't support this repository's host yet.")
            default:
                return String(localized: "StackConnect's push service didn't answer. Try again in a moment.",
                              comment: "Settings › Push: the push service failed (server error, rate limit, network).")
            }
        }
    }

    static func from(_ error: Error, host: CodeHostKind) -> CIWebhookError {
        if let error = error as? CIWebhookError { return error }
        if let error = error as? PushRelayError {
            return error == .notSupported ? .hostNotSupported(host) : .relay(error)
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
    /// (updated when one already delivers to that URL, else created).
    func register(repository: CodeRepository, account: AccountModel, scope: CIPushScope) async throws -> CIPushSubscription
    /// The host's webhook (found by URL; skipped without `account` or its
    /// token), then the relay's hook. Already gone counts as removed.
    func unregister(_ subscription: CIPushSubscription, account: AccountModel?) async throws
    /// Brings the events of the repository's webhook (found by URL) up to
    /// date (Phase 3 added the code host alert events): `true` when it was
    /// patched. A webhook already up to date, or gone, is left alone.
    @discardableResult
    func updateEvents(of subscription: CIPushSubscription, account: AccountModel) async throws -> Bool
}

/// GitHub. GitLab and Azure DevOps throw `.hostNotSupported` until the
/// relay takes them.
@MainActor
final class GitHubCIWebhookRegistrar: CIWebhookRegistering {

    /// Every event the relay handles (plan `push-subscription.md`, "Phase 3
    /// contract"): the CI Live Activity's (`workflow_run`, `workflow_job`)
    /// and the code host alerts'.
    static let events = [
        "workflow_run", "workflow_job",
        "pull_request", "pull_request_review", "pull_request_review_comment", "issue_comment",
        "deployment_status", "release",
        "dependabot_alert", "code_scanning_alert", "secret_scanning_alert"
    ]

    /// The events GitHub may refuse (422) on a repository without the
    /// security features: the webhook is then set without them.
    static let securityEvents: Set<String> = ["dependabot_alert", "code_scanning_alert", "secret_scanning_alert"]

    /// `events` without the security ones.
    static var eventsWithoutSecurity: [String] {
        events.filter { !securityEvents.contains($0) }
    }

    /// A webhook carrying either list is up to date: the shorter one is
    /// what a repository that refused the security events keeps (asking
    /// again on every launch would only get the same 422).
    static func isUpToDate(_ events: [String]) -> Bool {
        let current = Set(events)
        return current == Set(Self.events) || current == Set(eventsWithoutSecurity)
    }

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

    func register(repository: CodeRepository, account: AccountModel, scope: CIPushScope) async throws -> CIPushSubscription {
        let host = repository.host
        guard host == .github else { throw CIWebhookError.hostNotSupported(host) }
        guard let manager = factory.makeWebhookManager(for: account, keychain: keychain) else {
            throw CIWebhookError.missingCredentials
        }
        do {
            let logins = try await actorLogins(of: account)
            try await relay.ensureRegistered(pushToStartToken: nil)
            let hook = try await relay.createHook(PushRelayHookRequest(
                host: host.rawValue,
                accountId: account.id,
                repositoryId: repository.id,
                repositoryName: repository.fullPath,
                scope: scope,
                actorLogins: logins
            ))
            do {
                try await reconcile(hook, in: repository, manager: manager)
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
                                      hookURL: hook.url, enabledAt: now())
        } catch {
            let mapped = CIWebhookError.from(error, host: host)
            Log.print.error("[PushRelay] Webhook not created: \(mapped.analyticsCategory.rawValue, privacy: .public)")
            throw mapped
        }
    }

    func unregister(_ subscription: CIPushSubscription, account: AccountModel?) async throws {
        let host = subscription.host
        if let account, host == .github, let manager = factory.makeWebhookManager(for: account, keychain: keychain) {
            let repository = Self.repository(of: subscription)
            do {
                let hooks = try await manager.webhooks(in: repository)
                for hook in hooks where hook.url == subscription.hookURL {
                    try await manager.deleteWebhook(id: hook.id, in: repository)
                }
            } catch {
                let mapped = CIWebhookError.from(error, host: host)
                // Retry a host that didn't answer; a webhook the token can no
                // longer see stays on the host, delivering to a hook the
                // relay forgets below (refused there).
                if mapped.isRetryable { throw mapped }
                Log.print.notice("[PushRelay] Webhook left on the host: \(mapped.analyticsCategory.rawValue, privacy: .public)")
            }
        }
        do {
            try await relay.deleteHook(id: subscription.hookId)
        } catch PushRelayError.notFound, PushRelayError.notRegistered, PushRelayError.unauthorized {
            // Already gone.
        } catch {
            throw CIWebhookError.from(error, host: host)
        }
        Log.print.info("[PushRelay] Webhook removed on \(host.rawValue, privacy: .public)")
    }

    @discardableResult
    func updateEvents(of subscription: CIPushSubscription, account: AccountModel) async throws -> Bool {
        let host = subscription.host
        guard host == .github else { return false }
        guard let manager = factory.makeWebhookManager(for: account, keychain: keychain) else {
            throw CIWebhookError.missingCredentials
        }
        let repository = Self.repository(of: subscription)
        do {
            let hooks = try await manager.webhooks(in: repository)
            guard let match = hooks.first(where: { $0.url == subscription.hookURL }), !Self.isUpToDate(match.events) else {
                return false
            }
            try await Self.withoutSecurityEventsOnRefusal { events in
                try await manager.updateWebhookEvents(id: match.id, in: repository, events: events)
            }
            Log.print.info("[PushRelay] Webhook events updated on \(host.rawValue, privacy: .public)")
            return true
        } catch {
            let mapped = CIWebhookError.from(error, host: host)
            Log.print.notice("[PushRelay] Webhook events not updated: \(mapped.analyticsCategory.rawValue, privacy: .public)")
            throw mapped
        }
    }

    // MARK: - Private

    /// `config.url` already on the host: updated (events, secret, active);
    /// else created.
    private func reconcile(_ hook: PushRelayHook, in repository: CodeRepository, manager: any CodeHostWebhookManaging) async throws {
        let existing = try await manager.webhooks(in: repository)
        let match = existing.first(where: { $0.url == hook.url })
        try await Self.withoutSecurityEventsOnRefusal { events in
            let config = CodeHostWebhookConfig(url: hook.url, secret: hook.secret, events: events)
            if let match {
                try await manager.updateWebhook(id: match.id, in: repository, config: config)
            } else {
                _ = try await manager.createWebhook(in: repository, config: config)
            }
        }
    }

    /// `write` with every event; when GitHub refuses them (422, the
    /// repository has no security features for this token), once more
    /// without the security events.
    private static func withoutSecurityEventsOnRefusal(_ write: ([String]) async throws -> Void) async throws {
        do {
            try await write(events)
        } catch CodeHostError.actionRejected {
            Log.print.notice("[PushRelay] Security events refused: webhook set without them")
            try await write(eventsWithoutSecurity)
        }
    }

    /// The account's login, lowercased: Today's stored user, else `GET /user`.
    private func actorLogins(of account: AccountModel) async throws -> [String] {
        let snapshot = (try? await storage.fetch(CodeHostAccountSnapshot.self, id: CodeHostAccountSnapshot.storageId(accountId: account.id))) ?? nil
        if let login = snapshot?.user?.login, !login.isEmpty {
            return [login.lowercased()]
        }
        guard let provider = factory.makeProvider(for: account, keychain: keychain) else {
            throw CIWebhookError.missingCredentials
        }
        return [try await provider.currentUser().login.lowercased()]
    }

    /// Enough of the repository for the hooks endpoints (its full path).
    static func repository(of subscription: CIPushSubscription) -> CodeRepository {
        CodeRepository(host: subscription.host, externalId: "", fullPath: subscription.repositoryName,
                       name: subscription.repositoryName.split(separator: "/").last.map(String.init) ?? subscription.repositoryName,
                       visibility: .private)
    }
}
