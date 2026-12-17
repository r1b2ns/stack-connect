import Foundation

// "Revenue alerts" (Settings › Push › App Store Connect): an app's App Store
// Server Notifications V2 go to a relay revenue hook (`/v1/revenue-hooks`),
// which turns them into alert pushes. StackConnect only ever fills empty
// URLs: an app already sending its notifications elsewhere (the developer's
// own server) is left alone. The hook URL is never logged nor shown.

// MARK: - Store

/// The apps with "Revenue alerts" on, kept in the App Group
/// (`AppStoreRevenueHookDirectory`) so the Notification Service Extension
/// can name the app of a revenue push.
@MainActor
protocol AppStoreRevenueHookStoring: AnyObject {
    func entries() async -> [AppStoreRevenueHookEntry]
    /// Inserts or replaces the entry of the same app (account + app id).
    func save(_ entry: AppStoreRevenueHookEntry) async
    func remove(hookId: String) async
}

@MainActor
final class AppStoreRevenueHookStore: AppStoreRevenueHookStoring {

    private let injectedDirectory: AppStoreRevenueHookDirectory?

    init(directory: AppStoreRevenueHookDirectory? = nil) {
        self.injectedDirectory = directory
    }

    /// Read late: the DEBUG fake data mode moves the directory at launch.
    private var directory: AppStoreRevenueHookDirectory { injectedDirectory ?? .shared }

    func entries() async -> [AppStoreRevenueHookEntry] {
        directory.allEntries()
    }

    func save(_ entry: AppStoreRevenueHookEntry) async {
        var entries = directory.allEntries()
        entries.removeAll { $0.hookId == entry.hookId || $0.appKey == entry.appKey }
        entries.append(entry)
        write(entries)
    }

    func remove(hookId: String) async {
        var entries = directory.allEntries()
        entries.removeAll { $0.hookId == hookId }
        write(entries)
    }

    private func write(_ entries: [AppStoreRevenueHookEntry]) {
        do {
            try directory.write(entries)
        } catch {
            Log.print.error("[RevenueAlerts] Hook directory not saved: \(error.localizedDescription, privacy: .public)")
        }
    }
}

// MARK: - Outcomes

/// What turning "Revenue alerts" on did.
enum AppStoreRevenueEnableOutcome: Equatable, Sendable {
    /// The app's URLs now point at the relay hook.
    case enabled(AppStoreRevenueHookEntry)
    /// The app already sends its server notifications to another URL:
    /// nothing changed.
    case urlInUse
}

/// What reading an app's URLs back says about its revenue hook.
enum AppStoreRevenueReconcileOutcome: Equatable, Sendable {
    /// One of the app's URLs is still the hook's.
    case on
    /// Neither is (changed in App Store Connect): the hook and the mapping
    /// are gone.
    case dropped
    /// The URLs couldn't be read: left as it is.
    case unknown
}

// MARK: - Service

@MainActor
protocol AppStoreRevenueAlertManaging: AnyObject {
    func entries() async -> [AppStoreRevenueHookEntry]
    /// Reads the app's URLs; only when both are empty, creates a relay
    /// revenue hook and sets it as the production and sandbox URLs (V2).
    /// The hook is deleted again when App Store Connect refuses the change.
    func enable(app: AppModel, account: AccountModel) async throws -> AppStoreRevenueEnableOutcome
    /// Clears the app's URLs that are still the hook's (never the
    /// developer's own), then deletes the relay hook and the mapping.
    /// Without `account` (or its key) only the relay hook goes.
    func disable(_ entry: AppStoreRevenueHookEntry, account: AccountModel?) async throws
    /// Reads the app's URLs back: when the hook's URL is no longer set (it
    /// was changed in App Store Connect), the hook and the mapping go.
    func reconcile(_ entry: AppStoreRevenueHookEntry, account: AccountModel) async -> AppStoreRevenueReconcileOutcome
    /// Every app of `account`, best effort (the account is being deleted).
    func removeAll(of account: AccountModel) async
}

