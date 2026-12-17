import Foundation

// MARK: - Hook store

/// The App Store Connect apps turned on, kept in the App Group
/// (`AppStoreHookDirectory`) so the Notification Service Extension and the
/// widget extension can resolve a hook id (D3).
@MainActor
protocol AppStoreHookStoring: AnyObject {
    func entries() async -> [AppStoreHookEntry]
    /// Inserts or replaces the entry of the same app (account + app id).
    func save(_ entry: AppStoreHookEntry) async
    func remove(hookId: String) async
}

@MainActor
final class AppStoreHookStore: AppStoreHookStoring {

    private let injectedDirectory: AppStoreHookDirectory?

    init(directory: AppStoreHookDirectory? = nil) {
        self.injectedDirectory = directory
    }

    /// Read late: the DEBUG fake data mode moves the directory at launch.
    private var directory: AppStoreHookDirectory { injectedDirectory ?? .shared }

    func entries() async -> [AppStoreHookEntry] {
        directory.allEntries()
    }

    func save(_ entry: AppStoreHookEntry) async {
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

    private func write(_ entries: [AppStoreHookEntry]) {
        do {
            try directory.write(entries)
        } catch {
            Log.print.error("[AppStorePush] Hook directory not saved: \(error.localizedDescription, privacy: .public)")
        }
    }
}

// MARK: - Delivery recovery state (D12)

/// Which failed deliveries were already resent, and when each hook was last
/// checked. Its type name is the SwiftData row's type key: never rename it
/// once shipped.
struct AppStoreDeliveryRecoveryRecord: Codable, Equatable, Sendable {
    var lastCheckedAt: [String: Date] = [:]
    var resent: [String: [String]] = [:]
}

// MARK: - Service

/// Turns App Store Connect apps on and off for alert pushes and the app
/// review Live Activity (Settings › Push › App Store Connect): the webhooks (`AppStoreWebhookRegistering`), the
/// directory kept in the App Group (`AppStoreHookStoring`) and the token
/// forwarding, which starts with the first app.
@MainActor
protocol AppStorePushManaging: AnyObject {
    func entries() async -> [AppStoreHookEntry]
    func enable(app: AppModel, account: AccountModel) async throws -> AppStoreHookEntry
    func disable(_ entry: AppStoreHookEntry, account: AccountModel?) async throws
    /// "Recreate": `entry`'s webhook was deleted in App Store Connect. Its
    /// leftovers go, best effort (the webhook, already gone, and its relay
    /// hook), then the app is turned on again (a new webhook and relay hook):
    /// the new entry replaces `entry`. When that fails `entry` stays, so
    /// Recreate can run again.
    func recreate(_ entry: AppStoreHookEntry, app: AppModel, account: AccountModel) async throws -> AppStoreHookEntry
    /// Every app of `account`, best effort (the account is being deleted:
    /// its key is still in the Keychain). Reports the webhooks it tried to
    /// remove and those left on App Store Connect.
    @discardableResult
    func removeAll(of account: AccountModel) async -> PushHookRemovalReport
    /// "Send test" (D14: enabled webhooks only).
    func sendTest(_ entry: AppStoreHookEntry, account: AccountModel) async throws
    /// The most recent delivery of the last week, `nil` without any.
    func lastDelivery(of entry: AppStoreHookEntry, account: AccountModel) async throws -> AppStoreWebhookDelivery?
    /// The relay now holds `preferences`: stored, and every enabled app's
    /// webhook carries the event types they need, best effort.
    func applyAlertPreferences(_ preferences: PushAlertPreferences) async
    /// Every enabled app's webhook brought up to date with the stored
    /// categories, best effort (once per launch).
    func syncEventTypes() async
}

/// What the background sync asks (D9, D12).
@MainActor
protocol AppStorePushSyncing: AnyObject {
    /// "accountId|appId" of every app with an enabled hook: the sync posts
    /// no local status notification for them (D9).
    func hookedAppKeys() async -> Set<String>
    /// After a sync: the directory's names, icons and version strings
    /// follow the stored apps, and failed deliveries are resent (D12).
    /// Cancellation (a background run's deadline) stops it between hooks;
    /// the hooks not read are read first next time.
    func syncDidFinish() async
}

@MainActor
final class AppStorePushService: AppStorePushManaging, AppStorePushSyncing {

