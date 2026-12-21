import Combine
import Foundation
import UIKit

/// The push settings of a restored backup still to send to the relay
/// (plan `full-backup.md` §3.1 `push`, §5.1): the alert categories, the
/// followed repositories, the App Store Connect apps with alerts or revenue
/// alerts on and the Google Play accounts with revenue alerts on, remapped
/// to this device's account ids. Hooks are device-bound, so they are created
/// again under this device's relay identity. Stored under
/// `backup.pendingPush`; holds no relay data. Decodes what earlier builds of
/// this branch stored (categories and repositories only).
struct BackupPendingPush: Codable, Equatable, Sendable {
    static let storageId = "backup.pendingPush"

    /// `PushAlertPreferencesRecord.categories`; `nil` once sent.
    var alertCategories: [String: Bool]?
    var watchedRepositories: [BackupWatchedRepositoryDTO]
    var appStoreApps: [BackupPushAppDTO]
    var appStoreRevenueApps: [BackupPushAppDTO]
    var googlePlayRevenue: [BackupGooglePlayRevenueDTO]

    init(
        alertCategories: [String: Bool]?,
        watchedRepositories: [BackupWatchedRepositoryDTO],
        appStoreApps: [BackupPushAppDTO] = [],
        appStoreRevenueApps: [BackupPushAppDTO] = [],
        googlePlayRevenue: [BackupGooglePlayRevenueDTO] = []
    ) {
        self.alertCategories = alertCategories
        self.watchedRepositories = watchedRepositories
        self.appStoreApps = appStoreApps
        self.appStoreRevenueApps = appStoreRevenueApps
        self.googlePlayRevenue = googlePlayRevenue
    }

    private enum CodingKeys: String, CodingKey {
        case alertCategories, watchedRepositories, appStoreApps, appStoreRevenueApps, googlePlayRevenue
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        alertCategories = try container.decodeIfPresent([String: Bool].self, forKey: .alertCategories)
        watchedRepositories = try container.decodeIfPresent([BackupWatchedRepositoryDTO].self, forKey: .watchedRepositories) ?? []
        appStoreApps = try container.decodeIfPresent([BackupPushAppDTO].self, forKey: .appStoreApps) ?? []
        appStoreRevenueApps = try container.decodeIfPresent([BackupPushAppDTO].self, forKey: .appStoreRevenueApps) ?? []
        googlePlayRevenue = try container.decodeIfPresent([BackupGooglePlayRevenueDTO].self, forKey: .googlePlayRevenue) ?? []
    }

    var isEmpty: Bool {
        alertCategories == nil && watchedRepositories.isEmpty && appStoreApps.isEmpty
            && appStoreRevenueApps.isEmpty && googlePlayRevenue.isEmpty
    }

    /// Adds what `latest` holds and `original` didn't (saved during a run).
    mutating func keepAdded(in latest: BackupPendingPush, since original: BackupPendingPush) {
        if latest.alertCategories != original.alertCategories { alertCategories = latest.alertCategories }
        watchedRepositories += latest.watchedRepositories.filter { !original.watchedRepositories.contains($0) }
        appStoreApps += latest.appStoreApps.filter { !original.appStoreApps.contains($0) }
        appStoreRevenueApps += latest.appStoreRevenueApps.filter { !original.appStoreRevenueApps.contains($0) }
        googlePlayRevenue += latest.googlePlayRevenue.filter { !original.googlePlayRevenue.contains($0) }
    }

    /// The hooks still to create (the categories not counted).
    var hookCount: Int {
        watchedRepositories.count + appStoreApps.count + appStoreRevenueApps.count + googlePlayRevenue.count
    }
}

/// What a reconnect run did.
enum BackupPushReconnectOutcome: Equatable, Sendable {
    /// Nothing was waiting.
    case nothingPending
    /// This device has no relay identity yet (notifications never allowed):
    /// everything waits.
    case waitingForIdentity
    /// The push service says this device has no active subscription: nothing
    /// was created, everything waits (no hook the relay would drop).
    case waitingForSubscription
    /// The subscription couldn't be checked (offline, the push service
    /// unreachable): everything waits for the next run.
    case waitingForService
    /// Sent what could be sent; `remaining` items still wait (an account
    /// not synced yet, an app not stored yet, a failed call…).
    case reconnected(remaining: Int)
}

