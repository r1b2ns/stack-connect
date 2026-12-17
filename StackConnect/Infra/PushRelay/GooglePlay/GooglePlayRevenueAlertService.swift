import Foundation

// Google Play "Revenue alerts" (Settings › Push › Google Play): an
// account's Real-time developer notifications (RTDN) reach the relay
// through a Cloud Pub/Sub push subscription the app creates in the
// account's own Google Cloud project, with its service account key (plan
// `push-subscription.md`, "Phase 5 contract: Google Play revenue alerts").
// The relay turns them into alert pushes like the App Store revenue alerts.
//
// The push is authenticated by the secret in the hook URL (`?token=`), not
// OIDC: an OIDC push needs Service Account User (`actAs`) on the push
// account, which Pub/Sub Admin does not grant. The URL is used once, for the
// subscription: never stored, logged nor shown (the relay hands it back on
// every registration).

// MARK: - Store

/// The accounts with Google Play "Revenue alerts" on, kept in the App Group
/// (`GooglePlayRevenueHookDirectory`) so the Notification Service Extension
/// can name the app of a revenue push.
@MainActor
protocol GooglePlayRevenueHookStoring: AnyObject {
    func entries() async -> [GooglePlayRevenueHookEntry]
    /// Inserts or replaces the entry of the same account.
    func save(_ entry: GooglePlayRevenueHookEntry) async
    func remove(hookId: String) async
}

@MainActor
final class GooglePlayRevenueHookStore: GooglePlayRevenueHookStoring {

    private let injectedDirectory: GooglePlayRevenueHookDirectory?

    init(directory: GooglePlayRevenueHookDirectory? = nil) {
        self.injectedDirectory = directory
    }

    /// Read late: the DEBUG fake data mode moves the directory at launch.
    private var directory: GooglePlayRevenueHookDirectory { injectedDirectory ?? .shared }

    func entries() async -> [GooglePlayRevenueHookEntry] {
        directory.allEntries()
    }

    func save(_ entry: GooglePlayRevenueHookEntry) async {
        var entries = directory.allEntries()
        entries.removeAll { $0.hookId == entry.hookId || $0.accountId == entry.accountId }
        entries.append(entry)
        write(entries)
    }

    func remove(hookId: String) async {
        var entries = directory.allEntries()
        entries.removeAll { $0.hookId == hookId }
        write(entries)
    }

    private func write(_ entries: [GooglePlayRevenueHookEntry]) {
        do {
            try directory.write(entries)
        } catch {
            Log.print.error("[PlayRevenueAlerts] Hook directory not saved: \(error.localizedDescription, privacy: .public)")
        }
    }
}

// MARK: - Errors

/// Why turning Google Play revenue alerts on or off failed.
enum GooglePlayRevenueAlertError: Error, Equatable, Sendable {
    /// D7, like App Store Connect: an imported account shares its key with
    /// the team.
    case importedAccount
    /// No app of the account is stored yet (the relay needs 1 to 50).
    case noApps
    case pubSub(GooglePubSubError)
    case relay(PushRelayError)

    static func from(_ error: Error) -> GooglePlayRevenueAlertError {
        switch error {
        case let error as GooglePlayRevenueAlertError: return error
        case let error as GooglePubSubError:           return .pubSub(error)
        case let error as PushRelayError:              return .relay(error)
        default:                                       return .relay(PushRelayError.from(error))
        }
    }

    var isRetryable: Bool {
        switch self {
        case .pubSub(let error): return error.isRetryable
        case .relay(let error):  return error.isRetryable
        case .importedAccount, .noApps: return false
        }
    }

    var analyticsCategory: AnalyticsErrorCategory {
        switch self {
        case .importedAccount, .noApps: return .validation
        case .pubSub(let error):        return error.analyticsCategory
        case .relay(let error):         return AppStorePushError.relay(error).analyticsCategory
        }
    }

    /// Fixed, non-identifying value for logs.
    var category: String {
        switch self {
        case .importedAccount:   return "imported_account"
        case .noApps:            return "no_apps"
        case .pubSub(let error): return "pubsub_\(error.category)"
        case .relay(let error):  return "relay_\(error.category)"
        }
    }