    static let shared = AppStorePushService()

    private static var isUnitTestHost: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    /// `shared`, except in a unit-test host: `AccountCascadeDeleter`'s
    /// default.
    static var forAccountDeletion: (any AppStorePushManaging)? { isUnitTestHost ? nil : shared }

    /// `shared`, except in a unit-test host: `SyncService`'s default.
    static var forSync: (any AppStorePushSyncing)? { isUnitTestHost ? nil : shared }

    static let recoveryStorageId = "ascpush.recovery"
    /// Apple keeps a week of deliveries.
    static let deliveryWindow: TimeInterval = 7 * 24 * 3600
    /// D12: the deliveries filter's edge behaved inconsistently, so each
    /// check reaches a day further back than the last one.
    static let deliveryMargin: TimeInterval = 24 * 3600

    private let injectedRegistrar: AppStoreWebhookRegistering?
    private let injectedStore: AppStoreHookStoring?
    private let injectedObserver: LiveActivityTokenObserving?
    private let injectedAlerts: PushAlertTokenRefreshing?
    private let injectedStorage: PersistentStorable?
    private let injectedPreferences: PushAlertPreferencesStoring?
    private let injectedRevenue: AppStoreRevenueAlertManaging?
    private let now: () -> Date

    init(
        registrar: AppStoreWebhookRegistering? = nil,
        store: AppStoreHookStoring? = nil,
        observer: LiveActivityTokenObserving? = nil,
        alerts: PushAlertTokenRefreshing? = nil,
        storage: PersistentStorable? = nil,
        preferences: PushAlertPreferencesStoring? = nil,
        revenue: AppStoreRevenueAlertManaging? = nil,
        now: @escaping () -> Date = { Date() }
    ) {
        self.injectedRegistrar = registrar
        self.injectedStore = store
        self.injectedObserver = observer
        self.injectedAlerts = alerts
        self.injectedStorage = storage
        self.injectedPreferences = preferences
        self.injectedRevenue = revenue
        self.now = now
    }

    /// Built on first use: the DEBUG fake data mode swaps the backends at
    /// launch, before.
    private lazy var registrar: AppStoreWebhookRegistering = injectedRegistrar ?? AppStoreWebhookRegistrar()
    private lazy var store: AppStoreHookStoring = injectedStore ?? AppStoreHookStore()
    private lazy var preferences: PushAlertPreferencesStoring = injectedPreferences ?? PushAlertPreferencesStore()
    private var observer: LiveActivityTokenObserving { injectedObserver ?? LiveActivityTokenObserver.appReview }
    private var alerts: PushAlertTokenRefreshing { injectedAlerts ?? PushAlertTokenController.shared }
    private var storage: PersistentStorable { injectedStorage ?? SwiftDataStorable.shared }

    // MARK: - Apps

    func entries() async -> [AppStoreHookEntry] {
        await store.entries()
    }

    func enable(app: AppModel, account: AccountModel) async throws -> AppStoreHookEntry {
        let eventTypes = AppStoreWebhookEvents.eventTypes(for: await preferences.preferences())
        let entry = try await registrar.register(app: app, account: account, eventTypes: eventTypes)
        await store.save(entry)
        await refreshTokenForwarding()
        return entry
    }

    func disable(_ entry: AppStoreHookEntry, account: AccountModel?) async throws {
        try await registrar.unregister(entry, account: account)
        await store.remove(hookId: entry.hookId)
        await refreshTokenForwarding()
    }

