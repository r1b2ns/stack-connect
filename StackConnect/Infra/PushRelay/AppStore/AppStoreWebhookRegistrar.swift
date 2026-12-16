import Foundation

// MARK: - Errors

/// Why an app's App Store Connect alerts could not be turned on, off or
/// tested. Each case reads as a localized message on the app's row in
/// Settings › Push › App Store Connect.
enum AppStorePushError: Error, Equatable, Sendable {
    /// The account can't use the webhook endpoints: it was added with an
    /// Apple ID session, and they need an App Store Connect API key.
    case apiKeyRequired
    /// D7: an imported account shares its key with teammates.
    case importedAccount
    /// The account's key is gone from the Keychain.
    case missingCredentials
    /// 409: the app already has 10 webhooks.
    case tooManyWebhooks
    /// 403: the key's role can't manage webhooks.
    case missingRole
    /// 401: the key was refused.
    case invalidCredentials
    /// 409 `ENTITY_ERROR.ATTRIBUTE.INVALID`.
    case rejected
    /// 404 on an app-scoped call (listing or creating the app's webhooks):
    /// the app is gone from App Store Connect.
    case appNotFound
    /// 404 on a call scoped to the stored webhook id (ping, deliveries,
    /// resend, event types): the webhook was deleted in App Store Connect,
    /// so alerts stopped. "Recreate" makes a new one.
    case webhookRemoved
    /// D14: "Send test" on a disabled webhook (Apple drops it).
    case webhookDisabled
    /// App Store Connect failed (5xx, D13: read back first), rate limit or
    /// network: worth a retry.
    case appStoreConnect(AppStoreWebhookError)
    /// The relay failed.
    case relay(PushRelayError)

    var isRetryable: Bool {
        switch self {
        case .appStoreConnect(let error): return error.isRetryable
        case .relay(let error):           return error.isRetryable
        case .apiKeyRequired, .importedAccount, .missingCredentials, .tooManyWebhooks, .missingRole,
             .invalidCredentials, .rejected, .appNotFound, .webhookRemoved, .webhookDisabled:
            return false
        }
    }

    /// For analytics (`error_category`) and logs.
    var analyticsCategory: AnalyticsErrorCategory {
        switch self {
        case .apiKeyRequired, .importedAccount, .webhookDisabled: return .unknown
        case .missingCredentials, .invalidCredentials:         return .invalidCredentials
        case .missingRole:                                     return .forbidden
        case .tooManyWebhooks, .rejected:                      return .validation
        case .appNotFound:                                     return .server
        case .webhookRemoved:                                  return .webhookRemoved
        case .appStoreConnect(let error):
            switch error {
            case .network:                    return .network
            case .unauthorized:               return .invalidCredentials
            case .forbidden:                  return .forbidden
            default:                          return .server
            }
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
        case .apiKeyRequired:
            return String(localized: "App Store Connect alerts need an account connected with an API key.",
                          comment: "Settings › Push › App Store Connect: the account was added with an Apple ID, and App Store Connect webhooks need an API key.")
        case .importedAccount:
            return String(localized: "Alerts work only with accounts you added on this device. An imported account shares its key with your team, and each device would add its own webhook to every app.",
                          comment: "Settings › Push › App Store Connect: why an imported account's apps can't be turned on.")
        case .missingCredentials:
            return String(localized: "This account's key is missing. Connect the account again, then try again.",
                          comment: "Settings › Push › App Store Connect: the account's API key is gone from the Keychain.")
        case .tooManyWebhooks:
            return String(localized: "This app already has 10 webhooks, the most App Store Connect allows. Remove one in App Store Connect (Users and Access › Integrations › Webhooks), then try again.",
                          comment: "Settings › Push › App Store Connect: App Store Connect refused a new webhook (limit of 10 per app). 'Users and Access › Integrations › Webhooks' is the App Store Connect menu path: keep it as App Store Connect shows it in this language.")
        case .missingRole:
            return String(localized: "This key can't manage webhooks. Use a key with the Account Holder, Admin or App Manager role.",
                          comment: "Settings › Push › App Store Connect: App Store Connect answered 403 (the key's role can't manage webhooks). Account Holder, Admin and App Manager are App Store Connect role names.")
        case .invalidCredentials:
            return String(localized: "App Store Connect refused this account's key. Check that it wasn't revoked.",
                          comment: "Settings › Push › App Store Connect: App Store Connect answered 401.")
        case .rejected:
            return String(localized: "App Store Connect refused the webhook. Try again later.",
                          comment: "Settings › Push › App Store Connect: App Store Connect refused the webhook's attributes (409).")
        case .appNotFound:
            return String(localized: "App Store Connect no longer finds this app.",
                          comment: "Settings › Push › App Store Connect: the app is gone (404).")
        case .webhookRemoved:
            return String(localized: "This webhook was deleted in App Store Connect.",
                          comment: "Settings › Push › App Store Connect: the app's webhook was deleted directly in App Store Connect (404), so alerts stopped.")
        case .webhookDisabled:
            return String(localized: "This app's webhook is turned off in App Store Connect, so it can't receive a test.",
                          comment: "Settings › Push › App Store Connect: 'Send test' on a disabled webhook.")
        case .appStoreConnect(let error):
            switch error {
            case .network:
                return String(localized: "You're offline. Try again when you're back online.",
                              comment: "Settings › Push › App Store Connect: no network.")
            case .rateLimited:
                return String(localized: "App Store Connect is limiting requests. Try again in a few minutes.",
                              comment: "Settings › Push › App Store Connect: App Store Connect answered 429.")
            default:
                return String(localized: "App Store Connect didn't answer. Try again in a moment.",
                              comment: "Settings › Push › App Store Connect: App Store Connect failed (5xx). The change may still go through, so the user retries.")
            }
        case .relay(let error):
            return CIWebhookError.relay(error).message
        }
    }