    var message: String {
        switch self {
        case .importedAccount:
            return String(localized: "Revenue alerts work only with accounts you added on this device.",
                          comment: "Settings › Push › Google Play: why an imported account can't turn on revenue alerts.")
        case .noApps:
            return String(localized: "No apps yet. They show here after the next sync.",
                          comment: "Settings › Push › App Store Connect: an account with no stored app.")
        case .pubSub(let error):
            return error.message
        case .relay(.rejected(statusCode: 409)):
            return String(localized: "Revenue alerts are on for 20 apps, the most allowed. Turn one off, then try again.",
                          comment: "Settings › Push › App Store Connect: the push service refused a 21st revenue hook.")
        case .relay(let error):
            return CIWebhookError.relay(error).message
        }
    }
}

// MARK: - Test notification

/// How waiting for Play Console's test notification ended.
enum GooglePlayRevenueTestOutcome: Equatable, Sendable {
    /// The relay recorded a test newer than the one seen before.
    case received(GooglePlayRevenueHookEntry)
    /// Nothing within the wait (3 min).
    case timedOut
    /// The status can't be read (the hook is gone, the device unknown).
    case failed(GooglePlayRevenueAlertError)
    /// The screen went away.
    case cancelled
}

// MARK: - Service

@MainActor
protocol GooglePlayRevenueAlertManaging: AnyObject {
    func entries() async -> [GooglePlayRevenueHookEntry]
    /// In order: the relay hook (with `apps` and `categories`), the topic
    /// (reused when it exists), Google Play's Publisher grant on it, then
    /// the push subscription to the hook. When a step after the relay hook
    /// fails, the hook is deleted again (the topic and the grant stay: they
    /// harm nothing and may serve other tools).
    func enable(account: AccountModel, apps: [GooglePlayRevenueHookApp],
                categories: [GooglePlayRevenueCategory: Bool]) async throws -> GooglePlayRevenueHookEntry
    /// The push subscription, then the relay hook, then the entry. The
    /// topic stays. Without `account` (or its key) only the relay hook goes.
    func disable(_ entry: GooglePlayRevenueHookEntry, account: AccountModel?) async throws
    /// `PATCH` of the hook's categories (merged on the relay).
    func updateCategories(_ changes: [GooglePlayRevenueCategory: Bool],
                          of entry: GooglePlayRevenueHookEntry) async throws -> GooglePlayRevenueHookEntry
    /// Polls the hook's status every `pollInterval` for up to `pollTimeout`
    /// until the relay records a test newer than `entry.lastTestAt`.
    func waitForTest(_ entry: GooglePlayRevenueHookEntry) async -> GooglePlayRevenueTestOutcome
    /// Every hook of `account`, best effort (the account is being deleted).
    /// Reports the hooks it tried to remove and those it couldn't.
    @discardableResult
    func removeAll(of account: AccountModel) async -> PushHookRemovalReport
}

@MainActor
final class GooglePlayRevenueAlertService: GooglePlayRevenueAlertManaging {

    static let shared = GooglePlayRevenueAlertService()

    /// `shared`, except in a unit-test host: `AccountCascadeDeleter`'s
    /// default.
    static var forAccountDeletion: (any GooglePlayRevenueAlertManaging)? { isUnitTestHost ? nil : shared }

    private static var isUnitTestHost: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    /// The relay takes 1 to 50 apps per hook.
    static let maxApps = 50

    private let injectedRelay: (any PushRelayClienting)?
    private let injectedPubSub: (any GooglePubSubSessionMaking)?
    private let injectedStore: GooglePlayRevenueHookStoring?
    private let injectedAlerts: PushAlertTokenRefreshing?
    private let injectedStorage: PersistentStorable?
    private let keychain: KeyStorable
    private let now: () -> Date
    private let reRegistration = PushRelayReRegistrationRebuild()
    private let sleep: @Sendable (Duration) async throws -> Void
    let pollInterval: Duration
    let pollTimeout: Duration

    init(
        relay: (any PushRelayClienting)? = nil,
        pubSub: (any GooglePubSubSessionMaking)? = nil,
        store: GooglePlayRevenueHookStoring? = nil,
        alerts: PushAlertTokenRefreshing? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        now: @escaping () -> Date = { Date() },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        pollInterval: Duration = .seconds(3),
        pollTimeout: Duration = .seconds(180),
        storage: PersistentStorable? = nil
    ) {
        self.injectedStorage = storage
        self.injectedRelay = relay
        self.injectedPubSub = pubSub
        self.injectedStore = store
        self.injectedAlerts = alerts
        self.keychain = keychain
        self.now = now
        self.sleep = sleep
        self.pollInterval = pollInterval
        self.pollTimeout = pollTimeout
    }