    func recreate(_ entry: AppStoreHookEntry, app: AppModel, account: AccountModel) async throws -> AppStoreHookEntry {
        do {
            // Tolerates the webhook already gone; removes the relay hook.
            try await registrar.unregister(entry, account: account)
        } catch {
            // Best effort: a relay hook left behind receives nothing any more.
            Log.print.notice("[AppStorePush] Removed webhook's leftovers not cleaned: \(AppStorePushError.from(error).analyticsCategory.rawValue, privacy: .public)")
        }
        // Saving the new entry replaces the old one (same app).
        let renewed = try await enable(app: app, account: account)
        if renewed.hookId != entry.hookId {
            await store.remove(hookId: entry.hookId)
        }
        Log.print.info("[AppStorePush] Webhook recreated")
        return renewed
    }

    @discardableResult
    func removeAll(of account: AccountModel) async -> PushHookRemovalReport {
        // "Revenue alerts" of the account's apps too (their URLs and relay
        // hooks). Never the shared service in a unit-test host.
        if let revenue = injectedRevenue ?? (Self.isUnitTestHost ? nil : AppStoreRevenueAlertService.shared) {
            await revenue.removeAll(of: account)
        }
        let owned = await store.entries().filter { $0.accountId == account.id }
        guard !owned.isEmpty else { return .none }
        var leftovers: [AccountDeletionLeftover] = []
        for entry in owned {
            do {
                try await registrar.unregister(entry, account: account)
            } catch {
                Log.print.error("[AppStorePush] Webhook of a deleted account not removed: \(AppStorePushError.from(error).analyticsCategory.rawValue, privacy: .public)")
                // App Store Connect has no stable web page for an app's
                // webhooks: no link.
                leftovers.append(AccountDeletionLeftover(name: entry.appName, settingsURL: nil, isDisconnected: false, itemId: entry.hookId))
            }
            // Gone with the account either way.
            await store.remove(hookId: entry.hookId)
        }
        await refreshTokenForwarding()
        return PushHookRemovalReport(total: owned.count, leftovers: leftovers)
    }

    func sendTest(_ entry: AppStoreHookEntry, account: AccountModel) async throws {
        try await registrar.ping(entry, account: account)
    }

    func lastDelivery(of entry: AppStoreHookEntry, account: AccountModel) async throws -> AppStoreWebhookDelivery? {
        let deliveries = try await registrar.deliveries(of: entry, account: account, since: now().addingTimeInterval(-Self.deliveryWindow))
        return deliveries.max { Self.date(of: $0) < Self.date(of: $1) }
    }

    private static func date(of delivery: AppStoreWebhookDelivery) -> Date {
        delivery.createdDate ?? delivery.sentDate ?? .distantPast
    }

    // MARK: - Event types

    func applyAlertPreferences(_ newPreferences: PushAlertPreferences) async {
        await preferences.save(newPreferences)
        await updateEveryWebhook(eventTypes: AppStoreWebhookEvents.eventTypes(for: newPreferences))
    }

    func syncEventTypes() async {
        await updateEveryWebhook(eventTypes: AppStoreWebhookEvents.eventTypes(for: await preferences.preferences()))
    }

    /// Every enabled app whose account is still stored and whose webhook
    /// carries other event types.
    private func updateEveryWebhook(eventTypes: [String]) async {
        for entry in await store.entries() where entry.isEnabled && !AppStoreWebhookEvents.isUpToDate(entry.eventTypes, wanted: eventTypes) {
            guard let account = await account(id: entry.accountId) else { continue }
            do {
                if let updated = try await registrar.updateEventTypes(of: entry, account: account, eventTypes: eventTypes) {
                    await store.save(updated)
                }
            } catch {
                // Best effort: the next launch, or turning it off and on, tries again.
                Log.print.notice("[AppStorePush] Webhook event types left as they are: \(AppStorePushError.from(error).analyticsCategory.rawValue, privacy: .public)")
            }
        }
    }

    // MARK: - Re-registration

    private let reRegistration = PushRelayReRegistrationRebuild()

    /// Called once at launch: every `.pushRelayDeviceReRegistered` runs
    /// `rebuildHooksAfterReRegistration()`.
    func startObservingRelayReRegistration(center: NotificationCenter = .default) {
        reRegistration.observe(center: center) { [weak self] in await self?.rebuildEveryHook() }
    }

