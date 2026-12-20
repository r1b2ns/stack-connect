import Foundation
import StackProtocols

/// The outcome of Settings › "Delete All Accounts" (a factory reset).
struct AppDataReset: Equatable {
    /// How many accounts were stored.
    let accountCount: Int
    /// How many of them failed their own cascade (webhooks, relay hooks,
    /// Google sign-out). Their local data is wiped anyway.
    let failedAccountCount: Int
}

enum AppDataResetError: Error, Equatable {
    /// The storage can't drop everything (`PersistentStoreWiping`).
    case storageNotWipeable
}

/// What the reset reports while it runs (the account deletion screen).
enum AppResetProgressEvent {
    /// The stored accounts, deleted one by one in this order.
    case accountsListed([AccountModel])
    case accountStarted(index: Int)
    /// The cascade's own progress for the account at `index`.
    case account(index: Int, AccountDeletionEvent)
    /// `result` is `nil` when its cascade failed or timed out (its local
    /// data is wiped anyway).
    case accountFinished(index: Int, result: AccountDeletionResult?)
    /// Steps 2–9: relay hooks, the store, the Keychain, the preferences,
    /// files and caches.
    case wipeStarted
}

typealias AppResetProgressHandler = @MainActor (AppResetProgressEvent) -> Void

/// Settings › "Delete All Accounts": everything the app stored goes, so the
/// app is left as a fresh install has it.
@MainActor
protocol AppDataResetting: AnyObject {
    /// - Parameter progress: told about each account and the wipe.
    /// - Throws: when the store could not be emptied. Every other step is
    ///   best effort and still runs.
    func resetAll(progress: AppResetProgressHandler?) async throws -> AppDataReset
}

extension AppDataResetting {
    func resetAll() async throws -> AppDataReset {
        try await resetAll(progress: nil)
    }
}

/// One `UserDefaults` persistent domain the reset empties
/// (`AppPreferencesWipePolicy` decides which keys stay).
struct AppPreferencesDomain {
    let defaults: UserDefaults
    /// The persistent domain's name: the bundle id for `.standard`, the
    /// suite name otherwise.
    let name: String
}

/// What the reset keeps in `UserDefaults`: nothing a fresh install lacks
/// that is user data. Kept on purpose:
/// - feature flags and Remote Config values (`featureFlag.`, the widget
///   mirror `sharedFeatureFlag.`): not user data, they come back anyway;
/// - the analytics opt-out (`appSetting.analyticsEnabled`): wiping it would
///   silently turn analytics back on for someone who turned it off;
/// - one-shot markers whose job is done (migrations, legacy cleanups, the
///   `first_apps_loaded` event, tip revenue already reported, release notes
///   already seen, the review prompt counter, a tip already given — StoreKit
///   keeps purchases across reinstalls anyway);
/// - the support sheets' schedule (`SupportSheetStore`): not account data;
/// - keys of the system and of the bundled SDKs (Firebase, Google).
enum AppPreferencesWipePolicy {

    static let keptKeys: Set<String> = Set([
        AppSetting.analyticsEnabled.rawValue,
        "lastSeenReleaseNotesVersion",
        ReviewPromptService.launchCountKey,
        TipJarPromptService.hasTippedKey,
        TipJarPromptService.hasRetiredCardKey,
        TipRevenueReporter.reportedTransactionIDsKey,
        PushRevenueReporter.reportedTransactionIDsKey,
        FirstAppsLoadedTracker.sentKey,
        "analytics.didPurgeLegacyUnscopedFiles.v1",
        KeychainAccessibilityMigration.completedDefaultsKey,
        LegacyProjectsCleanup.doneKey,
        "networkAudit.didScrubAppValues.v2",
        "appLock.didMigrateAuthenticatorLock"
    ]).union(SupportSheetStore.allKeys)

    static let keptPrefixes: [String] = [
        "featureFlag.",
        "sharedFeatureFlag.",
        // System and SDK keys.
        "Apple", "NS", "com.apple.", "WebKit", "/google/", "com.google.", "com.firebase.", "firebase", "FIR", "GUL",
        "GoogleUtilities", "google_"
    ]

    static func keeps(_ key: String) -> Bool {
        keptKeys.contains(key) || keptPrefixes.contains { key.hasPrefix($0) }
    }
}

/// The reset's effects outside storage, behind a seam so the reset is unit
/// testable without touching the device.
@MainActor
protocol AppResetSystemEffects: AnyObject {
    /// Ends every CI run and app review Live Activity.
    func endLiveActivities() async
    /// Delivered and pending notifications, and the badge.
    func clearNotifications() async
    /// The app's Spotlight items.
    func clearSpotlight() async
    /// Settings › Privacy › Audit's log.
    func clearNetworkAudit() async
    /// Cached responses (app icons, screenshots).
    func clearURLCache()
    /// The home-screen widgets read the (now empty) snapshots again.
    func reloadWidgets()
    /// The app lock follows its (now cleared) setting.
    func appLockSettingDidChange()
    /// The push token observers stop forwarding (nothing is on any more).
    func refreshPushObservers()
    /// DEBUG fake data mode: later launches keep the store empty.
    func markFakeDataReset()
}