    /// Read late: the DEBUG fake data mode swaps the backends at launch.
    private var relay: any PushRelayClienting { injectedRelay ?? BackendEnvironment.pushRelay }
    private var pubSub: any GooglePubSubSessionMaking { injectedPubSub ?? BackendEnvironment.googlePubSub }
    private lazy var store: GooglePlayRevenueHookStoring = injectedStore ?? GooglePlayRevenueHookStore()
    private var alerts: PushAlertTokenRefreshing { injectedAlerts ?? PushAlertTokenController.shared }
    private var storage: PersistentStorable { injectedStorage ?? SwiftDataStorable.shared }

    func entries() async -> [GooglePlayRevenueHookEntry] {
        await store.entries()
    }

    // MARK: - Enable

    func enable(account: AccountModel, apps: [GooglePlayRevenueHookApp],
                categories: [GooglePlayRevenueCategory: Bool]) async throws -> GooglePlayRevenueHookEntry {
        do {
            guard account.origin == .created else { throw GooglePlayRevenueAlertError.importedAccount }
            let apps = Array(Self.unique(apps).prefix(Self.maxApps))
            guard !apps.isEmpty else { throw GooglePlayRevenueAlertError.noApps }
            // Local, before any call: a Google sign-in account or a key
            // without a project fails here.
            let session = try pubSub.makeSession(for: account, keychain: keychain)

            // 1. The relay hook (an upsert per account).
            try await relay.ensureRegistered(pushToStartToken: nil)
            let request = PushRelayGooglePlayHookRequest(
                accountId: account.id,
                apps: apps.map { PushRelayGooglePlayHookApp(packageName: $0.packageName) },
                categories: Self.wire(categories)
            )
            let hook = try await relay.registerGooglePlayRevenueHook(request)
            guard let endpoint = hook.url, !endpoint.isEmpty else {
                await rollBack(hook)
                throw GooglePlayRevenueAlertError.relay(.invalidResponse)
            }
            let subscriptionId = GooglePlayRevenueHookEntry.subscriptionId(hookId: hook.hookId)
            do {
                // 2. The topic (reused when it exists).
                try await session.client.createTopic(projectId: session.projectId, topicId: GooglePlayRevenueHookEntry.topicId)
                // 3. Google Play may publish to it.
                try await session.client.grantPublisher(projectId: session.projectId, topicId: GooglePlayRevenueHookEntry.topicId,
                                                        member: GooglePubSubClient.playPublisher)
                // 4. The push subscription to the hook.
                try await session.client.upsertPushSubscription(projectId: session.projectId, subscriptionId: subscriptionId,
                                                                topicId: GooglePlayRevenueHookEntry.topicId, pushEndpoint: endpoint)
            } catch {
                // No orphan hook on the relay. The topic and its grant
                // stay: they cost nothing and other tools may use them.
                await rollBack(hook)
                throw error
            }
            let entry = GooglePlayRevenueHookEntry(
                hookId: hook.hookId, accountId: account.id, projectId: session.projectId, subscriptionId: subscriptionId,
                apps: apps, categories: hook.categories.isEmpty ? Self.wire(categories) ?? [:] : hook.categories,
                enabledAt: now(), testReceived: hook.testReceived, lastTestAt: hook.lastTestAt
            )
            await store.save(entry)
            await alerts.refresh()
            Log.print.info("[PlayRevenueAlerts] Revenue alerts on (\(apps.count) apps)")
            return entry
        } catch {
            let mapped = GooglePlayRevenueAlertError.from(error)
            Log.print.error("[PlayRevenueAlerts] Revenue alerts not turned on: \(mapped.category, privacy: .public)")
            throw mapped
        }
    }

    private func rollBack(_ hook: PushRelayGooglePlayHook) async {
        do {
            try await relay.deleteRevenueHook(id: hook.hookId)
            Log.print.info("[PlayRevenueAlerts] Relay hook deleted after a failed setup")
        } catch {
            // The relay's daily cleanup removes hooks nothing reaches.
            Log.print.notice("[PlayRevenueAlerts] Relay hook not deleted after a failed setup: \(PushRelayError.from(error).category, privacy: .public)")
        }
    }

    // MARK: - Disable