@MainActor
protocol BackupPushReconnecting {
    /// Keeps `pending` for the next run (merged with what already waits).
    func save(_ pending: BackupPendingPush) async
    /// Sends what waits, once this device has a relay identity and an active
    /// subscription. Best effort, never throwing. A call while a run is on
    /// shares that run's outcome.
    @discardableResult
    func reconnect() async -> BackupPushReconnectOutcome
}

/// Re-registers a restored backup's push settings through the existing push
/// services (plan §5.1): the alert categories through the relay client, the
/// followed repositories through `CIPushSubscriptionManaging.enable` (an
/// Azure DevOps repository brings its project hook back too), the App Store
/// Connect apps through `AppStorePushManaging.enable`, their revenue alerts
/// through `AppStoreRevenueAlertManaging.enable` and the Google Play revenue
/// alerts through `GooglePlayRevenueAlertManaging.enable`.
///
/// Gate, in order: a relay identity exists → the entitlement report the
/// registration started has run (`PushEntitlementSyncing.currentOrNewReport`,
/// so a restored subscription moved the device to its owner first and the
/// providers' existing webhooks are found again, no duplicates) → the push
/// service delivers to this device (`canPush`). Without one of them nothing
/// is created and everything waits.
///
/// Runs on the triggers of `startObservingTriggers()`; does nothing (cheap)
/// when nothing waits. Never logs or stores the relay host.
@MainActor
final class BackupPushReconnector: BackupPushReconnecting {

    static let shared = BackupPushReconnector()

    /// `shared`, or the DEBUG fake data mode's scripted push state
    /// (`-StackFakeBackupPush`).
    static var live: any BackupPushReconnecting {
        #if DEBUG
        if let state = FakeBackupPushState.current { return FakeBackupPushReconnector(state: state) }
        #endif
        return shared
    }

    private let injectedStorage: PersistentStorable?
    private let injectedIdentity: PushRelayIdentityStoring?
    private let injectedRelay: (any PushRelayClienting)?
    private let injectedSubscriptions: CIPushSubscriptionManaging?
    private let injectedAppStore: AppStorePushManaging?
    private let injectedAppStoreRevenue: AppStoreRevenueAlertManaging?
    private let injectedGooglePlayRevenue: GooglePlayRevenueAlertManaging?
    private let injectedEntitlement: PushEntitlementSyncing?
    private var current: Task<BackupPushReconnectOutcome, Never>?
    /// A call arrived while a run was on: what it was for (a new item, a
    /// trigger) may have come after that run read the pending items.
    private var needsRerun = false
    private var cancellables: Set<AnyCancellable> = []
    private var observers: [NSObjectProtocol] = []

    init(
        storage: PersistentStorable? = nil,
        identity: PushRelayIdentityStoring? = nil,
        relay: (any PushRelayClienting)? = nil,
        subscriptions: CIPushSubscriptionManaging? = nil,
        appStore: AppStorePushManaging? = nil,
        appStoreRevenue: AppStoreRevenueAlertManaging? = nil,
        googlePlayRevenue: GooglePlayRevenueAlertManaging? = nil,
        entitlement: PushEntitlementSyncing? = nil
    ) {
        self.injectedStorage = storage
        self.injectedIdentity = identity
        self.injectedRelay = relay
        self.injectedSubscriptions = subscriptions
        self.injectedAppStore = appStore
        self.injectedAppStoreRevenue = appStoreRevenue
        self.injectedGooglePlayRevenue = googlePlayRevenue
        self.injectedEntitlement = entitlement
    }