/// Settings › "Delete All Accounts" as a factory reset, in this order:
/// 1. each account through `AccountCascadeDeleter` (best effort, bounded by
///    `remoteTimeout` per account), while its tokens still exist: the
///    webhooks the app created on the providers (GitHub/GitLab webhooks,
///    Azure DevOps service hooks, App Store Connect webhooks, the Google
///    Play Pub/Sub subscription), its relay hooks, its Google login revoked;
/// 2. every hook left on the relay (`PushRelayClienting.deleteAllHooks`,
///    best effort, bounded by `remoteTimeout`; an older relay's 404 or no
///    network only skips it). The relay device registration stays;
/// 3. Live Activities end, notifications and the badge are cleared;
/// 4. every SwiftData row (`PersistentStoreWiping.deleteEverything`):
///    accounts left by a failed cascade, projects, favorites, Today's
///    snapshots, caches, normalized records, push subscriptions…;
/// 5. every Keychain item of the app's service, except the relay device
///    identity (`keptKeychainKeys`: not user data, it keeps push access),
///    and of the Authenticator's;
/// 6. the preferences (`AppPreferencesWipePolicy`): Home widgets layout,
///    app lock, onboarding, collapsed groups, expired sessions…;
/// 7. the files (`files`): widget snapshots and icons, hook directories,
///    analytics report CSVs, exports left in the temporary directory;
/// 8. Spotlight, the network audit log, the URL cache;
/// 9. every screen is told (`accountsDidChange`, `stackProjectsDidChange`,
///    the Authenticator's notifications), the widgets reload.
///
/// Nothing remote blocks it for long: a network failure only skips the
/// remote cleanup, the local data still goes.
@MainActor
final class AppDataResetter: AppDataResetting {

    typealias AccountCascade = @MainActor (AccountModel) async throws -> Void
    /// The cascade with its progress (`AccountCascadeDeleter`).
    typealias ProgressAccountCascade = @MainActor (AccountModel, AccountDeletionProgressHandler?) async throws -> AccountDeletionResult

    /// Keychain items that survive the reset: the relay device identity
    /// (device id and secret), the tokens it last accepted and the id of its
    /// App Attest key. Not user
    /// data; the relay keeps the device registered after `deleteAllHooks`,
    /// so push access survives and the token observers can still clear the
    /// alert token once nothing is turned on.
    static let keptKeychainKeys: Set<String> = [
        PushRelayIdentityStore.identityKey,
        PushRelayIdentityStore.pushToStartTokenKey,
        PushRelayIdentityStore.alertTokenKey,
        PushRelayIdentityStore.reviewPushToStartTokenKey,
        AppAttestKeyStore.keyIdKey
    ]

    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let authenticator: AuthenticatorStoring
    private let preferences: [AppPreferencesDomain]
    private let files: () -> [URL]
    private let relay: (any PushRelayClienting)?
    private let system: AppResetSystemEffects
    private let cascade: ProgressAccountCascade
    private let notificationCenter: NotificationCenter
    private let fileManager: FileManager
    private let remoteTimeout: Duration
    private var failedCascades = 0

    init(
        storage: PersistentStorable,
        keychain: KeyStorable,
        authenticator: AuthenticatorStoring,
        preferences: [AppPreferencesDomain],
        files: @escaping () -> [URL],
        relay: (any PushRelayClienting)?,
        system: AppResetSystemEffects,
        cascade: AccountCascade? = nil,
        notificationCenter: NotificationCenter = .default,
        fileManager: FileManager = .default,
        remoteTimeout: Duration = .seconds(10)
    ) {
        self.storage = storage
        self.keychain = keychain
        self.authenticator = authenticator
        self.preferences = preferences
        self.files = files
        self.relay = relay
        self.system = system
        if let cascade {
            self.cascade = { account, _ in
                try await cascade(account)
                return AccountDeletionResult()
            }
        } else {
            self.cascade = { account, progress in
                try await AccountCascadeDeleter.delete(account, storage: storage, keychain: keychain, progress: progress)
            }
        }
        self.notificationCenter = notificationCenter
        self.fileManager = fileManager
        self.remoteTimeout = remoteTimeout
    }