@MainActor
final class AppStoreRevenueAlertService: AppStoreRevenueAlertManaging {

    static let shared = AppStoreRevenueAlertService()

    /// The App Store Server Notifications version the relay reads.
    static let notificationVersion = "V2"

    private let injectedRelay: (any PushRelayClienting)?
    private let injectedManagers: (any AppStoreWebhookManagerMaking)?
    private let injectedStore: AppStoreRevenueHookStoring?
    private let injectedAlerts: PushAlertTokenRefreshing?
    private let injectedStorage: PersistentStorable?
    private let keychain: KeyStorable
    private let now: () -> Date
    private let reRegistration = PushRelayReRegistrationRebuild()
    /// The relay's base URL, to recognise a revenue hook URL of ours whose
    /// hook is gone. Compared in code only: never logged nor shown.
    private let relayBaseURL: URL?

    init(
        relay: (any PushRelayClienting)? = nil,
        managers: (any AppStoreWebhookManagerMaking)? = nil,
        store: AppStoreRevenueHookStoring? = nil,
        alerts: PushAlertTokenRefreshing? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        now: @escaping () -> Date = { Date() },
        relayBaseURL: URL? = PushRelayConfiguration.baseURL,
        storage: PersistentStorable? = nil
    ) {
        self.injectedStorage = storage
        self.injectedRelay = relay
        self.injectedManagers = managers
        self.injectedStore = store
        self.injectedAlerts = alerts
        self.keychain = keychain
        self.now = now
        self.relayBaseURL = relayBaseURL
    }

    /// Read late: the DEBUG fake data mode swaps the backends at launch.
    private var relay: any PushRelayClienting { injectedRelay ?? BackendEnvironment.pushRelay }
    private var managers: any AppStoreWebhookManagerMaking { injectedManagers ?? BackendEnvironment.appStoreWebhooks }
    private lazy var store: AppStoreRevenueHookStoring = injectedStore ?? AppStoreRevenueHookStore()
    private var alerts: PushAlertTokenRefreshing { injectedAlerts ?? PushAlertTokenController.shared }
    private var storage: PersistentStorable { injectedStorage ?? SwiftDataStorable.shared }

    func entries() async -> [AppStoreRevenueHookEntry] {
        await store.entries()
    }

    // MARK: - Enable

    func enable(app: AppModel, account: AccountModel) async throws -> AppStoreRevenueEnableOutcome {
        guard account.origin == .created else { throw AppStorePushError.importedAccount }
        let manager = try makeManager(for: account)
        do {
            let urls = try await manager.serverNotificationURLs(appId: app.id)
            if !urls.areBothURLsEmpty {
                if let adopted = try await adoptOwnHook(urls: urls, app: app, account: account) {
                    return .enabled(adopted)
                }
                guard Self.holdsOnlyRelayRevenueHookURLs(urls, relayBaseURL: relayBaseURL) else {
                    Log.print.info("[RevenueAlerts] The app already has a server notification URL: left as it is")
                    return .urlInUse
                }
                // A StackConnect hook that is gone (the relay deletes the
                // hooks of owners without a reachable device): ours to replace.
                Log.print.info("[RevenueAlerts] The app's URL is a StackConnect revenue hook that is gone: replaced")
            }
            try await relay.ensureRegistered(pushToStartToken: nil)
            let hook = try await relay.createRevenueHook()
            do {
                try await setURLs(to: hook.url, appId: app.id, manager: manager)
            } catch {
                // No orphan: the hook has no app behind it.
                try? await relay.deleteRevenueHook(id: hook.hookId)
                throw error
            }
            let entry = AppStoreRevenueHookEntry(hookId: hook.hookId, accountId: account.id, appId: app.id,
                                                 appName: app.name, url: hook.url, enabledAt: now())
            await store.save(entry)
            await alerts.refresh()
            Log.print.info("[RevenueAlerts] Revenue alerts on")
            return .enabled(entry)
        } catch {
            let mapped = AppStorePushError.from(error)
            Log.print.error("[RevenueAlerts] Revenue alerts not turned on: \(mapped.analyticsCategory.rawValue, privacy: .public)")
            throw mapped
        }
    }