    func disable(_ entry: GooglePlayRevenueHookEntry, account: AccountModel?) async throws {
        if let account, let session = try? pubSub.makeSession(for: account, keychain: keychain) {
            do {
                try await session.client.deleteSubscription(projectId: entry.projectId, subscriptionId: entry.subscriptionId)
            } catch {
                let mapped = GooglePubSubError.from(error)
                // Retry when Google didn't answer; a subscription the key can
                // no longer delete stays, pushing to a hook the relay forgets
                // below (refused there).
                if mapped.isRetryable {
                    Log.print.error("[PlayRevenueAlerts] Subscription not deleted: \(mapped.category, privacy: .public)")
                    throw GooglePlayRevenueAlertError.pubSub(mapped)
                }
                Log.print.notice("[PlayRevenueAlerts] Subscription left in Google Cloud: \(mapped.category, privacy: .public)")
            }
        }
        // The topic stays on purpose: Play Console still points at it, and
        // other tools (or a later turn-on) may read it.
        do {
            try await relay.deleteRevenueHook(id: entry.hookId)
        } catch PushRelayError.notFound, PushRelayError.notRegistered, PushRelayError.unauthorized {
            // Already gone.
        } catch {
            let mapped = GooglePlayRevenueAlertError.from(error)
            Log.print.error("[PlayRevenueAlerts] Relay hook not deleted: \(mapped.category, privacy: .public)")
            throw mapped
        }
        await store.remove(hookId: entry.hookId)
        await alerts.refresh()
        Log.print.info("[PlayRevenueAlerts] Revenue alerts off")
    }

    // MARK: - Categories

    func updateCategories(_ changes: [GooglePlayRevenueCategory: Bool],
                          of entry: GooglePlayRevenueHookEntry) async throws -> GooglePlayRevenueHookEntry {
        do {
            let hook = try await relay.updateGooglePlayRevenueHook(id: entry.hookId,
                                                                   PushRelayGooglePlayHookChanges(categories: Self.wire(changes)))
            var updated = entry
            if hook.categories.isEmpty {
                updated.categories.merge(Self.wire(changes) ?? [:]) { _, new in new }
            } else {
                updated.categories = hook.categories
            }
            await store.save(updated)
            return updated
        } catch {
            let mapped = GooglePlayRevenueAlertError.from(error)
            Log.print.error("[PlayRevenueAlerts] Categories not saved: \(mapped.category, privacy: .public)")
            throw mapped
        }
    }

    // MARK: - Test notification

    func waitForTest(_ entry: GooglePlayRevenueHookEntry) async -> GooglePlayRevenueTestOutcome {
        let attempts = max(1, Int(pollTimeout / pollInterval))
        for attempt in 0..<attempts {
            if Task.isCancelled { return .cancelled }
            do {
                let hook = try await relay.googlePlayRevenueHook(id: entry.hookId)
                if Self.isNewTest(hook, since: entry.lastTestAt) {
                    var updated = entry
                    updated.testReceived = true
                    updated.lastTestAt = hook.lastTestAt
                    await store.save(updated)
                    Log.print.info("[PlayRevenueAlerts] Test notification received")
                    return .received(updated)
                }
            } catch {
                let mapped = PushRelayError.from(error)
                // A missed read is tried again on the next tick.
                if !mapped.isRetryable {
                    Log.print.error("[PlayRevenueAlerts] Status not read: \(mapped.category, privacy: .public)")
                    return .failed(.relay(mapped))
                }
            }
            guard attempt < attempts - 1 else { break }
            do {
                try await sleep(pollInterval)
            } catch {
                return .cancelled
            }
        }
        Log.print.notice("[PlayRevenueAlerts] No test notification in time")
        return .timedOut
    }

    /// `testReceived` and a `lastTestAt` newer than the one seen before.
    static func isNewTest(_ hook: PushRelayGooglePlayHook, since: Double?) -> Bool {
        guard hook.testReceived, let lastTestAt = hook.lastTestAt else { return false }
        guard let since else { return true }
        return lastTestAt > since
    }

    // MARK: - Re-registration

    /// Called once at launch: every `.pushRelayDeviceReRegistered` runs
    /// `rebuildHooksAfterReRegistration()`.
    func startObservingRelayReRegistration(center: NotificationCenter = .default) {
        reRegistration.observe(center: center) { [weak self] in await self?.rebuildEveryHook() }
    }