    /// The relay registered the device again (it no longer knew it): every
    /// app's relay hook went with the old owner, and its webhook delivers to
    /// a dead URL. Each app whose account is still stored gets a new relay
    /// hook and its existing webhook moved to it
    /// (`AppStoreWebhookRegistering.reRegister`), a webhook turned off in
    /// App Store Connect included (it stays off). Best effort: an app that
    /// fails keeps its row (turning it off and on again repairs it).
    func rebuildHooksAfterReRegistration() async {
        await reRegistration.run { [weak self] in await self?.rebuildEveryHook() }
    }

    private func rebuildEveryHook() async {
        let entries = await store.entries()
        guard !entries.isEmpty else { return }
        let eventTypes = AppStoreWebhookEvents.eventTypes(for: await preferences.preferences())
        var rebuilt = 0
        for entry in entries {
            guard let account = await account(id: entry.accountId) else { continue }
            do {
                let renewed = try await registrar.reRegister(entry, account: account, eventTypes: eventTypes)
                // The old relay hook id is a dead key: replaced by the app's.
                await store.remove(hookId: entry.hookId)
                await store.save(renewed)
                rebuilt += 1
            } catch {
                Log.print.error("[AppStorePush] Webhook not rebuilt: \(AppStorePushError.from(error).analyticsCategory.rawValue, privacy: .public)")
            }
        }
        Log.print.info("[AppStorePush] Webhooks rebuilt after re-registration: \(rebuilt, privacy: .public) of \(entries.count, privacy: .public)")
        await refreshTokenForwarding()
    }

    // MARK: - Sync (D9, D12)

    func hookedAppKeys() async -> Set<String> {
        Set(await store.entries().filter(\.isEnabled).map(\.appKey))
    }

    func syncDidFinish() async {
        let entries = await store.entries()
        guard !entries.isEmpty else { return }
        await refreshDirectory(entries)
        guard !Task.isCancelled else { return }
        await resendFailedDeliveries()
    }

    /// Names, bundle ids, icons and version strings from the stored apps,
    /// so the extensions show what the app shows. Stops at cancellation.
    func refreshDirectory(_ entries: [AppStoreHookEntry]) async {
        for entry in entries {
            guard !Task.isCancelled else {
                Log.print.notice("[AppStorePush] Directory refresh stopped: cancelled")
                return
            }
            guard let app = (try? await storage.fetch(AppModel.self, id: "\(entry.accountId).\(entry.appId)")) ?? nil else { continue }
            var updated = entry
            updated.appName = app.name
            updated.bundleId = app.bundleId
            updated.iconUrl = app.iconUrl ?? entry.iconUrl
            updated.versions.merge(AppStoreWebhookRegistrar.versions(of: app)) { _, new in new }
            if updated != entry {
                await store.save(updated)
            }
        }
    }