    /// `error` from a call scoped to the stored webhook id: a 404 there
    /// means the webhook itself is gone (`webhookRemoved`), not the app.
    static func fromWebhookCall(_ error: Error) -> AppStorePushError {
        if case AppStoreWebhookError.notFound = error { return .webhookRemoved }
        return from(error)
    }

    static func from(_ error: Error) -> AppStorePushError {
        if let error = error as? AppStorePushError { return error }
        if let error = error as? PushRelayError { return .relay(error) }
        guard let error = error as? AppStoreWebhookError else { return .appStoreConnect(.network) }
        switch error {
        case .tooManyWebhooks:  return .tooManyWebhooks
        case .invalidAttribute: return .rejected
        case .forbidden:        return .missingRole
        case .unauthorized:     return .invalidCredentials
        case .notFound:         return .appNotFound
        case .server, .rateLimited, .network: return .appStoreConnect(error)
        }
    }
}

// MARK: - Registrar

/// Turns one App Store Connect app's webhook on and off (plan
/// `push-subscription.md`, "Phase 4 contract"), with the user's own key: it
/// never leaves the device.
@MainActor
protocol AppStoreWebhookRegistering: AnyObject {
    /// Reconciles the app's webhooks (D8), creates the relay hook, then the
    /// App Store Connect webhook delivering to it with `eventTypes`. The
    /// relay hook is removed again when the webhook fails.
    func register(app: AppModel, account: AccountModel, eventTypes: [String]) async throws -> AppStoreHookEntry
    /// The App Store Connect webhook (skipped without `account` or its key),
    /// then the relay hook: the reverse order. Already gone counts as removed.
    func unregister(_ entry: AppStoreHookEntry, account: AccountModel?) async throws
    /// The relay registered the device again (`.pushRelayDeviceReRegistered`):
    /// `entry`'s relay hook went with the old owner. A new relay hook, and
    /// the app's existing webhook (its stored `webhookId`, else one named
    /// with this device's owner id, else any "StackConnect" one) patched to
    /// the new URL and secret, renamed for the new owner. A new webhook only
    /// when none is left. The entry keeps its enabled date.
    func reRegister(_ entry: AppStoreHookEntry, account: AccountModel, eventTypes: [String]) async throws -> AppStoreHookEntry
    /// Sets the webhook's event types; the entry with the new list, or `nil`
    /// when already up to date.
    func updateEventTypes(of entry: AppStoreHookEntry, account: AccountModel, eventTypes: [String]) async throws -> AppStoreHookEntry?
    /// "Send test" (`POST /v1/webhookPings`), enabled webhooks only (D14).
    /// `webhookRemoved` when the webhook was deleted in App Store Connect.
    func ping(_ entry: AppStoreHookEntry, account: AccountModel) async throws
    /// The webhook's deliveries since `since`; `webhookRemoved` when the
    /// webhook was deleted in App Store Connect.
    func deliveries(of entry: AppStoreHookEntry, account: AccountModel, since: Date) async throws -> [AppStoreWebhookDelivery]
    /// Resends one delivery (D12).
    func resend(deliveryId: String, account: AccountModel) async throws
}