    /// A URL that is one of this owner's relay revenue hooks (the mapping
    /// was lost: a reinstall) is taken back instead of being refused.
    private func adoptOwnHook(urls: AppStoreServerNotificationURLs, app: AppModel,
                              account: AccountModel) async throws -> AppStoreRevenueHookEntry? {
        guard relay.isRegistered, let hooks = try? await relay.revenueHooks() else { return nil }
        let current = Set([urls.productionUrl, urls.sandboxUrl].compactMap { $0 })
        guard let hook = hooks.first(where: { current.contains($0.url) }) else { return nil }
        let entry = AppStoreRevenueHookEntry(hookId: hook.hookId, accountId: account.id, appId: app.id,
                                             appName: app.name, url: hook.url, enabledAt: now())
        await store.save(entry)
        await alerts.refresh()
        Log.print.info("[RevenueAlerts] This device's revenue hook was already set: taken back")
        return entry
    }

    /// Every URL set on the app is a relay revenue hook URL
    /// (`<relay base URL>/assn/<id>`, same scheme, host and port), and at
    /// least one is set. `false` without a relay base URL, and for any URL
    /// of another host: those are the developer's.
    static func holdsOnlyRelayRevenueHookURLs(_ urls: AppStoreServerNotificationURLs, relayBaseURL: URL?) -> Bool {
        let set = [urls.productionUrl, urls.sandboxUrl].filter { !AppStoreServerNotificationURLs.isBlank($0) }
        guard !set.isEmpty else { return false }
        return set.allSatisfy { isRelayRevenueHookURL($0, relayBaseURL: relayBaseURL) }
    }

    /// `value` is `<relay base URL>/assn/<id>`.
    static func isRelayRevenueHookURL(_ value: String?, relayBaseURL: URL?) -> Bool {
        guard let relayBaseURL, let relayHost = relayBaseURL.host?.lowercased(), !relayHost.isEmpty,
              let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              let components = URLComponents(string: trimmed),
              components.host?.lowercased() == relayHost,
              components.scheme?.lowercased() == (relayBaseURL.scheme?.lowercased() ?? "https"),
              components.port == relayBaseURL.port,
              components.user == nil, components.query == nil, components.fragment == nil else { return false }
        let basePath = relayBaseURL.path.hasSuffix("/") ? String(relayBaseURL.path.dropLast()) : relayBaseURL.path
        let prefix = basePath + "/assn/"
        guard components.path.hasPrefix(prefix) else { return false }
        let id = components.path.dropFirst(prefix.count)
        return !id.isEmpty && !id.contains("/")
    }

    /// Both URLs to `url`, both versions V2. D13: after a 5xx the URLs are
    /// read back; both set to `url` means the change went through.
    private func setURLs(to url: String, appId: String, manager: any AppStoreWebhookManaging) async throws {
        let changes = AppStoreServerNotificationURLChanges(
            productionUrl: .set(url), productionVersion: .set(Self.notificationVersion),
            sandboxUrl: .set(url), sandboxVersion: .set(Self.notificationVersion)
        )
        do {
            _ = try await manager.updateServerNotificationURLs(appId: appId, changes: changes)
        } catch let error as AppStoreWebhookError where error.isServerError {
            Log.print.notice("[RevenueAlerts] URL change answered 5xx: reading back")
            if let applied = try? await manager.serverNotificationURLs(appId: appId),
               applied.productionUrl == url, applied.sandboxUrl == url {
                return
            }
            throw error
        }
    }

    // MARK: - Disable