    /// D12: Apple never retries a failed delivery, so the device resends
    /// them (`POST /v1/webhookDeliveries`): every `FAILED` one of each
    /// enabled hook since its last check (a day of margin, a week at most),
    /// once each. Resends (`redelivery`) aren't resent again.
    ///
    /// The hooks checked longest ago (never first) go first, and cancellation
    /// stops the pass between hooks: only the hooks fully read get a new
    /// `lastCheckedAt`, so a pass cut short by a background deadline never
    /// hides the deliveries of the hooks it didn't reach, which the next pass
    /// reads first.
    func resendFailedDeliveries() async {
        let enabled = await store.entries().filter(\.isEnabled)
        guard !enabled.isEmpty else { return }
        let stored = (try? await storage.fetch(AppStoreDeliveryRecoveryRecord.self, id: Self.recoveryStorageId)) ?? nil
        var record = stored ?? AppStoreDeliveryRecoveryRecord()
        let checkedAt = now()
        let oldest = checkedAt.addingTimeInterval(-Self.deliveryWindow)
        let entries = Self.byOldestCheck(enabled, lastCheckedAt: record.lastCheckedAt)
        var resentCount = 0
        var stoppedEarly = false
        for entry in entries {
            guard !Task.isCancelled else {
                stoppedEarly = true
                break
            }
            guard let account = await account(id: entry.accountId) else { continue }
            let since = max((record.lastCheckedAt[entry.hookId] ?? oldest).addingTimeInterval(-Self.deliveryMargin), oldest)
            let deliveries: [AppStoreWebhookDelivery]
            do {
                deliveries = try await registrar.deliveries(of: entry, account: account, since: since)
            } catch {
                if Task.isCancelled {
                    stoppedEarly = true
                    break
                }
                Log.print.notice("[AppStorePush] Deliveries not read: \(AppStorePushError.from(error).analyticsCategory.rawValue, privacy: .public)")
                continue
            }
            // Only the ids still in the window are worth remembering.
            var resent = Set(record.resent[entry.hookId] ?? []).intersection(deliveries.map(\.id))
            var interrupted = false
            for delivery in deliveries where delivery.state == .failed && !delivery.isRedelivery && !resent.contains(delivery.id) {
                guard !Task.isCancelled else {
                    interrupted = true
                    break
                }
                do {
                    try await registrar.resend(deliveryId: delivery.id, account: account)
                    resent.insert(delivery.id)
                    resentCount += 1
                } catch {
                    if Task.isCancelled {
                        interrupted = true
                        break
                    }
                    Log.print.notice("[AppStorePush] Delivery not resent: \(AppStorePushError.from(error).analyticsCategory.rawValue, privacy: .public)")
                }
            }
            record.resent[entry.hookId] = resent.sorted()
            // A resend cut short by cancellation leaves the hook's check
            // where it was: its missed deliveries are read again next time.
            if interrupted {
                stoppedEarly = true
                break
            }
            record.lastCheckedAt[entry.hookId] = checkedAt
        }
        if stoppedEarly {
            Log.print.notice("[AppStorePush] Delivery check stopped: cancelled")
        }
        // Hooks turned off since are forgotten.
        let live = Set(enabled.map(\.hookId))
        record.resent = record.resent.filter { live.contains($0.key) }
        record.lastCheckedAt = record.lastCheckedAt.filter { live.contains($0.key) }
        do {
            try await storage.save(record, id: Self.recoveryStorageId)
        } catch {
            Log.print.error("[AppStorePush] Delivery recovery state not saved: \(error.localizedDescription, privacy: .public)")
        }
        if resentCount > 0 {
            Log.print.info("[AppStorePush] \(resentCount, privacy: .public) failed deliveries resent")
        }
    }

    /// `entries` with the never checked first, then the checked longest ago;
    /// ties keep their order.
    static func byOldestCheck(_ entries: [AppStoreHookEntry], lastCheckedAt: [String: Date]) -> [AppStoreHookEntry] {
        entries.enumerated().sorted { lhs, rhs in
            let left = lastCheckedAt[lhs.element.hookId] ?? .distantPast
            let right = lastCheckedAt[rhs.element.hookId] ?? .distantPast
            return left == right ? lhs.offset < rhs.offset : left < right
        }.map(\.element)
    }

    // MARK: - Private

    private func account(id: String) async -> AccountModel? {
        (try? await storage.fetch(AccountModel.self, id: id)) ?? nil
    }

    private func refreshTokenForwarding() async {
        await observer.refresh()
        await alerts.refresh()
    }
}

// MARK: - D9

enum AppStorePushSyncRules {

    /// The status changes the background sync still notifies: an App Store
    /// app with an active hook already gets the real-time push (D9).
    static func statusChangesToNotify(_ changes: [SyncChange.StatusChange], hookedAppKeys: Set<String>) -> [SyncChange.StatusChange] {
        guard !hookedAppKeys.isEmpty else { return changes }
        return changes.filter { !hookedAppKeys.contains(AppStoreHookEntry.appKey(accountId: $0.accountId, appId: $0.appId)) }
    }
}