@MainActor
final class AppStoreWebhookRegistrar: AppStoreWebhookRegistering {

    /// D8: every webhook the app creates is named with this prefix, then
    /// this device's owner id (so two devices of the same team never remove
    /// each other's).
    static let namePrefix = "StackConnect"

    private let relay: any PushRelayClienting
    private let managers: (any AppStoreWebhookManagerMaking)?
    private let keychain: KeyStorable
    private let now: () -> Date

    init(
        relay: (any PushRelayClienting)? = nil,
        managers: (any AppStoreWebhookManagerMaking)? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        now: @escaping () -> Date = { Date() }
    ) {
        self.relay = relay ?? BackendEnvironment.pushRelay
        self.managers = managers
        self.keychain = keychain
        self.now = now
    }

    /// "StackConnect 1a2b3c4d".
    static func webhookName(ownerId: String) -> String {
        "\(namePrefix) \(ownerId.prefix(8))"
    }

    // MARK: - Register

    func register(app: AppModel, account: AccountModel, eventTypes: [String]) async throws -> AppStoreHookEntry {
        guard account.origin == .created else { throw AppStorePushError.importedAccount }
        let manager = try makeManager(for: account)
        do {
            let identity = try await relay.ensureRegistered(pushToStartToken: nil)
            let name = Self.webhookName(ownerId: identity.ownerId)
            let relayHooks = (try? await relay.appStoreHooks()) ?? []
            let relayURLs = Set(relayHooks.map(\.url))
            let existing = try await manager.webhooks(appId: app.id)
            // Ours: this device's name, or a StackConnect webhook delivering
            // to one of this owner's relay hooks (renamed by hand). Other
            // tools' webhooks, and other devices', are left alone.
            let ours = existing.filter { $0.name == name || ($0.name.hasPrefix(Self.namePrefix) && relayURLs.contains($0.url)) }

            let hook = try await relay.createAppStoreHook()
            let webhook: AppStoreWebhook
            do {
                webhook = try await writeWebhook(for: app, hook: hook, name: name, eventTypes: eventTypes,
                                                 reusing: ours.first, manager: manager)
            } catch {
                // The new relay hook has no webhook behind it: it goes.
                try? await relay.deleteAppStoreHook(id: hook.hookId)
                throw error
            }

            // The rest of ours go (duplicates after a reinstall), then the
            // relay hooks they delivered to. Best effort: the next
            // registration reconciles again.
            for duplicate in ours.dropFirst() {
                try? await manager.deleteWebhook(id: duplicate.id)
            }
            let staleURLs = Set(ours.map(\.url)).subtracting([hook.url])
            for stale in relayHooks where staleURLs.contains(stale.url) {
                try? await relay.deleteAppStoreHook(id: stale.hookId)
            }

            Log.print.info("[AppStorePush] Webhook ready (\(eventTypes.count, privacy: .public) event types, reused: \(ours.isEmpty ? "no" : "yes", privacy: .public))")
            return AppStoreHookEntry(
                hookId: hook.hookId, accountId: account.id, appId: app.id, appName: app.name, bundleId: app.bundleId,
                iconUrl: app.iconUrl, webhookId: webhook.id, isEnabled: webhook.isEnabled, eventTypes: webhook.eventTypes,
                versions: Self.versions(of: app), enabledAt: now()
            )
        } catch {
            let mapped = AppStorePushError.from(error)
            Log.print.error("[AppStorePush] Webhook not created: \(mapped.analyticsCategory.rawValue, privacy: .public)")
            throw mapped
        }
    }

    // MARK: - Re-registration