    /// The relay registered the device again (it no longer knew it): every
    /// account's revenue hook went with the old owner. Each account still
    /// stored gets its hook again (the upsert, with its apps and
    /// categories) and a push subscription to the new URL in its Google
    /// Cloud project; the old hook's subscription is deleted. Play Console
    /// keeps publishing to the same topic: nothing for the user to do. The
    /// test notification already received stays received. Best effort: an
    /// account that fails keeps its row (turning it off and on again
    /// repairs it).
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
                try await rebuild(entry, account: account)
                rebuilt += 1
            } catch {
                Log.print.error("[PlayRevenueAlerts] Revenue hook not rebuilt: \(GooglePlayRevenueAlertError.from(error).category, privacy: .public)")
            }
        }
        Log.print.info("[PlayRevenueAlerts] Revenue hooks rebuilt after re-registration: \(rebuilt, privacy: .public) of \(entries.count, privacy: .public)")
        await alerts.refresh()
    }

    private func rebuild(_ entry: GooglePlayRevenueHookEntry, account: AccountModel) async throws {
        let session = try pubSub.makeSession(for: account, keychain: keychain)
        try await relay.ensureRegistered(pushToStartToken: nil)
        let request = PushRelayGooglePlayHookRequest(
            accountId: entry.accountId,
            apps: entry.apps.map { PushRelayGooglePlayHookApp(packageName: $0.packageName) },
            categories: entry.categories.isEmpty ? nil : entry.categories
        )
        let hook = try await relay.registerGooglePlayRevenueHook(request)
        guard let endpoint = hook.url, !endpoint.isEmpty else {
            await rollBack(hook)
            throw GooglePlayRevenueAlertError.relay(.invalidResponse)
        }
        let subscriptionId = GooglePlayRevenueHookEntry.subscriptionId(hookId: hook.hookId)
        do {
            try await session.client.upsertPushSubscription(projectId: entry.projectId, subscriptionId: subscriptionId,
                                                            topicId: GooglePlayRevenueHookEntry.topicId, pushEndpoint: endpoint)
        } catch {
            await rollBack(hook)
            throw error
        }
        if subscriptionId != entry.subscriptionId {
            do {
                try await session.client.deleteSubscription(projectId: entry.projectId, subscriptionId: entry.subscriptionId)
            } catch {
                // It pushes to a dead hook: harmless, and the next turn-off tries again.
                Log.print.notice("[PlayRevenueAlerts] Old subscription left in Google Cloud: \(GooglePubSubError.from(error).category, privacy: .public)")
            }
        }
        await store.remove(hookId: entry.hookId)
        await store.save(GooglePlayRevenueHookEntry(
            hookId: hook.hookId, accountId: entry.accountId, projectId: entry.projectId, subscriptionId: subscriptionId,
            apps: entry.apps, categories: hook.categories.isEmpty ? entry.categories : hook.categories,
            enabledAt: entry.enabledAt, testReceived: entry.testReceived, lastTestAt: entry.lastTestAt
        ))
    }

    // MARK: - Account deletion

    @discardableResult
    func removeAll(of account: AccountModel) async -> PushHookRemovalReport {
        let owned = await store.entries().filter { $0.accountId == account.id }
        guard !owned.isEmpty else { return .none }
        var leftovers: [AccountDeletionLeftover] = []
        for entry in owned {
            do {
                try await disable(entry, account: account)
            } catch {
                Log.print.error("[PlayRevenueAlerts] Hook of a deleted account not removed: \(GooglePlayRevenueAlertError.from(error).category, privacy: .public)")
                leftovers.append(AccountDeletionLeftover(name: account.name, settingsURL: nil, isDisconnected: false, itemId: entry.hookId))
                // Gone with the account either way.
                await store.remove(hookId: entry.hookId)
            }
        }
        await alerts.refresh()
        return PushHookRemovalReport(total: owned.count, leftovers: leftovers)
    }

    // MARK: - Private

    private static func unique(_ apps: [GooglePlayRevenueHookApp]) -> [GooglePlayRevenueHookApp] {
        var seen = Set<String>()
        return apps.filter { seen.insert($0.packageName).inserted }
    }

    /// `nil` for no change.
    static func wire(_ categories: [GooglePlayRevenueCategory: Bool]) -> [String: Bool]? {
        guard !categories.isEmpty else { return nil }
        return Dictionary(uniqueKeysWithValues: categories.map { ($0.key.rawValue, $0.value) })
    }
}