    // Resolved on use: the DEBUG fake data mode swaps the backends at launch.
    private var storage: PersistentStorable { injectedStorage ?? SwiftDataStorable.shared }
    private var identity: PushRelayIdentityStoring { injectedIdentity ?? PushRelayIdentityStore() }
    private var relay: any PushRelayClienting { injectedRelay ?? BackendEnvironment.pushRelay }
    private var subscriptions: CIPushSubscriptionManaging { injectedSubscriptions ?? CIPushSubscriptionService.shared }
    private var appStore: AppStorePushManaging { injectedAppStore ?? AppStorePushService.shared }
    private var appStoreRevenue: AppStoreRevenueAlertManaging { injectedAppStoreRevenue ?? AppStoreRevenueAlertService.shared }
    private var googlePlayRevenue: GooglePlayRevenueAlertManaging { injectedGooglePlayRevenue ?? GooglePlayRevenueAlertService.shared }
    private var entitlement: PushEntitlementSyncing { injectedEntitlement ?? PushEntitlementSync.shared }

    // MARK: - Triggers

    /// Called once at launch (`StackConnectApp`), after the entitlement sync
    /// started: a run now, then one whenever what blocks the pending push
    /// settings may have changed — notifications allowed, the device
    /// (re-)registered with the push service, an account sync finished
    /// (accounts and apps now stored), a subscription became active (a
    /// purchase or Restore Purchases anywhere), the app back in the
    /// foreground. A second call does nothing.
    func startObservingTriggers(center: NotificationCenter = .default,
                                syncing: AnyPublisher<Bool, Never> = SyncService.shared.$state.map(\.isSyncing).eraseToAnyPublisher()) {
        guard observers.isEmpty else { return }
        let names: [Notification.Name] = [
            .notificationPermissionGranted,
            .pushRelayDeviceRegistered,
            .pushRelayDeviceReRegistered,
            .pushEntitlementActivated,
            UIApplication.didBecomeActiveNotification
        ]
        observers = names.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reconnectInBackground() }
            }
        }
        syncing
            .removeDuplicates()
            .dropFirst()
            .filter { !$0 }
            .sink { [weak self] _ in self?.reconnectInBackground() }
            .store(in: &cancellables)
        reconnectInBackground()
    }

    private func reconnectInBackground() {
        Task { await self.reconnect() }
    }

    // MARK: - Pending

    func save(_ pending: BackupPendingPush) async {
        guard !pending.isEmpty else { return }
        var merged = await load() ?? BackupPendingPush(alertCategories: nil, watchedRepositories: [])
        if let categories = pending.alertCategories { merged.alertCategories = categories }
        for repository in pending.watchedRepositories {
            merged.watchedRepositories.removeAll { $0.accountId == repository.accountId && $0.repositoryId == repository.repositoryId }
            merged.watchedRepositories.append(repository)
        }
        for app in pending.appStoreApps where !merged.appStoreApps.contains(app) {
            merged.appStoreApps.append(app)
        }
        for app in pending.appStoreRevenueApps where !merged.appStoreRevenueApps.contains(app) {
            merged.appStoreRevenueApps.append(app)
        }
        for revenue in pending.googlePlayRevenue {
            merged.googlePlayRevenue.removeAll { $0.accountId == revenue.accountId }
            merged.googlePlayRevenue.append(revenue)
        }
        await write(merged)
    }

    // MARK: - Reconnect

    @discardableResult
    func reconnect() async -> BackupPushReconnectOutcome {
        if let current {
            needsRerun = true
            return await current.value
        }
        let task = Task { () -> BackupPushReconnectOutcome in
            var outcome = await self.run()
            while self.needsRerun {
                self.needsRerun = false
                let next = await self.run()
                // "Nothing pending" after a run that sent everything keeps
                // that run's answer.
                if next != .nothingPending { outcome = next }
            }
            return outcome
        }
        current = task
        let outcome = await task.value
        current = nil
        return outcome
    }

    private func run() async -> BackupPushReconnectOutcome {
        guard let original = await load(), !original.isEmpty else { return .nothingPending }
        var pending = original
        guard identity.identity != nil else {
            Log.print.info("[Backup] Restored push settings wait for this device's push registration")
            return .waitingForIdentity
        }
        switch await canPush() {
        case nil:
            Log.print.notice("[Backup] Restored push settings wait: the subscription couldn't be checked")
            return .waitingForService
        case false?:
            Log.print.info("[Backup] Restored push settings wait for an active subscription")
            return .waitingForSubscription
        case true?:
            break
        }

        if let categories = pending.alertCategories {
            let wanted = PushAlertPreferences(wire: categories)
            do {
                let current = try await relay.updateAlertPreferences(wanted.categories)
                await subscriptions.applyAlertPreferences(current)
                pending.alertCategories = nil
            } catch {
                Log.print.notice("[Backup] Restored alert categories not sent yet: \(error.localizedDescription, privacy: .public)")
            }
        }

        let accounts = Dictionary(((try? await storage.fetchAll(AccountModel.self)) ?? []).map { ($0.id, $0) }) { first, _ in first }
        pending.watchedRepositories = await reconnectRepositories(pending.watchedRepositories, accounts: accounts)
        let apps = (try? await storage.fetchAll(AppModel.self)) ?? []
        pending.appStoreApps = await reconnectAppStoreApps(pending.appStoreApps, accounts: accounts, apps: apps)
        pending.appStoreRevenueApps = await reconnectAppStoreRevenue(pending.appStoreRevenueApps, accounts: accounts, apps: apps)
        pending.googlePlayRevenue = await reconnectGooglePlayRevenue(pending.googlePlayRevenue, accounts: accounts)

        // A restore may have queued more while this run was on: kept.
        if let latest = await load() { pending.keepAdded(in: latest, since: original) }
        await write(pending)
        let left = pending.hookCount + (pending.alertCategories == nil ? 0 : 1)
        Log.print.info("[Backup] Restored push settings sent, \(left) item(s) still waiting")
        return .reconnected(remaining: left)
    }

    /// The push service delivers to this device: the entitlement report's
    /// answer (shared with the one a registration started), else the
    /// device's status; `nil` when neither could be read.
    private func canPush() async -> Bool? {
        if case .reported(let report) = await entitlement.currentOrNewReport(.registration) {
            return report.canPush
        }
        do {
            return try await relay.deviceStatus().canPush
        } catch {
            Log.print.notice("[Backup] Push status not read: \(PushRelayError.from(error).category, privacy: .public)")
            return nil
        }
    }

    // MARK: - Repositories (code hosts)

    private func reconnectRepositories(_ items: [BackupWatchedRepositoryDTO], accounts: [String: AccountModel]) async -> [BackupWatchedRepositoryDTO] {
        var remaining: [BackupWatchedRepositoryDTO] = []
        for watched in items {
            guard let account = accounts[watched.accountId] else {
                // The account is gone from this device: nothing to follow.
                continue
            }
            guard let repository = await repository(watched) else {
                remaining.append(watched)
                continue
            }
            do {
                _ = try await subscriptions.enable(repository: repository, account: account, scope: watched.scope)
            } catch {
                Log.print.notice("[Backup] A restored repository is not followed yet: \(error.localizedDescription, privacy: .public)")
                remaining.append(watched)
            }
        }
        return remaining
    }

    /// The repository from the account's stored list (after its first
    /// sync), else from its id (GitHub, GitLab); `nil` while unknown.
    private func repository(_ watched: BackupWatchedRepositoryDTO) async -> CodeRepository? {
        if let cached = await CodeRepositoryListCache.stored(accountId: watched.accountId, storage: storage)?
            .repositories.first(where: { CodeRepository.isSameId($0.id, watched.repositoryId) }) {
            return cached
        }
        return CodeHostDeepLinkResolver.repository(fromId: watched.repositoryId)
    }

    // MARK: - App Store Connect

    private func reconnectAppStoreApps(_ items: [BackupPushAppDTO], accounts: [String: AccountModel], apps: [AppModel]) async -> [BackupPushAppDTO] {
        guard !items.isEmpty else { return [] }
        let existing = Set(await appStore.entries().map(\.appKey))
        var remaining: [BackupPushAppDTO] = []
        for item in items {
            guard let account = usableStoreAccount(item.accountId, accounts: accounts, kind: "App Store Connect alerts") else { continue }
            // Already on (turned on by hand meanwhile): nothing to create.
            if existing.contains(AppStoreHookEntry.appKey(accountId: item.accountId, appId: item.appId)) { continue }
            guard let app = apps.first(where: { $0.accountId == item.accountId && $0.id == item.appId }) else {
                // The account's first sync hasn't stored the app yet.
                remaining.append(item)
                continue
            }
            do {
                _ = try await appStore.enable(app: app, account: account)
            } catch {
                Log.print.notice("[Backup] Restored App Store Connect alerts not on yet: \(error.localizedDescription, privacy: .public)")
                remaining.append(item)
            }
        }
        return remaining
    }

    private func reconnectAppStoreRevenue(_ items: [BackupPushAppDTO], accounts: [String: AccountModel], apps: [AppModel]) async -> [BackupPushAppDTO] {
        guard !items.isEmpty else { return [] }
        let existing = Set(await appStoreRevenue.entries().map(\.appKey))
        var remaining: [BackupPushAppDTO] = []
        for item in items {
            guard let account = usableStoreAccount(item.accountId, accounts: accounts, kind: "App Store revenue alerts") else { continue }
            if existing.contains(AppStoreHookEntry.appKey(accountId: item.accountId, appId: item.appId)) { continue }
            guard let app = apps.first(where: { $0.accountId == item.accountId && $0.id == item.appId }) else {
                remaining.append(item)
                continue
            }
            do {
                if case .urlInUse = try await appStoreRevenue.enable(app: app, account: account) {
                    // The app sends its notifications to another server now:
                    // never overwritten, so nothing more to try.
                    Log.print.notice("[Backup] Restored revenue alerts skipped: the app's notification URL is in use")
                }
            } catch {
                Log.print.notice("[Backup] Restored App Store revenue alerts not on yet: \(error.localizedDescription, privacy: .public)")
                remaining.append(item)
            }
        }
        return remaining
    }

    // MARK: - Google Play

    private func reconnectGooglePlayRevenue(_ items: [BackupGooglePlayRevenueDTO], accounts: [String: AccountModel]) async -> [BackupGooglePlayRevenueDTO] {
        guard !items.isEmpty else { return [] }
        let existing = Set(await googlePlayRevenue.entries().map(\.accountId))
        var remaining: [BackupGooglePlayRevenueDTO] = []
        for item in items {
            guard let account = usableStoreAccount(item.accountId, accounts: accounts, kind: "Google Play revenue alerts") else { continue }
            if existing.contains(item.accountId) { continue }
            let apps = item.apps.map { GooglePlayRevenueHookApp(packageName: $0.packageName, name: $0.name) }
            guard !apps.isEmpty else { continue }
            var categories: [GooglePlayRevenueCategory: Bool] = [:]
            for (raw, isOn) in item.categories {
                if let category = GooglePlayRevenueCategory(rawValue: raw) { categories[category] = isOn }
            }
            do {
                _ = try await googlePlayRevenue.enable(account: account, apps: apps, categories: categories)
            } catch {
                Log.print.notice("[Backup] Restored Google Play revenue alerts not on yet: \(error.localizedDescription, privacy: .public)")
                remaining.append(item)
            }
        }
        return remaining
    }

    /// The stored account of a store hook, when it can carry one: gone and
    /// imported (`.created` only: the hooks need the account's own key)
    /// accounts drop the item for good.
    private func usableStoreAccount(_ accountId: String, accounts: [String: AccountModel], kind: String) -> AccountModel? {
        guard let account = accounts[accountId] else { return nil }
        guard account.origin == .created else {
            Log.print.notice("[Backup] Restored \(kind, privacy: .public) dropped: the account was not created with its own key")
            return nil
        }
        return account
    }

    // MARK: - Storage

    private func load() async -> BackupPendingPush? {
        (try? await storage.fetch(BackupPendingPush.self, id: BackupPendingPush.storageId)) ?? nil
    }

    private func write(_ pending: BackupPendingPush) async {
        do {
            if pending.isEmpty {
                try await storage.delete(BackupPendingPush.self, id: BackupPendingPush.storageId)
            } else {
                try await storage.save(pending, id: BackupPendingPush.storageId)
            }
        } catch {
            Log.print.error("[Backup] Restored push settings not saved: \(error.localizedDescription, privacy: .public)")
        }
    }
}