    func disable(_ entry: AppStoreRevenueHookEntry, account: AccountModel?) async throws {
        if let account, let manager = try? makeManager(for: account) {
            do {
                try await clearOwnURLs(of: entry, manager: manager)
            } catch AppStoreWebhookError.notFound {
                // The app is gone.
            } catch {
                let mapped = AppStorePushError.from(error)
                // Retry App Store Connect when it didn't answer; URLs the key
                // can no longer change stay, pointing at a hook the relay
                // forgets below (refused there).
                if mapped.isRetryable {
                    Log.print.error("[RevenueAlerts] URLs not cleared: \(mapped.analyticsCategory.rawValue, privacy: .public)")
                    throw mapped
                }
                Log.print.notice("[RevenueAlerts] URLs left on App Store Connect: \(mapped.analyticsCategory.rawValue, privacy: .public)")
            }
        }
        try await deleteRelayHook(entry)
        await store.remove(hookId: entry.hookId)
        await alerts.refresh()
        Log.print.info("[RevenueAlerts] Revenue alerts off")
    }

    /// Only the fields still holding the hook's URL (and their version).
    private func clearOwnURLs(of entry: AppStoreRevenueHookEntry, manager: any AppStoreWebhookManaging) async throws {
        let urls = try await manager.serverNotificationURLs(appId: entry.appId)
        var changes = AppStoreServerNotificationURLChanges()
        if urls.productionUrl == entry.url {
            changes.productionUrl = .clear
            changes.productionVersion = .clear
        }
        if urls.sandboxUrl == entry.url {
            changes.sandboxUrl = .clear
            changes.sandboxVersion = .clear
        }
        guard !changes.isEmpty else { return }
        _ = try await manager.updateServerNotificationURLs(appId: entry.appId, changes: changes)
    }

    /// Already gone counts as deleted.
    private func deleteRelayHook(_ entry: AppStoreRevenueHookEntry) async throws {
        do {
            try await relay.deleteRevenueHook(id: entry.hookId)
        } catch PushRelayError.notFound, PushRelayError.notRegistered, PushRelayError.unauthorized {
            // Already gone.
        } catch {
            throw AppStorePushError.from(error)
        }
    }

    // MARK: - Reconcile

    func reconcile(_ entry: AppStoreRevenueHookEntry, account: AccountModel) async -> AppStoreRevenueReconcileOutcome {
        guard let manager = try? makeManager(for: account) else { return .unknown }
        let urls: AppStoreServerNotificationURLs
        do {
            urls = try await manager.serverNotificationURLs(appId: entry.appId)
        } catch {
            Log.print.notice("[RevenueAlerts] URLs not read: \(AppStorePushError.from(error).analyticsCategory.rawValue, privacy: .public)")
            return .unknown
        }
        if urls.productionUrl == entry.url || urls.sandboxUrl == entry.url { return .on }
        Log.print.info("[RevenueAlerts] The hook's URL was changed in App Store Connect: revenue alerts off")
        do {
            try await deleteRelayHook(entry)
        } catch {
            // The relay hook stays until the next turn-off; nothing reaches
            // it any more.
            Log.print.notice("[RevenueAlerts] Relay hook not deleted: \(AppStorePushError.from(error).analyticsCategory.rawValue, privacy: .public)")
        }
        await store.remove(hookId: entry.hookId)
        await alerts.refresh()
        return .dropped
    }

    // MARK: - Re-registration

    /// Called once at launch: every `.pushRelayDeviceReRegistered` runs
    /// `rebuildHooksAfterReRegistration()`.
    func startObservingRelayReRegistration(center: NotificationCenter = .default) {
        reRegistration.observe(center: center) { [weak self] in await self?.rebuildEveryHook() }
    }

    /// The relay registered the device again (it no longer knew it): every
    /// app's revenue hook went with the old owner. Each app whose account is
    /// still stored gets a new relay revenue hook, and the App Store Server
    /// Notifications URLs that still held ours (the stored URL, or any relay
    /// revenue hook URL) are set to it through the API: nothing for the
    /// user to paste. URLs the developer set meanwhile are never touched:
    /// with none of ours left, the mapping goes (as `reconcile` does).
    /// Best effort: an app that fails keeps its row (turning it off and on
    /// again repairs it).
    func rebuildHooksAfterReRegistration() async {
        await reRegistration.run { [weak self] in await self?.rebuildEveryHook() }
    }