    func resetAll(progress: AppResetProgressHandler?) async throws -> AppDataReset {
        Log.print.notice("[AppReset] Factory reset started")

        // 1. Remote cleanup per account, while its keys are still there.
        // A read failure must not stop the reset: the wipe below takes the
        // accounts anyway.
        let accounts: [AccountModel]
        do {
            accounts = try await storage.fetchAll(AccountModel.self)
        } catch {
            Log.print.error("[AppReset] Accounts not readable, wiping without their remote cleanup: \(error.localizedDescription, privacy: .public)")
            accounts = []
        }
        failedCascades = 0
        progress?(.accountsListed(accounts))
        for (index, account) in accounts.enumerated() {
            progress?(.accountStarted(index: index))
            let outcome = CascadeOutcome()
            await Self.bestEffort(timeout: remoteTimeout) { [cascade] in
                do {
                    outcome.result = try await cascade(account) { event in progress?(.account(index: index, event)) }
                } catch {
                    self.failedCascades += 1
                }
            }
            progress?(.accountFinished(index: index, result: outcome.result))
        }
        if failedCascades > 0 {
            Log.print.error("[AppReset] \(self.failedCascades) of \(accounts.count) account cascades failed (wiped anyway)")
        }
        let failedCount = failedCascades

        progress?(.wipeStarted)

        // 2. Every hook left on the relay, with the device secret still in
        // the Keychain (`PushRelayIdentityStore.identityKey`, read by
        // `isRegistered`; step 5 keeps it anyway). The device registration
        // stays. The client logs how many hooks of each kind went.
        if let relay, relay.isRegistered {
            Log.print.info("[AppReset] Deleting every relay hook (\(accounts.count) accounts cleaned first, \(failedCount) failed)")
            await Self.bestEffort(timeout: remoteTimeout) {
                do {
                    try await relay.deleteAllHooks()
                } catch {
                    Log.print.error("[AppReset] Relay hooks not deleted: \(PushRelayError.from(error).category, privacy: .public)")
                }
            }
        } else {
            Log.print.info("[AppReset] Relay hooks skipped: \(self.relay == nil ? "no relay" : "device not registered", privacy: .public)")
        }

        // 3. What the system shows.
        await system.endLiveActivities()
        await system.clearNotifications()

        // 4. Every SwiftData row. Its failure is reported once the rest ran.
        var storageError: Error?
        if let wipeable = storage as? PersistentStoreWiping {
            do {
                try await wipeable.deleteEverything()
            } catch {
                storageError = error
                Log.print.error("[AppReset] Store not emptied: \(error.localizedDescription, privacy: .public)")
            }
        } else {
            storageError = AppDataResetError.storageNotWipeable
            Log.print.error("[AppReset] The store can't be emptied")
        }

        // 5. Keychain: the app's service and the Authenticator's.
        if let wipeable = keychain as? AllItemsRemoving {
            wipeable.removeAllItems(except: Self.keptKeychainKeys)
        }
        removeAuthenticatorAccounts()

        // 6. Preferences.
        for domain in preferences {
            wipe(domain)
        }

        // 7. Files.
        for url in files() where fileManager.fileExists(atPath: url.path) {
            do {
                try fileManager.removeItem(at: url)
            } catch {
                Log.print.error("[AppReset] A file was not removed: \(error.localizedDescription, privacy: .public)")
            }
        }

        // 8. Indexes, logs and caches.
        await system.clearSpotlight()
        await system.clearNetworkAudit()
        system.clearURLCache()
        system.markFakeDataReset()

        // 9. Every screen and service follows.
        AccountsChange.post(center: notificationCenter)
        notificationCenter.post(name: .stackProjectsDidChange, object: nil)
        notificationCenter.post(name: .authenticatorAccountsDidChange, object: nil)
        notificationCenter.post(name: .authenticatorPreferencesDidChange, object: nil)
        system.appLockSettingDidChange()
        system.reloadWidgets()
        system.refreshPushObservers()

        if let storageError {
            throw storageError
        }
        Log.print.notice("[AppReset] Factory reset done (\(accounts.count) accounts, \(failedCount) remote cleanups failed)")
        return AppDataReset(accountCount: accounts.count, failedAccountCount: failedCount)
    }

    // MARK: - Private

    /// One account's cascade result, written from the timed-out task.
    @MainActor
    private final class CascadeOutcome {
        var result: AccountDeletionResult?
    }

    private func removeAuthenticatorAccounts() {
        if let wipeable = authenticator as? AllItemsRemoving {
            wipeable.removeAllItems()
            return
        }
        do {
            for account in try authenticator.loadAll() {
                try authenticator.delete(id: account.id)
            }
        } catch {
            Log.print.error("[AppReset] Authenticator accounts not removed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func wipe(_ domain: AppPreferencesDomain) {
        let keys = domain.defaults.persistentDomain(forName: domain.name)?.keys.map { $0 } ?? []
        var removed = 0
        for key in keys where !AppPreferencesWipePolicy.keeps(key) {
            domain.defaults.removeObject(forKey: key)
            removed += 1
        }
        Log.print.info("[AppReset] Removed \(removed) preference(s) of one domain")
    }

    /// Runs `operation`, cancelling it once `timeout` elapsed: the reset
    /// never waits on the network for long.
    static func bestEffort(timeout: Duration, _ operation: @escaping @MainActor () async -> Void) async {
        let work = Task { @MainActor in await operation() }
        let timer = Task {
            try? await Task.sleep(for: timeout)
            work.cancel()
        }
        await work.value
        timer.cancel()
    }
}