    func reRegister(_ entry: AppStoreHookEntry, account: AccountModel, eventTypes: [String]) async throws -> AppStoreHookEntry {
        guard account.origin == .created else { throw AppStorePushError.importedAccount }
        let manager = try makeManager(for: account)
        do {
            let identity = try await relay.ensureRegistered(pushToStartToken: nil)
            let name = Self.webhookName(ownerId: identity.ownerId)
            let existing = try await manager.webhooks(appId: entry.appId)
            let match = existing.first(where: { $0.id == entry.webhookId })
                ?? existing.first(where: { $0.name == name })
                ?? existing.first(where: { $0.name.hasPrefix(Self.namePrefix) })
            let hook = try await relay.createAppStoreHook()
            let webhook: AppStoreWebhook
            do {
                webhook = try await rewriteWebhook(match, appId: entry.appId, hook: hook, name: name, eventTypes: eventTypes,
                                                   manager: manager)
            } catch {
                // The new relay hook has no webhook behind it: it goes.
                try? await relay.deleteAppStoreHook(id: hook.hookId)
                throw error
            }
            Log.print.info("[AppStorePush] Webhook moved to the new relay hook (reused: \(match == nil ? "no" : "yes", privacy: .public))")
            return AppStoreHookEntry(
                hookId: hook.hookId, accountId: entry.accountId, appId: entry.appId, appName: entry.appName, bundleId: entry.bundleId,
                iconUrl: entry.iconUrl, webhookId: webhook.id, isEnabled: webhook.isEnabled, eventTypes: webhook.eventTypes,
                versions: entry.versions, enabledAt: entry.enabledAt
            )
        } catch {
            let mapped = AppStorePushError.from(error)
            Log.print.error("[AppStorePush] Webhook not moved to the new relay hook: \(mapped.analyticsCategory.rawValue, privacy: .public)")
            throw mapped
        }
    }

    /// `match` patched to `hook` (URL, secret, events, name; its enabled
    /// state is the user's and stays), else a new enabled webhook. D13:
    /// after a 5xx the app's webhooks are read back.
    private func rewriteWebhook(_ match: AppStoreWebhook?, appId: String, hook: PushRelayAppStoreHook, name: String,
                                eventTypes: [String], manager: any AppStoreWebhookManaging) async throws -> AppStoreWebhook {
        do {
            if let match {
                return try await manager.updateWebhook(id: match.id, changes: AppStoreWebhookChanges(
                    name: name, url: hook.url, secret: hook.secret, eventTypes: eventTypes
                ))
            }
            return try await manager.createWebhook(appId: appId, draft: AppStoreWebhookDraft(
                name: name, url: hook.url, secret: hook.secret, eventTypes: eventTypes, isEnabled: true
            ))
        } catch let error as AppStoreWebhookError where error.isServerError {
            Log.print.notice("[AppStorePush] Webhook write answered 5xx: reading back")
            if let applied = try? await manager.webhooks(appId: appId).first(where: { $0.url == hook.url }) {
                return applied
            }
            throw error
        }
    }

    /// The reused webhook patched to the new relay hook, else a new one.
    /// D13: after a 5xx the app's webhooks are read back; one delivering to
    /// the new URL means the write went through.
    private func writeWebhook(for app: AppModel, hook: PushRelayAppStoreHook, name: String, eventTypes: [String],
                              reusing match: AppStoreWebhook?, manager: any AppStoreWebhookManaging) async throws -> AppStoreWebhook {
        do {
            if let match {
                return try await manager.updateWebhook(id: match.id, changes: AppStoreWebhookChanges(
                    name: name, url: hook.url, secret: hook.secret, eventTypes: eventTypes, isEnabled: true
                ))
            }
            return try await manager.createWebhook(appId: app.id, draft: AppStoreWebhookDraft(
                name: name, url: hook.url, secret: hook.secret, eventTypes: eventTypes, isEnabled: true
            ))
        } catch let error as AppStoreWebhookError where error.isServerError {
            Log.print.notice("[AppStorePush] Webhook write answered 5xx: reading back")
            if let applied = try? await manager.webhooks(appId: app.id).first(where: { $0.url == hook.url }) {
                Log.print.notice("[AppStorePush] The write was applied despite the 5xx")
                return applied
            }
            throw error
        }
    }

    // MARK: - Unregister