    private func rebuildEveryHook() async {
        let entries = await store.entries()
        guard !entries.isEmpty else { return }
        var rebuilt = 0
        for entry in entries {
            guard let account = (try? await storage.fetch(AccountModel.self, id: entry.accountId)) ?? nil else { continue }
            do {
                if try await rebuild(entry, account: account) { rebuilt += 1 }
            } catch {
                Log.print.error("[RevenueAlerts] Revenue hook not rebuilt: \(AppStorePushError.from(error).analyticsCategory.rawValue, privacy: .public)")
            }
        }
        Log.print.info("[RevenueAlerts] Revenue hooks rebuilt after re-registration: \(rebuilt, privacy: .public) of \(entries.count, privacy: .public)")
        await alerts.refresh()
    }

    /// `true` when `entry` now has a new relay hook; `false` when the app's
    /// URLs are no longer ours (the mapping went).
    private func rebuild(_ entry: AppStoreRevenueHookEntry, account: AccountModel) async throws -> Bool {
        let manager = try makeManager(for: account)
        let urls = try await manager.serverNotificationURLs(appId: entry.appId)
        let ownsProduction = isOurs(urls.productionUrl, entry: entry)
        let ownsSandbox = isOurs(urls.sandboxUrl, entry: entry)
        guard ownsProduction || ownsSandbox else {
            Log.print.info("[RevenueAlerts] The app's URLs changed in App Store Connect: revenue alerts off")
            await store.remove(hookId: entry.hookId)
            return false
        }
        try await relay.ensureRegistered(pushToStartToken: nil)
        let hook = try await relay.createRevenueHook()
        var changes = AppStoreServerNotificationURLChanges()
        if ownsProduction {
            changes.productionUrl = .set(hook.url)
            changes.productionVersion = .set(Self.notificationVersion)
        }
        if ownsSandbox {
            changes.sandboxUrl = .set(hook.url)
            changes.sandboxVersion = .set(Self.notificationVersion)
        }
        do {
            do {
                _ = try await manager.updateServerNotificationURLs(appId: entry.appId, changes: changes)
            } catch let error as AppStoreWebhookError where error.isServerError {
                // D13: the change may have gone through.
                let applied = try? await manager.serverNotificationURLs(appId: entry.appId)
                guard applied?.productionUrl == hook.url || applied?.sandboxUrl == hook.url else { throw error }
            }
        } catch {
            // No orphan: the hook has no app behind it.
            try? await relay.deleteRevenueHook(id: hook.hookId)
            throw error
        }
        await store.remove(hookId: entry.hookId)
        await store.save(AppStoreRevenueHookEntry(hookId: hook.hookId, accountId: entry.accountId, appId: entry.appId,
                                                  appName: entry.appName, url: hook.url, enabledAt: entry.enabledAt))
        return true
    }

    /// The stored hook URL, or another relay revenue hook URL.
    private func isOurs(_ value: String?, entry: AppStoreRevenueHookEntry) -> Bool {
        guard !AppStoreServerNotificationURLs.isBlank(value) else { return false }
        return value == entry.url || Self.isRelayRevenueHookURL(value, relayBaseURL: relayBaseURL)
    }

    // MARK: - Account deletion

    func removeAll(of account: AccountModel) async {
        let owned = await store.entries().filter { $0.accountId == account.id }
        guard !owned.isEmpty else { return }
        for entry in owned {
            do {
                try await disable(entry, account: account)
            } catch {
                Log.print.error("[RevenueAlerts] Revenue hook of a deleted account not removed: \(AppStorePushError.from(error).analyticsCategory.rawValue, privacy: .public)")
                // Gone with the account either way.
                await store.remove(hookId: entry.hookId)
            }
        }
        await alerts.refresh()
    }

    // MARK: - Private

    private func makeManager(for account: AccountModel) throws -> any AppStoreWebhookManaging {
        guard let manager = managers.makeManager(for: account, keychain: keychain) else {
            throw account.isAppleIdSession ? AppStorePushError.apiKeyRequired : AppStorePushError.missingCredentials
        }
        return manager
    }
}