    func unregister(_ entry: AppStoreHookEntry, account: AccountModel?) async throws {
        if let account, let manager = try? makeManager(for: account) {
            do {
                try await manager.deleteWebhook(id: entry.webhookId)
            } catch AppStoreWebhookError.notFound {
                // Already gone.
            } catch let error as AppStoreWebhookError where error.isServerError {
                // D13: gone despite the 5xx?
                let remaining = try? await manager.webhooks(appId: entry.appId)
                if remaining?.contains(where: { $0.id == entry.webhookId }) ?? true {
                    throw AppStorePushError.appStoreConnect(error)
                }
            } catch {
                let mapped = AppStorePushError.from(error)
                // Retry App Store Connect when it didn't answer; a webhook the
                // key can no longer manage stays, delivering to a hook the
                // relay forgets below (refused there).
                if mapped.isRetryable { throw mapped }
                Log.print.notice("[AppStorePush] Webhook left on App Store Connect: \(mapped.analyticsCategory.rawValue, privacy: .public)")
            }
        }
        do {
            try await relay.deleteAppStoreHook(id: entry.hookId)
        } catch PushRelayError.notFound, PushRelayError.notRegistered, PushRelayError.unauthorized {
            // Already gone.
        } catch {
            throw AppStorePushError.from(error)
        }
        Log.print.info("[AppStorePush] Webhook removed")
    }

    // MARK: - Event types

    func updateEventTypes(of entry: AppStoreHookEntry, account: AccountModel, eventTypes: [String]) async throws -> AppStoreHookEntry? {
        guard !AppStoreWebhookEvents.isUpToDate(entry.eventTypes, wanted: eventTypes) else { return nil }
        let manager = try makeManager(for: account)
        var updated = entry
        do {
            let webhook = try await manager.updateWebhook(id: entry.webhookId, changes: AppStoreWebhookChanges(eventTypes: eventTypes))
            updated.eventTypes = webhook.eventTypes
            updated.isEnabled = webhook.isEnabled
        } catch let error as AppStoreWebhookError where error.isServerError {
            // D13: the PATCH may have been applied.
            guard let current = try? await manager.webhooks(appId: entry.appId).first(where: { $0.id == entry.webhookId }),
                  AppStoreWebhookEvents.isUpToDate(current.eventTypes, wanted: eventTypes) else {
                throw AppStorePushError.appStoreConnect(error)
            }
            updated.eventTypes = current.eventTypes
            updated.isEnabled = current.isEnabled
        } catch {
            throw AppStorePushError.fromWebhookCall(error)
        }
        Log.print.info("[AppStorePush] Webhook event types updated (\(eventTypes.count, privacy: .public))")
        return updated
    }

    // MARK: - Test and deliveries

    func ping(_ entry: AppStoreHookEntry, account: AccountModel) async throws {
        guard entry.isEnabled else { throw AppStorePushError.webhookDisabled }
        let manager = try makeManager(for: account)
        do {
            try await manager.ping(webhookId: entry.webhookId)
        } catch {
            throw AppStorePushError.fromWebhookCall(error)
        }
    }

    func deliveries(of entry: AppStoreHookEntry, account: AccountModel, since: Date) async throws -> [AppStoreWebhookDelivery] {
        let manager = try makeManager(for: account)
        do {
            return try await manager.deliveries(webhookId: entry.webhookId, since: since)
        } catch {
            throw AppStorePushError.fromWebhookCall(error)
        }
    }

    func resend(deliveryId: String, account: AccountModel) async throws {
        let manager = try makeManager(for: account)
        do {
            try await manager.resendDelivery(id: deliveryId)
        } catch {
            // Only deliveries of the last week are resent: a 404 means the
            // webhook (and its deliveries) went.
            throw AppStorePushError.fromWebhookCall(error)
        }
    }

    // MARK: - Private

    private func makeManager(for account: AccountModel) throws -> any AppStoreWebhookManaging {
        guard let manager = (managers ?? BackendEnvironment.appStoreWebhooks).makeManager(for: account, keychain: keychain) else {
            // No manager: an Apple ID session account (the endpoints need an
            // API key), or a key gone from the Keychain or no longer usable,
            // which connecting the account again fixes.
            throw account.isAppleIdSession ? AppStorePushError.apiKeyRequired : AppStorePushError.missingCredentials
        }
        return manager
    }

    /// Version id → version string, from what the sync stored.
    static func versions(of app: AppModel) -> [String: String] {
        var versions: [String: String] = [:]
        for version in (app.platformVersions ?? []) + (app.awaitingVersions ?? []) {
            if let id = version.id, let string = version.versionString, !string.isEmpty {
                versions[id] = string
            }
        }
        return versions
    }
}
