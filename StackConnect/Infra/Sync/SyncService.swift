import Foundation
import WidgetKit
import StackCoreRust
import StackProtocols
#if DEBUG
import UIKit
import UserNotifications
#endif

// MARK: - State

struct SyncState: Equatable {
    var isSyncing = false
    var accountsInProgress: Set<String> = []
    /// Provider of every account of the running sync, for the "Syncing N
    /// accounts… (2 App Store Connect, 1 Google Play)" banner.
    var providerByAccountId: [String: ProviderType] = [:]
    var lastSyncedAt: Date?
    var lastError: String?
    /// Mode of the running (or last finished) sync; `nil` before the first run.
    var lastRunMode: SyncMode?
    /// Accounts the running (or last finished) sync covered.
    var lastRunAccountCount = 0
    /// Accounts whose leg failed in the last finished sync. `lastError` only
    /// reports run-level failures (e.g. the accounts can't be loaded).
    var lastRunFailedAccountCount = 0
    /// Why the last finished run failed: the run as a whole (`storage` when
    /// the accounts can't be loaded) or its most frequent account failure
    /// (`SyncChange.dominantFailureCategory`). `nil` when nothing failed.
    /// Analytics only (the onboarding's `onboarding_account_synced`).
    var lastRunErrorCategory: AnalyticsErrorCategory?
    /// The last run hit its deadline (`syncAll(deadline:)`) and stopped
    /// waiting for some legs: its result covers the legs that finished.
    var lastRunTimedOut = false
    /// Store accounts whose leg hadn't finished when the deadline hit.
    var lastRunUnfinishedAccountCount = 0
    /// Accounts of every provider the running (or last) sync covers, for
    /// the Home sync card's progress. `0` until the run has loaded its
    /// accounts (and for a run without any).
    var runAccountCount = 0
    /// Accounts of the running (or last) sync whose leg finished, synced or
    /// failed: a failed account is done for this run (its error shows on the
    /// account), so the progress still reaches the end. A leg cut off by the
    /// deadline never counts.
    var runCompletedAccountCount = 0

    /// Share of the running sync's accounts that finished, `0...1`; `0`
    /// until the accounts are loaded.
    var runProgress: Double {
        guard runAccountCount > 0 else { return 0 }
        return min(1, Double(runCompletedAccountCount) / Double(runAccountCount))
    }

    /// The last run finished with every account synced and no error at all.
    var lastRunSucceeded: Bool {
        !isSyncing && lastError == nil && lastRunFailedAccountCount == 0 && !lastRunTimedOut
    }

    /// Store accounts of the last finished run whose leg finished without
    /// failing (a timed-out run's partial result).
    var lastRunSyncedAccountCount: Int {
        max(0, lastRunAccountCount - lastRunFailedAccountCount - lastRunUnfinishedAccountCount)
    }

    /// Accounts still syncing, per provider.
    var inProgressCountByProvider: [ProviderType: Int] {
        var counts: [ProviderType: Int] = [:]
        for accountId in accountsInProgress {
            if let provider = providerByAccountId[accountId] {
                counts[provider, default: 0] += 1
            }
        }
        return counts
    }
}

// MARK: - Mode

enum SyncMode: Sendable {
    /// Apps, enrichment, reviews, phased. Used at foreground launch + pull-to-refresh.
    /// Reviews: the newest page of 10 per app.
    case full
    /// Apps + enrichment + phased, and the newest page of 10 reviews per app
    /// (one paged call, `links.next` never followed), to fit in background
    /// refresh and silent push budgets.
    case lightweight
}

// MARK: - Follow-up

/// Asks for a sync that starts only once whatever runs now has finished, so
/// it sees a change made meanwhile (e.g. an Apple ID session renewed by the
/// automatic sign-in, which a run already in flight skipped or failed).
@MainActor
protocol SyncFollowUpRequesting: AnyObject {
    /// Runs right away when nothing is in flight; otherwise schedules one
    /// more run after the current one. Repeated requests while one is
    /// scheduled share it.
    @discardableResult
    func requestFollowUpSync(mode: SyncMode, trigger: SyncTrigger, screen: AnalyticsScreen?) -> Task<Void, Never>
}

// MARK: - Service

/// Orchestrates background sync of accounts and their apps.
///
/// Per-account fetches run in parallel via TaskGroup; writes serialize through
/// the SwiftDataStorable actor. Coalesces concurrent `syncAll()` calls so
/// repeated invocations don't pile up.
@MainActor
final class SyncService: ObservableObject, SyncFollowUpRequesting {

    typealias AppleConnectionFactory = (AppleCredentials) -> any AppleAccountSyncing
    typealias GooglePlayConnectionFactory = (GooglePlayCredentials) -> any GooglePlayReleaseAlertsSyncConnecting
    /// The Growth adapter of an account (`nil` when its credentials are
    /// missing) and what its sync may fetch.
    typealias GrowthAdapterFactory = @MainActor (AccountModel) -> (adapter: (any GrowthServiceAdapter)?, options: GrowthSyncOptions)
    /// The Stores (category) sync of a store account, `nil` when its
    /// credentials are missing. Used only while `accountCategories` is ON.
    typealias StoresSyncFactory = @MainActor (AccountModel) -> (any StoresSyncing)?
    /// Rewrites the WidgetKit snapshot and reloads the timelines (plan H6).
    typealias WidgetSnapshotWriting = @MainActor (PersistentStorable) async -> Void

    static let shared = SyncService()

    @Published private(set) var state = SyncState()

    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let appleConnectionFactory: AppleConnectionFactory
    private let googlePlayConnectionFactory: GooglePlayConnectionFactory
    private let growthAdapterFactory: GrowthAdapterFactory
    private let storesSyncFactory: StoresSyncFactory
    /// The code host providers (`nil`: `BackendEnvironment.codeHostProviders`,
    /// read when a run starts so the fake data mode's swap applies).
    private let codeHostProviders: (any CodeHostProviderMaking)?
    private let widgetSnapshotWriter: WidgetSnapshotWriting
    private let firstAppsLoaded: FirstAppsLoadedTracker
    private let analytics: AnalyticsTracking
    /// Decides which stores sync (`isSynced(_:featureFlags:)`). Stored
    /// Google Play accounts sync whatever `googlePlayAccounts` says: that flag
    /// only gates adding new ones.
    private let featureFlags: FeatureFlags
    /// Which Apple ID sessions expired: their accounts are skipped by the
    /// background refresh (plan `apple-id-sign-in.md` D7).
    private let appleSessionStatus: AppleSessionStatusTracking
    /// Now's delivery step, after every leg.
    private let deliveryTargets: any DeliveryTargetsSyncing
    /// App Store Connect alerts: D9 (no local status
    /// notification for an app with a hook) and D12 (failed deliveries
    /// resent). `nil` in a unit-test host unless injected.
    private let appStorePush: (any AppStorePushSyncing)?
    /// The background run's status and review notifications.
    private let notificationScheduler: any SyncNotificationScheduling
    /// Each Google Play account's "Release and rollout alerts".
    private let releaseAlertsSettings: any GooglePlayReleaseAlertsSettingsStoring
    private let clock = ContinuousClock()
    private var rootTask: Task<Void, Never>?
    /// The deadline `rootTask` runs under (`nil`: none).
    private var rootTaskDeadline: ContinuousClock.Instant?
    /// A lightweight call with a deadline joined `rootTask` (a run without
    /// one): it schedules the background notifications at its end too.
    private var inFlightRunSchedulesNotifications = false
    /// Bumped by every run and by a run that stopped at its deadline, so a
    /// leg left running past it never marks its account in progress again.
    private var runGeneration = 0
    /// The run scheduled by `requestFollowUpSync` after `rootTask`.
    private var followUpTask: Task<Void, Never>?

    init(
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        appleConnectionFactory: AppleConnectionFactory? = nil,
        googlePlayConnectionFactory: GooglePlayConnectionFactory? = nil,
        growthAdapterFactory: GrowthAdapterFactory? = nil,
        storesSyncFactory: StoresSyncFactory? = nil,
        codeHostProviders: (any CodeHostProviderMaking)? = nil,
        widgetSnapshotWriter: WidgetSnapshotWriting? = nil,
        firstAppsLoaded: FirstAppsLoadedTracker? = nil,
        analytics: AnalyticsTracking? = nil,
        appleSessionStatus: AppleSessionStatusTracking? = nil,
        deliveryTargets: (any DeliveryTargetsSyncing)? = nil,
        appStorePush: (any AppStorePushSyncing)? = AppStorePushService.forSync,
        notificationScheduler: (any SyncNotificationScheduling)? = nil,
        releaseAlertsSettings: (any GooglePlayReleaseAlertsSettingsStoring)? = nil,
        featureFlags: FeatureFlags = .shared
    ) {
        self.appStorePush = appStorePush
        self.notificationScheduler = notificationScheduler ?? LocalSyncNotificationScheduler()
        self.storage = storage ?? SwiftDataStorable.shared
        self.releaseAlertsSettings = releaseAlertsSettings ?? GooglePlayReleaseAlertsSettingsStore(storage: self.storage)
        self.keychain = keychain
        self.appleConnectionFactory = appleConnectionFactory ?? { AppleAccountConnection(credentials: $0) }
        self.googlePlayConnectionFactory = googlePlayConnectionFactory ?? { GooglePlayAccountConnection(credentials: $0) }
        self.growthAdapterFactory = growthAdapterFactory ?? { account in
            (LiveGrowthAdapterFactory(keychain: keychain).makeAdapter(for: account),
             GrowthSyncOptions.options(for: account, keychain: keychain, auth: GoogleAuthService.shared))
        }
        self.storesSyncFactory = storesSyncFactory ?? { [storage, keychain] account in
            LiveStoresSyncFactory(keychain: keychain, storage: storage).makeSync(for: account)
        }
        self.codeHostProviders = codeHostProviders
        self.widgetSnapshotWriter = widgetSnapshotWriter ?? { await WidgetDashboardSnapshotWriter.write(storage: $0) }
        self.firstAppsLoaded = firstAppsLoaded ?? .shared
        self.analytics = analytics ?? AnalyticsService.shared
        self.featureFlags = featureFlags
        self.appleSessionStatus = appleSessionStatus ?? AppleSessionStatusStore.shared
        self.deliveryTargets = deliveryTargets ?? DeliveryTargetsSync(
            storage: self.storage, keychain: keychain, featureFlags: featureFlags,
            recorder: DeliveryRecorder(storage: self.storage, featureFlags: featureFlags)
        )
    }

    /// One account of a sync run with the connection built for it (`nil` when
    /// its credentials are missing).
    private enum PreparedAccount: @unchecked Sendable {
        case apple(AccountModel, (any AppleAccountSyncing)?)
        case googlePlay(AccountModel, (any GooglePlayReleaseAlertsSyncConnecting)?, GooglePlayReleaseAlertsMode)
        /// A Growth (Firebase) account, synced only while `accountCategories` is ON.
        case growth(AccountModel, (any GrowthServiceAdapter)?, GrowthSyncOptions)
        /// A code host account, synced only while its host's flag is ON
        /// (`isSynced`).
        case codeHost(AccountModel, (any CodeHostProviding)?)

        var account: AccountModel {
            switch self {
            case .apple(let account, _), .googlePlay(let account, _, _), .growth(let account, _, _), .codeHost(let account, _):
                return account
            }
        }
    }

    /// Fire-and-forget. Safe to call repeatedly — already-running syncs are coalesced
    /// (subsequent callers receive the same in-flight Task and can await it if needed).
    ///
    /// Each run (not a coalesced call) is tracked as a `sync` action with its
    /// `trigger`, on `screen` (`nil` for the background task).
    ///
    /// - Parameters:
    ///   - trigger: what asked for the run. Defaults to `background` for a
    ///     lightweight run, `foreground` otherwise.
    ///   - screen: the screen that asked for it, if any.
    ///   - deadline: when the run must be over (a silent push's background
    ///     time). Past it the run stops waiting for the legs still running
    ///     (and cancels them), keeps what the finished ones brought, always
    ///     schedules their notifications (lightweight) and skips the
    ///     network post-steps. `nil` (the default): no limit, as before. A
    ///     call coalesced into a run in flight doesn't change that run's
    ///     legs; a call with a deadline joining a run without one waits for
    ///     it only until its deadline (see `syncAll(...deadline:)`).
    @discardableResult
    func syncAll(mode: SyncMode = .full, trigger: SyncTrigger? = nil, screen: AnalyticsScreen? = .home) -> Task<Void, Never> {
        syncAll(mode: mode, trigger: trigger, screen: screen, deadline: nil)
    }

    /// `syncAll(mode:trigger:screen:)`, bounded by `deadline` (see above).
    ///
    /// A call with a deadline (a silent push) that finds a run without one
    /// in flight (e.g. a foreground sync still running when the app went to
    /// the background) doesn't start a second run and doesn't wait for that
    /// one blindly: its task waits for the run only until `deadline`, then
    /// returns while the run goes on (`state.isSyncing` still `true`). A
    /// lightweight caller also makes that run schedule the background
    /// notifications when it finishes, as its own run would have.
    @discardableResult
    func syncAll(mode: SyncMode, trigger: SyncTrigger?, screen: AnalyticsScreen?,
                 deadline: ContinuousClock.Instant?) -> Task<Void, Never> {
        if let rootTask {
            guard let deadline, rootTaskDeadline == nil else {
                Log.print.info("[Sync] syncAll coalesced into in-flight sync")
                return rootTask
            }
            if mode == .lightweight { inFlightRunSchedulesNotifications = true }
            Log.print.notice("[Sync] syncAll with a deadline joined an in-flight sync without one: waiting for it until the deadline")
            return Task {
                let finished = await Self.wait(for: rootTask, until: deadline)
                if !finished {
                    Log.print.notice("[Sync] Deadline reached while the joined sync is still running: returning without it")
                }
            }
        }
        let trigger = trigger ?? (mode == .lightweight ? .background : .foreground)
        inFlightRunSchedulesNotifications = false
        let task = Task { [weak self] in
            await self?.performSyncAll(mode: mode, trigger: trigger, screen: screen, deadline: deadline)
            self?.rootTask = nil
            self?.rootTaskDeadline = nil
        }
        rootTask = task
        rootTaskDeadline = deadline
        return task
    }

    /// Waits for `task` until `deadline`: `true` when it finished first.
    /// Never cancels `task`; cancelling the caller ends the wait.
    private nonisolated static func wait(for task: Task<Void, Never>, until deadline: ContinuousClock.Instant) async -> Bool {
        let (events, continuation) = AsyncStream.makeStream(of: Bool.self)
        let waiter = Task.detached {
            await task.value
            continuation.yield(true)
        }
        let timer = Task.detached {
            try? await Task.sleep(until: deadline, clock: .continuous)
            continuation.yield(false)
        }
        var finished = false
        for await event in events {
            finished = event
            break
        }
        timer.cancel()
        waiter.cancel()
        continuation.finish()
        return finished
    }

    /// Unlike `syncAll`, never joins the run in flight (which started before
    /// the caller's change): waits for it, then starts a new one.
    @discardableResult
    func requestFollowUpSync(mode: SyncMode = .full, trigger: SyncTrigger = .foreground, screen: AnalyticsScreen? = nil) -> Task<Void, Never> {
        guard let inFlight = rootTask else {
            return syncAll(mode: mode, trigger: trigger, screen: screen)
        }
        if let followUpTask {
            Log.print.info("[Sync] Follow-up sync already scheduled")
            return followUpTask
        }
        Log.print.info("[Sync] Follow-up sync scheduled after the in-flight sync")
        let task = Task { [weak self] in
            await inFlight.value
            guard let self else { return }
            // Cleared first: a request made during the follow-up run gets
            // its own follow-up.
            self.followUpTask = nil
            await self.syncAll(mode: mode, trigger: trigger, screen: screen).value
        }
        followUpTask = task
        return task
    }

    // MARK: - Private (MainActor)

    private func performSyncAll(mode: SyncMode, trigger: SyncTrigger, screen: AnalyticsScreen?,
                                deadline: ContinuousClock.Instant?) async {
        let startedAt = clock.now
        let outcome = await runSyncAll(mode: mode, deadline: deadline)
        trackSync(outcome, trigger: trigger, screen: screen, duration: clock.now - startedAt)
    }

    /// What a run did, for its `sync` analytics event.
    struct RunOutcome: Equatable {
        var accountCount = 0
        var failedCount = 0
        /// Set when the run failed as a whole or any account leg failed.
        var errorCategory: AnalyticsErrorCategory?

        var succeeded: Bool { errorCategory == nil && failedCount == 0 }
    }

    /// The `sync` action of a finished run (pure, unit tested).
    static func syncEvent(
        _ outcome: RunOutcome,
        trigger: SyncTrigger,
        screen: AnalyticsScreen?,
        duration: Duration
    ) -> AnalyticsEvent {
        var parameters: [String: AnalyticsValue] = [
            AnalyticsParameterKey.trigger: .string(trigger.rawValue),
            AnalyticsParameterKey.durationBucket: .string(AnalyticsDurationBucket(duration: duration).rawValue),
            AnalyticsParameterKey.count: .int(outcome.accountCount),
            AnalyticsParameterKey.failedCount: .int(outcome.failedCount)
        ]
        if let category = outcome.errorCategory {
            parameters.merge(category.parameters) { _, new in new }
        }
        return .action(.sync, on: screen, result: outcome.succeeded ? .success : .failure, parameters: parameters)
    }

    private func trackSync(_ outcome: RunOutcome, trigger: SyncTrigger, screen: AnalyticsScreen?, duration: Duration) {
        analytics.track(Self.syncEvent(outcome, trigger: trigger, screen: screen, duration: duration))
    }

    private func runSyncAll(mode: SyncMode, deadline: ContinuousClock.Instant? = nil) async -> RunOutcome {
        runGeneration += 1
        let generation = runGeneration
        var started = state
        started.isSyncing = true
        started.lastError = nil
        started.lastRunMode = mode
        started.lastRunAccountCount = 0
        started.lastRunFailedAccountCount = 0
        started.lastRunErrorCategory = nil
        started.lastRunTimedOut = false
        started.lastRunUnfinishedAccountCount = 0
        started.runAccountCount = 0
        started.runCompletedAccountCount = 0
        state = started

        let accounts: [AccountModel]
        do {
            let all: [AccountModel] = try await storage.fetchAll(AccountModel.self)
            accounts = all.filter { Self.isSynced($0, featureFlags: featureFlags) }
                .filter { mode != .lightweight || !isAppleSessionExpired($0) }
        } catch {
            state.lastError = error.userFacingMessage
            state.lastRunErrorCategory = .storage
            state.isSyncing = false
            Log.print.error("[Sync] Failed to load accounts: \(error.localizedDescription)")
            return RunOutcome(errorCategory: .storage)
        }

        guard !accounts.isEmpty else {
            state.isSyncing = false
            state.lastSyncedAt = .now
            await widgetSnapshotWriter(storage)
            return RunOutcome()
        }

        // Build the per-account connections on MainActor (Keychain isn't Sendable).
        // The connections themselves are Sendable so they're safe to ship to detached work.
        // Code host accounts sync what Today and the Running Pipelines widget
        // show (`CodeHostAccountSync`).
        let codeHostProviders = self.codeHostProviders ?? BackendEnvironment.codeHostProviders
        // Google Play release and rollout alerts follow Settings › Push ›
        // Google Play ("Release and rollout alerts", ON by default).
        let releaseAlertsOff = accounts.contains { $0.providerType == .googlePlay }
            ? await releaseAlertsSettings.offAccountIds() : []
        let prepared: [PreparedAccount] = accounts.compactMap { account -> PreparedAccount? in
            let key = "credentials.\(account.id)"
            switch account.providerType {
            case .github, .gitlab, .azureDevOps:
                return .codeHost(account, codeHostProviders.makeProvider(for: account, keychain: keychain))
            case .googlePlay:
                let creds: GooglePlayCredentials? = keychain.object(forKey: key)
                let releaseAlerts = GooglePlayReleaseAlertsMode.resolve(isToggleOn: !releaseAlertsOff.contains(account.id))
                return .googlePlay(account, creds.map(googlePlayConnectionFactory), releaseAlerts)
            case .firebase:
                let growth = growthAdapterFactory(account)
                return .growth(account, growth.adapter, growth.options)
            case .apple:
                let creds: AppleCredentials? = keychain.object(forKey: key)
                return .apple(account, creds.map(appleConnectionFactory))
            }
        }
        // Stores (flag `accountCategories`): the apps of every store account,
        // after its per-store leg. Never the per-app records: a Google Play
        // per-app read opens a Play edit (`StoresSyncing`).
        let storesSyncs: [String: any StoresSyncing] = featureFlags.isEnabled(.accountCategories)
            ? Dictionary(accounts.filter { $0.providerType.category == .stores }.compactMap { account in storesSyncFactory(account).map { (account.id, $0) } }, uniquingKeysWith: { first, _ in first })
            : [:]
        // The review prompt's transition counts the store accounts only, as
        // before Growth accounts were synced: a Growth leg never changes it.
        let storeAccountIds = Set(accounts.filter { $0.providerType.category == .stores }.map(\.id))
        state.lastRunAccountCount = storeAccountIds.count
        state.providerByAccountId = Dictionary(accounts.map { ($0.id, $0.providerType) }, uniquingKeysWith: { first, _ in first })
        state.runAccountCount = prepared.count

        let playCount = accounts.filter { $0.providerType == .googlePlay }.count
        let growthCount = accounts.filter { $0.providerType == .firebase }.count
        let codeHostCount = accounts.filter { $0.providerType.codeHost != nil }.count
        Log.print.notice("[Sync] Starting \(mode == .lightweight ? "lightweight " : "")parallel sync for \(accounts.count - playCount - growthCount - codeHostCount) Apple, \(playCount) Google Play, \(growthCount) Growth and \(codeHostCount) code host account(s)")
        #if DEBUG
        await postDebugSyncStartedNotification(mode: mode, accountCount: accounts.count)
        #endif
        let storage = self.storage
        // Now's signing step (certificates and profiles) runs with each
        // App Store Connect leg.
        let syncsSigningAssets = true
        // Timing logs (public: provider and index only, never the account's
        // name or id) for the background runs, whose time is bounded.
        let logsTimings = mode == .lightweight
        #if DEBUG
        let fakeLegDelay = Self.fakeSyncLegDelay
        let legCount = Double(prepared.count)
        #endif

        let legs: [Leg] = prepared.enumerated().map { index, item in
            let account = item.account
            let accountId = account.id
            let label = "\(index + 1)/\(prepared.count) \(account.providerType.rawValue)"
            let stores = storesSyncs[accountId]
            return Leg(accountId: accountId, label: label) { [weak self] in
                await self?.markInProgress(accountId, started: true, generation: generation)
                #if DEBUG
                // Fake data mode only: spreads the legs' ends over the delay
                // so the Home sync card can be looked at mid-run.
                if fakeLegDelay > 0 {
                    try? await Task.sleep(for: .seconds(fakeLegDelay * Double(index + 1) / legCount))
                }
                #endif
                let legStart = ContinuousClock.now
                let change = await SyncService.runLeg(item, storage: storage, mode: mode,
                                                      syncsSigningAssets: syncsSigningAssets)
                // Not after a leg that failed on credentials: the
                // Stores call would fail the same way (and, for an Apple
                // ID session, ask again for what was just refused).
                if let stores, !change.failedOnCredentials(accountId: accountId), !Task.isCancelled {
                    let storesStart = ContinuousClock.now
                    await SyncService.runStoresAppsSync(stores, accountId: accountId)
                    if logsTimings {
                        Log.print.notice("[Sync] Leg \(label, privacy: .public) stores apps in \((ContinuousClock.now - storesStart).seconds, format: .fixed(precision: 1), privacy: .public) s")
                    }
                }
                if logsTimings {
                    let outcome = change.failedAccountIds.contains(accountId) ? "failed" : "ok"
                    Log.print.notice("[Sync] Leg \(label, privacy: .public) \(outcome, privacy: .public) in \((ContinuousClock.now - legStart).seconds, format: .fixed(precision: 1), privacy: .public) s (\(account.name, privacy: .private))")
                }
                await self?.markInProgress(accountId, started: false, generation: generation)
                return change
            }
        }

        let changes: SyncChange
        let unfinished: [Leg]
        if let deadline {
            (changes, unfinished) = await Self.collect(legs, until: deadline)
        } else {
            changes = await withTaskGroup(of: SyncChange.self) { group -> SyncChange in
                for leg in legs {
                    group.addTask { await leg.run() }
                }
                var aggregate = SyncChange()
                for await change in group { aggregate = aggregate + change }
                return aggregate
            }
            unfinished = []
        }
        let timedOut = !unfinished.isEmpty
        if timedOut {
            // Legs left running never touch this run's state again.
            runGeneration += 1
            let labels = unfinished.map(\.label).joined(separator: ", ")
            Log.print.warning("[Sync] Deadline reached: \(unfinished.count, privacy: .public) leg(s) unfinished (\(labels, privacy: .public)); keeping the finished ones")
        }

        // One mutation, so observers see the failure count together with the
        // end of the run (the review prompt reacts to this transition).
        let unfinishedIds = Set(unfinished.map(\.accountId))
        var finished = state
        finished.lastRunFailedAccountCount = changes.failedAccountIds.intersection(storeAccountIds).count
        finished.lastRunErrorCategory = changes.dominantFailureCategory
        finished.lastRunTimedOut = timedOut
        finished.lastRunUnfinishedAccountCount = unfinishedIds.intersection(storeAccountIds).count
        finished.accountsInProgress.subtract(unfinishedIds)
        finished.lastSyncedAt = .now
        finished.isSyncing = false
        state = finished
        // Activation milestone: the first leg that brought at least one app.
        if let first = changes.loadedApps.first(where: { $0.count > 0 }) {
            await firstAppsLoaded.recordAppsLoaded(count: first.count, provider: first.provider, on: .home)
        }

        let outcome = RunOutcome(
            accountCount: accounts.count,
            failedCount: changes.failedAccountIds.count + unfinishedIds.count,
            errorCategory: changes.dominantFailureCategory
        )
        if let deadline {
            await finishBoundedRun(changes, mode: mode, deadline: deadline, timedOut: timedOut, logsTimings: logsTimings)
            Log.print.notice("[Sync] syncAll completed\(timedOut ? " (partial)" : "", privacy: .public)")
            return outcome
        }

        await timed("widget icons", logs: logsTimings) { await self.preloadWidgetIcons() }
        await timed("widget snapshot", logs: logsTimings) { await self.widgetSnapshotWriter(storage) }
        // Today's deliveries: the store builds of the apps a watched
        // repository delivers to (`DeliveryTargetsSync`).
        await timed("delivery targets", logs: logsTimings) {
            await self.deliveryTargets.run(failedAccountIds: changes.failedAccountIds, notifies: mode == .lightweight)
        }
        // Favorite / archived marks of a restored backup, once the rows
        // they belong to exist (plan `full-backup.md` §6.5).
        await BackupPendingAppFlagsStore(storage: storage).applyPending()

        // "Fake push": surface status changes and new reviews as local
        // notifications, but only for background (lightweight) syncs — in the
        // foreground the user already sees these updates on screen.
        // App Store Connect alerts: an app with a
        // webhook already got its status change pushed in real time (D9), and
        // the deliveries the relay missed are resent (D12).
        var statusChanges = changes.statusChanges
        if let appStorePush {
            statusChanges = AppStorePushSyncRules.statusChangesToNotify(statusChanges, hookedAppKeys: await appStorePush.hookedAppKeys())
            await timed("app store push", logs: logsTimings) { await appStorePush.syncDidFinish() }
        }
        // A silent push that joined this (foreground) run while the app was
        // in the background wanted its notifications too.
        if mode == .lightweight || inFlightRunSchedulesNotifications {
            if mode != .lightweight {
                Log.print.notice("[Sync] Scheduling the background notifications a joined silent push asked for")
            }
            inFlightRunSchedulesNotifications = false
            await notificationScheduler.scheduleStatusChanges(statusChanges)
            await notificationScheduler.scheduleNewReviews(changes.newReviews)
            await notificationScheduler.scheduleReleaseAlerts(changes.releaseAlerts)
        }

        Log.print.notice("[Sync] syncAll completed")
        return outcome
    }

    /// The end of a run with a deadline: the notifications first (they are
    /// what a background wake is for), then the post-steps while time is
    /// left. Each post-step is skipped when no time is left and otherwise
    /// runs only until the deadline, where it is cancelled and the run ends
    /// normally: the notifications are already scheduled and the next run
    /// does the rest. A step past the run's deadline would push the whole
    /// background wake past the time iOS gives it.
    ///
    /// Order: the widget snapshot first (local, what the widgets show); then
    /// Today's deliveries (they post notifications) and the App Store push
    /// recovery (D12: alerts the relay missed), before the widget icons,
    /// which are cosmetic (the widget shows a placeholder until the
    /// next run caches them).
    private func finishBoundedRun(_ changes: SyncChange, mode: SyncMode, deadline: ContinuousClock.Instant,
                                  timedOut: Bool, logsTimings: Bool) async {
        var statusChanges = changes.statusChanges
        if let appStorePush {
            statusChanges = AppStorePushSyncRules.statusChangesToNotify(statusChanges, hookedAppKeys: await appStorePush.hookedAppKeys())
        }
        if mode == .lightweight {
            await notificationScheduler.scheduleStatusChanges(statusChanges)
            await notificationScheduler.scheduleNewReviews(changes.newReviews)
            await notificationScheduler.scheduleReleaseAlerts(changes.releaseAlerts)
            Log.print.notice("[Sync] Scheduled \(statusChanges.count, privacy: .public) status change(s), \(changes.newReviews.count, privacy: .public) new review(s) and \(changes.releaseAlerts.count, privacy: .public) release alert(s)")
        }

        func hasTime(_ step: String) -> Bool {
            guard !timedOut, clock.now < deadline, !Task.isCancelled else {
                Log.print.notice("[Sync] Post-step \(step, privacy: .public) skipped: no time left")
                return false
            }
            return true
        }
        // First among the post-steps (it is local and what the widgets
        // show), but bounded like the others: a snapshot that overruns
        // the deadline is no longer waited for. Its files are written
        // atomically (`WidgetDashboardSnapshotStore.save`), so an abandoned
        // write leaves the previous snapshot or the new one, never a torn file.
        if hasTime("widget snapshot") {
            await timed("widget snapshot", until: deadline, logs: logsTimings) { [weak self] in
                guard let self else { return }
                await self.widgetSnapshotWriter(self.storage)
            }
        }
        let failedAccountIds = changes.failedAccountIds
        if hasTime("delivery targets") {
            await timed("delivery targets", until: deadline, logs: logsTimings) { [weak self] in
                await self?.deliveryTargets.run(failedAccountIds: failedAccountIds, notifies: mode == .lightweight)
            }
        }
        if appStorePush != nil, hasTime("app store push") {
            await timed("app store push", until: deadline, logs: logsTimings) { [weak self] in
                await self?.appStorePush?.syncDidFinish()
            }
        }
        if hasTime("widget icons") {
            await timed("widget icons", until: deadline, logs: logsTimings) { [weak self] in
                await self?.preloadWidgetIcons()
            }
        }
    }

    /// Runs `body` until `deadline` at most: then it is cancelled and no
    /// longer waited for (a step that ignores cancellation finishes on its
    /// own, unobserved). Cancelling the calling task stops it the same way.
    private func timed(_ step: String, until deadline: ContinuousClock.Instant, logs: Bool,
                       _ body: @escaping @MainActor @Sendable () async -> Void) async {
        let start = clock.now
        let finished = await Self.race(body, until: deadline)
        guard finished else {
            Log.print.notice("[Sync] Post-step \(step, privacy: .public) stopped at the deadline after \((self.clock.now - start).seconds, format: .fixed(precision: 1), privacy: .public) s")
            return
        }
        if logs {
            Log.print.notice("[Sync] Post-step \(step, privacy: .public) in \((self.clock.now - start).seconds, format: .fixed(precision: 1), privacy: .public) s")
        }
    }

    /// `true` when `body` finished before `deadline`; otherwise (or when the
    /// calling task is cancelled) `body` is cancelled and `false` returned
    /// right away, without waiting for it to stop.
    private static func race(_ body: @escaping @MainActor @Sendable () async -> Void,
                             until deadline: ContinuousClock.Instant) async -> Bool {
        enum Event: Sendable { case finished, deadline }
        let (events, continuation) = AsyncStream.makeStream(of: Event.self)
        let work = Task { @MainActor in
            await body()
            continuation.yield(.finished)
        }
        let timer = Task.detached {
            try? await Task.sleep(until: deadline, clock: .continuous)
            continuation.yield(.deadline)
        }
        // `nil`: the calling task was cancelled.
        var first: Event?
        for await event in events {
            first = event
            break
        }
        timer.cancel()
        continuation.finish()
        guard first == .finished else {
            work.cancel()
            return false
        }
        return true
    }

    /// Runs `body`, logging how long it took when `logs`.
    private func timed(_ step: String, logs: Bool, _ body: () async -> Void) async {
        let start = clock.now
        await body()
        if logs {
            Log.print.notice("[Sync] Post-step \(step, privacy: .public) in \((self.clock.now - start).seconds, format: .fixed(precision: 1), privacy: .public) s")
        }
    }

    /// One account leg of a run: the provider's sync, then its Stores apps.
    private struct Leg: Sendable {
        let accountId: String
        /// "3/12 apple": index and provider, never the account's name.
        let label: String
        let run: @Sendable () async -> SyncChange
    }

    /// Runs every leg and waits for them until `deadline`: then the legs
    /// still running are cancelled and no longer waited for (a Rust core
    /// call doesn't stop on cancellation; the leg checks it before writing).
    /// Returns what the finished legs brought and the unfinished legs.
    /// Cancelling the calling task ends the wait the same way.
    private nonisolated static func collect(_ legs: [Leg], until deadline: ContinuousClock.Instant) async -> (SyncChange, [Leg]) {
        enum Event: Sendable {
            case finished(Int, SyncChange)
            case deadline
        }
        guard !legs.isEmpty else { return (SyncChange(), []) }
        let (events, continuation) = AsyncStream.makeStream(of: Event.self)
        let tasks = legs.enumerated().map { index, leg in
            Task.detached {
                let change = await leg.run()
                continuation.yield(.finished(index, change))
            }
        }
        let timer = Task.detached {
            try? await Task.sleep(until: deadline, clock: .continuous)
            continuation.yield(.deadline)
        }
        var aggregate = SyncChange()
        var pending = Set(legs.indices)
        loop: for await event in events {
            switch event {
            case let .finished(index, change):
                aggregate = aggregate + change
                pending.remove(index)
                if pending.isEmpty { break loop }
            case .deadline:
                break loop
            }
        }
        timer.cancel()
        continuation.finish()
        for index in pending { tasks[index].cancel() }
        return (aggregate, pending.sorted().map { legs[$0] })
    }

    /// The provider's sync of one account.
    private nonisolated static func runLeg(_ item: PreparedAccount, storage: PersistentStorable, mode: SyncMode,
                                           syncsSigningAssets: Bool) async -> SyncChange {
        switch item {
        case let .apple(account, connection):
            return await runAccountSync(account: account, connection: connection, storage: storage, mode: mode,
                                        syncsSigningAssets: syncsSigningAssets)
        case let .googlePlay(account, connection, releaseAlerts):
            return await runGooglePlaySync(account: account, connection: connection, storage: storage, mode: mode,
                                           releaseAlerts: releaseAlerts)
        case let .growth(account, adapter, options):
            return await GrowthAccountSync(account: account, adapter: adapter, options: options, storage: storage,
                                           mode: mode).run()
        case let .codeHost(account, provider):
            return await runCodeHostSync(account: account, provider: provider, storage: storage)
        }
    }

    /// Which accounts the app sync covers: the stores always, Growth
    /// (Firebase) accounts only while `accountCategories` is ON (their screens
    /// read the cache then; with the flag OFF they load everything live) and the
    /// code host accounts always: Now and the Running Pipelines widget read
    /// what their leg stores.
    nonisolated static func isSynced(_ account: AccountModel, featureFlags: FeatureFlags) -> Bool {
        switch account.providerType {
        case .apple, .googlePlay, .github, .gitlab, .azureDevOps: return true
        case .firebase: return featureFlags.isEnabled(.accountCategories)
        }
    }

    /// An account added with "Sign in with Apple ID" whose session App Store
    /// Connect stopped accepting. A background task can't ask for a 2FA code,
    /// so the lightweight (background) run leaves it alone until the user
    /// signs in again (plan D7); a foreground run still tries, which surfaces
    /// the sign-in prompt.
    private func isAppleSessionExpired(_ account: AccountModel) -> Bool {
        guard account.isAppleIdSession,
              let reference = AppleSessionReferences.reference(of: account, keychain: keychain) else { return false }
        let expired = appleSessionStatus.isExpired(appleId: reference.appleId)
        if expired {
            Log.print.info("[Sync] Skipping \(account.id, privacy: .public): its Apple ID session expired")
        }
        return expired
    }

    /// Caches app icons into the shared App Group container so the widget can
    /// render real icons instead of placeholders.
    private func preloadWidgetIcons() async {
        let apps: [AppModel] = (try? await storage.fetchAll(AppModel.self)) ?? []
        // Include per-platform icons so the WidgetKit extension (which can't fetch
        // at render time) has the bytes cached for each awaiting platform's row.
        // `WidgetIconCache.preload` dedups via a Set.
        var iconURLs = apps.flatMap { app -> [String] in
            var urls: [String] = []
            if let icon = app.iconUrl { urls.append(icon) }
            for version in (app.platformVersions ?? []) + (app.awaitingVersions ?? []) {
                if let icon = version.iconUrl { urls.append(icon) }
            }
            return urls
        }
        // Google Play apps live in one cached list per account.
        let playLists: [[GooglePlayAppItem]] = (try? await storage.fetchAll([GooglePlayAppItem].self)) ?? []
        iconURLs += playLists.flatMap { $0.compactMap(\.iconUrl) }
        await WidgetIconCache.preload(iconURLs: iconURLs)
    }

    #if DEBUG
    private func postDebugSyncStartedNotification(mode: SyncMode, accountCount: Int) async {
        // Only surface the "sync started" notification when the app is in the
        // background — a banner while the user is actively using the app is noise.
        guard UIApplication.shared.applicationState == .background else { return }

        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        let allowed: Bool
        switch settings.authorizationStatus {
        case .notDetermined, .denied:
            // Never asks: the permission is asked only in the push
            // onboarding's permission step.
            allowed = false
        case .authorized, .provisional, .ephemeral:
            allowed = true
        @unknown default:
            allowed = false
        }
        guard allowed else { return }

        let content = UNMutableNotificationContent()
        content.title = mode == .lightweight ? "Background sync started" : "Sync started"
        content.body = "Syncing \(accountCount) account\(accountCount == 1 ? "" : "s")"
        content.sound = nil

        let request = UNNotificationRequest(
            identifier: "sync.started.\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        try? await center.add(request)
    }
    #endif

    private func markInProgress(_ accountId: String, started: Bool, generation: Int) {
        guard generation == runGeneration else { return }
        if started {
            state.accountsInProgress.insert(accountId)
        } else {
            state.accountsInProgress.remove(accountId)
            state.runCompletedAccountCount += 1
        }
    }

    #if DEBUG
    /// `-StackFakeSyncLegDelay <seconds>` (fake data mode only): the run's
    /// legs end one after another over that many seconds. `0` otherwise.
    static var fakeSyncLegDelay: Double {
        guard FakeDataMode.current.isEnabled else { return 0 }
        return max(0, UserDefaults.standard.double(forKey: "StackFakeSyncLegDelay"))
    }
    #endif

    // MARK: - Private (off MainActor)

    /// The Stores leg of a store account (flag `accountCategories`): its apps
    /// only (`syncStoreApps`). A failure is logged and never fails the
    /// account's leg: the per-store leg still decides the run's outcome.
    private nonisolated static func runStoresAppsSync(_ stores: any StoresSyncing, accountId: String) async {
        do {
            try await stores.syncApps()
        } catch {
            Log.print.error("[Sync] Stores apps of \(accountId, privacy: .public) failed, cache kept: \(error.localizedDescription, privacy: .public)")
        }
    }

    private nonisolated static func runCodeHostSync(
        account: AccountModel,
        provider: (any CodeHostProviding)?,
        storage: PersistentStorable
    ) async -> SyncChange {
        guard let provider else {
            Log.print.error("[Sync] No credentials for a \(account.providerType.rawValue, privacy: .public) account")
            await saveMetadata(storage: storage, accountId: account.id, appsSynced: 0,
                               error: String(localized: "No credentials found for this account."))
            return .failed(accountId: account.id, category: .invalidCredentials)
        }
        return await CodeHostAccountSync(account: account, provider: provider, storage: storage).run()
    }

    private nonisolated static func runGooglePlaySync(
        account: AccountModel,
        connection: (any GooglePlayReleaseAlertsSyncConnecting)?,
        storage: PersistentStorable,
        mode: SyncMode,
        releaseAlerts: GooglePlayReleaseAlertsMode
    ) async -> SyncChange {
        guard let connection else {
            Log.print.error("[Sync] No credentials for \(account.name)")
            await saveMetadata(storage: storage, accountId: account.id, appsSynced: 0, error: "Missing credentials")
            return .failed(accountId: account.id, category: .invalidCredentials)
        }
        // The edit-based rollout read only for an account with its alerts ON.
        return await GooglePlayAccountSync(account: account, connection: connection, storage: storage, mode: mode,
                                           releaseAlerts: releaseAlerts,
                                           rolloutReader: releaseAlerts == .on ? connection : nil).run()
    }

    private nonisolated static func runAccountSync(
        account: AccountModel,
        connection: (any AppleAccountSyncing)?,
        storage: PersistentStorable,
        mode: SyncMode,
        syncsSigningAssets: Bool = false
    ) async -> SyncChange {
        guard let connection else {
            Log.print.error("[Sync] No credentials for \(account.name)")
            await saveMetadata(storage: storage, accountId: account.id, appsSynced: 0, error: "Missing credentials")
            return .failed(accountId: account.id, category: .invalidCredentials)
        }

        do {
            // Validate once up front so the connection seeds `self.provider` before
            // the concurrent `enrichApps` task group runs. Without this, each
            // parallel Swift-only fetch sees a nil provider and lazily re-validates,
            // racing ~1 validate per app (the residual storm from #84). One validate
            // here keeps the count at exactly 1 per account per sync in both flag
            // states. A thrown error is handled by the surrounding catch, which
            // already persists metadata with the error.
            try await connection.validateCredentials()
            let fetchedApps = try await connection.syncApps(accountId: account.id, store: SwiftDataBlobStore(storage: storage))
            // Per-app export scope: for imported accounts restricted to a subset,
            // excluded apps are never derived, enriched, or persisted (nil/empty
            // ⇒ allowsApp returns true, so unrestricted accounts pay ~zero cost).
            let remoteApps = fetchedApps.filter { account.allowsApp(bundleId: $0.bundleId) }
            let allCached: [AppModel] = (try? await storage.fetchAll(AppModel.self)) ?? []

            // Purge already-persisted rows that are now excluded (covers a
            // re-import or a tightened scope), cascading their versions/reviews.
            await purgeExcludedApps(
                account: account,
                cachedApps: allCached.filter { $0.accountId == account.id },
                storage: storage
            )

            let cachedMap = Dictionary(uniqueKeysWithValues:
                allCached.filter { $0.accountId == account.id }.map { ($0.id, $0) }
            )

            let baseApps: [AppModel] = remoteApps.map { info in
                let cached = cachedMap[info.id]
                return AppModel(
                    id: info.id,
                    name: info.name,
                    bundleId: info.bundleId,
                    platform: info.platform,
                    accountId: account.id,
                    iconUrl: cached?.iconUrl,
                    appStoreState: cached?.appStoreState,
                    versionString: cached?.versionString,
                    lastModifiedDate: cached?.lastModifiedDate,
                    isArchived: cached?.isArchived ?? false,
                    isFavorite: cached?.isFavorite ?? false
                )
            }

            // Lightweight: a multi-platform app whose per-platform icons are
            // all cached reuses them instead of reading its builds (the Rust
            // core's builds call pages through every build of the app).
            let cachedPlatformIcons: [String: [AppPlatform: String]] = mode == .lightweight
                ? cachedMap.mapValues(Self.cachedPlatformIcons(of:))
                : [:]
            let (enriched, versionIdByAppId) = await enrichApps(
                baseApps.filter { !$0.isArchived },
                connection: connection,
                cachedPlatformIcons: cachedPlatformIcons
            )
            let enrichedMap = Dictionary(uniqueKeysWithValues: enriched.map { ($0.id, $0) })
            let finalApps = baseApps.map { enrichedMap[$0.id] ?? $0 }

            // A leg cancelled at the run's deadline writes nothing more: the
            // next run still sees the status changes (and new reviews) this
            // one can no longer notify.
            try Task.checkCancellation()
            var change = SyncChange()

            for app in finalApps {
                do {
                    try await storage.save(app, id: "\(account.id).\(app.id)")
                } catch {
                    Log.print.error("[Sync] Save failed for \(app.name): \(error.localizedDescription)")
                }
            }

            // Detect status transitions vs. the previously cached state. Only
            // apps that had a prior status and genuinely changed count — new apps
            // (and the first sync) are intentionally skipped.
            for app in finalApps where !app.isArchived {
                if let previous = cachedMap[app.id]?.appStoreState,
                   let current = app.appStoreState,
                   previous != current {
                    change.statusChanges.append(
                        SyncChange.StatusChange(
                            accountId: account.id,
                            appId: app.id,
                            appName: app.name,
                            status: SyncChange.StatusLabel(appStore: current)
                        )
                    )
                }
            }

            let activeApps = finalApps.filter { !$0.isArchived }
            let phasedSaved = await syncPhased(
                for: activeApps,
                versionIdByAppId: versionIdByAppId,
                connection: connection,
                storage: storage
            )

            // Reviews are synced in both modes so the widget's Recent Reviews
            // stays fresh: the newest page of 10 per app, one request each. A
            // smaller background page missed the new-review notifications of
            // busier apps between two silent pushes.
            let reviewResult = await syncReviews(
                for: activeApps,
                limit: 10,
                connection: connection,
                storage: storage
            )
            change.newReviews = reviewResult.new
            change.loadedApps = [SyncChange.LoadedApps(provider: account.providerType, count: finalApps.count)]

            await saveMetadata(
                storage: storage,
                accountId: account.id,
                appsSynced: finalApps.count,
                error: nil
            )
            // Self-heal: a fully successful sync proves the agreements are no
            // longer blocking, so clear any previously detected flag.
            await setPendingAgreements(false, storage: storage, accountId: account.id)
            // Today: the certificates and profiles, throttled; a failure
            // keeps the stored ones and never fails the leg.
            var rules = account
            rules.fillMissingRules()
            if syncsSigningAssets, rules.canView(.provisioning) {
                await AppleSigningAssetsSync(accountId: account.id, fetcher: connection, storage: storage).run()
            }
            let modeLabel = mode == .lightweight ? "lightweight" : "full"
            Log.print.notice("[Sync] \(account.name): \(finalApps.count) apps, \(reviewResult.saved) reviews, \(phasedSaved) phased (\(modeLabel))")
            return change
        } catch is CancellationError {
            // Cancelled at the run's deadline: not an account error.
            Log.print.notice("[Sync] An App Store Connect leg was cancelled before saving")
            return .failed(accountId: account.id, category: .unknown)
        } catch {
            await saveMetadata(
                storage: storage,
                accountId: account.id,
                appsSynced: 0,
                error: error.userFacingMessage
            )
            if AppleAPIErrorTranslator.isPendingAgreement(error) {
                logAgreementProbe(error, accountName: account.name)
                await setPendingAgreements(true, storage: storage, accountId: account.id)
            }
            // Offline-first contract: a transient/non-agreement error must NOT
            // clear a previously-set flag, so we only clear on a clean sync.
            Log.print.error("[Sync] \(account.name) failed: \(error.localizedDescription)")
            return .failed(accountId: account.id, category: AnalyticsErrorCategory(connectionError: error))
        }
    }

    /// Logs the raw 403 fields so we can calibrate the exact ASC agreement code
    /// against a live response (see TODO(#73) in AppleAPIErrorTranslator).
    private nonisolated static func logAgreementProbe(_ error: Error, accountName: String) {
        if case StackCoreRust.StackError.Http(let status, let message) = error {
            let decoded = AppleAPIErrorTranslator.decodeFirstError(fromBody: message)
            let code = decoded?.code ?? "<none>"
            let detail = decoded?.detail ?? "<none>"
            Log.print.error("[Sync][AgreementProbe] \(accountName): status=\(status) code=\(code) detail=\(detail)")
        } else if case StackCoreRust.StackError.PendingAgreements(let message) = error {
            Log.print.error("[Sync][AgreementProbe] \(accountName): \(message)")
        }
    }

    /// Deletes cached `AppModel` rows (and their versions/reviews) that the
    /// account's per-app export scope no longer allows. No-op for unrestricted
    /// accounts (`allowsApp` returns true for every bundleId). Mirrors the
    /// cascade idiom in `SettingsAccountDetailViewModel.deleteAccount`.
    private nonisolated static func purgeExcludedApps(
        account: AccountModel,
        cachedApps: [AppModel],
        storage: PersistentStorable
    ) async {
        let excluded = cachedApps.filter { !account.allowsApp(bundleId: $0.bundleId) }
        guard !excluded.isEmpty else { return }

        let allVersions: [AppStoreVersionModel] = (try? await storage.fetchAll(AppStoreVersionModel.self)) ?? []
        let allReviews: [CustomerReviewModel] = (try? await storage.fetchAll(CustomerReviewModel.self)) ?? []

        for app in excluded {
            for version in allVersions where version.appId == app.id {
                try? await storage.delete(AppStoreVersionModel.self, id: "version.\(version.id)")
            }
            for review in allReviews where review.appId == app.id {
                try? await storage.delete(CustomerReviewModel.self, id: "review.\(app.id).\(review.id)")
            }
            try? await storage.delete(AppModel.self, id: "\(account.id).\(app.id)")
        }
        Log.print.notice("[Sync] \(account.name): purged \(excluded.count) apps excluded by per-app scope")
    }

    /// Re-fetch-mutate-save the freshest `AccountModel` to flip the pending
    /// agreements flag without clobbering concurrent expirationDate/rules writes.
    /// Only stamps `pendingAgreementsDetectedAt` on a false→true transition so the
    /// original detection time stays stable across re-detections.
    private nonisolated static func setPendingAgreements(
        _ value: Bool,
        storage: PersistentStorable,
        accountId: String
    ) async {
        guard var account: AccountModel = try? await storage.fetch(AccountModel.self, id: accountId) else {
            return
        }
        // Nothing to do if the flag is already in the desired state.
        guard account.hasPendingAgreements != value else { return }

        account.hasPendingAgreements = value
        if value {
            // false→true: stamp the detection time only if not already set.
            if account.pendingAgreementsDetectedAt == nil {
                account.pendingAgreementsDetectedAt = .now
            }
        } else {
            account.pendingAgreementsDetectedAt = nil
        }
        try? await storage.save(account, id: account.id)
    }

    private struct AppEnrichment: Sendable {
        let appId: String
        let iconUrl: String?
        let appStoreState: AppStoreState?
        let versionString: String?
        let lastModifiedDate: Date?
        let currentVersionId: String?
        let platform: AppPlatform?
        let platformVersions: [AppPlatformVersion]
        let awaitingVersions: [AppPlatformVersion]
    }

    /// The per-platform icons an app's cached row already has.
    private nonisolated static func cachedPlatformIcons(of app: AppModel) -> [AppPlatform: String] {
        var icons: [AppPlatform: String] = [:]
        for version in (app.platformVersions ?? []) + (app.awaitingVersions ?? []) {
            guard let icon = version.iconUrl, !icon.isEmpty, let platform = AppPlatform.from(version.platform),
                  icons[platform] == nil else { continue }
            icons[platform] = icon
        }
        return icons
    }

    /// - Parameter cachedPlatformIcons: per app id, the per-platform icons
    ///   to reuse instead of reading the builds when they cover every
    ///   platform of the app (empty: always read them).
    private nonisolated static func enrichApps(
        _ apps: [AppModel],
        connection: any AppleAccountSyncing,
        cachedPlatformIcons: [String: [AppPlatform: String]] = [:]
    ) async -> (enriched: [AppModel], versionIdByAppId: [String: String]) {
        let enrichments = await withTaskGroup(of: AppEnrichment.self) { group in
            for app in apps {
                let appId = app.id
                let needsIcon = app.iconUrl == nil
                let cachedIcons = cachedPlatformIcons[appId] ?? [:]
                group.addTask {
                    async let iconUrl: String? = needsIcon ? connection.fetchIconUrl(appId: appId) : nil
                    let versions = (try? await connection.fetchAppStoreVersions(appId: appId, limit: 20)) ?? []
                    // Most recent first, so the overall "latest" and the per-platform
                    // latest both come out correctly.
                    let sorted = versions.sorted { ($0.createdDate ?? .distantPast) > ($1.createdDate ?? .distantPast) }
                    let latest = sorted.first

                    // Per-platform icons: a single `app.iconUrl` only represents one
                    // target, so multi-platform apps resolve each platform's real icon
                    // from its most-recent build. Bounded to multi-platform apps
                    // (single-platform apps' per-platform icon equals the app icon) and
                    // best-effort so a builds failure never aborts enrichment.
                    let distinctPlatforms = Set(sorted.compactMap { $0.platform })
                    var platformIcons: [AppPlatform: String] = [:]
                    if distinctPlatforms.count > 1 {
                        if distinctPlatforms.isSubset(of: cachedIcons.keys) {
                            platformIcons = cachedIcons
                        } else {
                            let builds = (try? await connection.fetchBuilds(appId: appId, limit: 50)) ?? []
                            platformIcons = PlatformIconResolver.icons(from: builds)
                        }
                    }

                    var platformVersions: [AppPlatformVersion] = []
                    var seenPlatforms = Set<String>()
                    for version in sorted {
                        guard let platform = version.platform?.rawValue, !seenPlatforms.contains(platform) else { continue }
                        seenPlatforms.insert(platform)
                        platformVersions.append(
                            AppPlatformVersion(
                                platform: platform,
                                appStoreState: version.appStoreState,
                                versionString: version.versionString,
                                id: version.id,
                                iconUrl: version.platform.flatMap { platformIcons[$0] }
                            )
                        )
                    }

                    // Every awaiting-eligible version (not deduped to latest-per-platform):
                    // retains a still-phasing readyForSale version even when a newer
                    // version is being prepared, so phased rollouts keep showing.
                    let awaitingVersions: [AppPlatformVersion] = sorted.compactMap { version in
                        guard version.appStoreState?.isAwaitingReleaseEligible == true,
                              let platform = version.platform?.rawValue else { return nil }
                        return AppPlatformVersion(
                            platform: platform,
                            appStoreState: version.appStoreState,
                            versionString: version.versionString,
                            id: version.id,
                            iconUrl: version.platform.flatMap { platformIcons[$0] }
                        )
                    }

                    let icon = await iconUrl
                    return AppEnrichment(
                        appId: appId,
                        iconUrl: icon,
                        appStoreState: latest?.appStoreState,
                        versionString: latest?.versionString,
                        lastModifiedDate: latest?.createdDate,
                        currentVersionId: latest?.id,
                        platform: latest?.platform,
                        platformVersions: platformVersions,
                        awaitingVersions: awaitingVersions
                    )
                }
            }
            var result: [AppEnrichment] = []
            for await item in group { result.append(item) }
            return result
        }

        let map = Dictionary(uniqueKeysWithValues: enrichments.map { ($0.appId, $0) })
        let enrichedApps = apps.map { app -> AppModel in
            var updated = app
            if let e = map[app.id] {
                if let url = e.iconUrl { updated.iconUrl = url }
                if let state = e.appStoreState { updated.appStoreState = state }
                if let ver = e.versionString { updated.versionString = ver }
                if let date = e.lastModifiedDate { updated.lastModifiedDate = date }
                if let platform = e.platform { updated.platform = platform.rawValue }
                if !e.platformVersions.isEmpty {
                    updated.platformVersions = e.platformVersions
                    updated.awaitingVersions = e.awaitingVersions
                }
                updated.hasReviewPending = updated.appStoreState?.isReviewPending ?? false
            }
            return updated
        }
        let versionIds = Dictionary(uniqueKeysWithValues:
            enrichments.compactMap { e -> (String, String)? in
                guard let id = e.currentVersionId else { return nil }
                return (e.appId, id)
            }
        )
        return (enrichedApps, versionIds)
    }

    private nonisolated static func syncReviews(
        for apps: [AppModel],
        limit reviewsPerApp: Int,
        connection: any AppleAccountSyncing,
        storage: PersistentStorable
    ) async -> (saved: Int, new: [SyncChange.NewReview]) {
        let maxConcurrent = 5
        guard !apps.isEmpty else { return (0, []) }

        var totalSaved = 0
        var allNew: [SyncChange.NewReview] = []
        var index = 0

        await withTaskGroup(of: (Int, [SyncChange.NewReview]).self) { group in
            func enqueueNext() {
                guard index < apps.count else { return }
                let app = apps[index]
                index += 1
                group.addTask {
                    await fetchAndPersistReviews(
                        for: app,
                        limit: reviewsPerApp,
                        connection: connection,
                        storage: storage
                    )
                }
            }

            for _ in 0..<min(maxConcurrent, apps.count) { enqueueNext() }
            while let result = await group.next() {
                totalSaved += result.0
                allNew.append(contentsOf: result.1)
                enqueueNext()
            }
        }

        return (totalSaved, allNew)
    }

    private nonisolated static func fetchAndPersistReviews(
        for app: AppModel,
        limit: Int,
        connection: any AppleAccountSyncing,
        storage: PersistentStorable
    ) async -> (saved: Int, new: [SyncChange.NewReview]) {
        do {
            let reviews = try await connection.fetchRecentReviews(appId: app.id, limit: limit)
            // Cancelled at the run's deadline: left for the next run to save
            // (and notify as new).
            guard !Task.isCancelled else { return (0, []) }
            var saved = 0
            var newReviews: [SyncChange.NewReview] = []
            for var review in reviews {
                review.appId = app.id
                let storageId = "review.\(app.id).\(review.id)"
                // A review is "new" if it wasn't already persisted before this sync.
                let alreadyStored = ((try? await storage.fetch(CustomerReviewModel.self, id: storageId)) ?? nil) != nil
                do {
                    try await storage.save(review, id: storageId)
                    saved += 1
                    if !alreadyStored {
                        newReviews.append(
                            SyncChange.NewReview(
                                accountId: app.accountId,
                                appId: app.id,
                                appName: app.name,
                                reviewId: review.id
                            )
                        )
                    }
                } catch {
                    Log.print.error("[Sync] Save review failed for \(app.name): \(error.localizedDescription)")
                }
            }
            return (saved, newReviews)
        } catch {
            Log.print.error("[Sync] Fetch reviews failed for \(app.name): \(error.localizedDescription)")
            return (0, [])
        }
    }

    /// Fetches phased release data for every awaiting-eligible version and stores
    /// each under `"phased.{versionId}"`. Multi-platform apps (e.g. an iOS and a
    /// tvOS version both phasing) get one entry per platform version, so the
    /// widgets can surface each independently. Apps without per-platform data fall
    /// back to the overall-latest version id from `versionIdByAppId`.
    ///
    /// A phased release is only meaningful once a version is `readyForSale`;
    /// `pendingDeveloperRelease` versions are still fetched because the previous
    /// behavior did, and the API returns `nil` when there is nothing to cache.
    private nonisolated static func syncPhased(
        for apps: [AppModel],
        versionIdByAppId: [String: String],
        connection: any AppleAccountSyncing,
        storage: PersistentStorable
    ) async -> Int {
        // Collect the set of (appName, versionId) pairs to fetch, deduplicated by
        // versionId so we never fetch/store the same version twice.
        var targets: [(appName: String, versionId: String)] = []
        var seenVersionIds = Set<String>()

        for app in apps {
            if let awaitingVersions = app.awaitingVersions {
                // Preferred path: every awaiting-eligible version, including a
                // still-phasing readyForSale version behind a newer prepared one.
                for version in awaitingVersions {
                    guard let versionId = version.id, !seenVersionIds.contains(versionId) else { continue }
                    seenVersionIds.insert(versionId)
                    targets.append((app.name, versionId))
                }
            } else if let platformVersions = app.platformVersions, !platformVersions.isEmpty {
                // Legacy data (pre-awaitingVersions): latest per platform.
                for version in platformVersions where isAwaitingEligible(version.appStoreState) {
                    guard let versionId = version.id, !seenVersionIds.contains(versionId) else { continue }
                    seenVersionIds.insert(versionId)
                    targets.append((app.name, versionId))
                }
            } else if isAwaitingEligible(app.appStoreState) {
                // No per-platform data: fall back to the overall-latest version id.
                guard let versionId = versionIdByAppId[app.id], !seenVersionIds.contains(versionId) else { continue }
                seenVersionIds.insert(versionId)
                targets.append((app.name, versionId))
            }
        }

        guard !targets.isEmpty else { return 0 }

        var saved = 0
        await withTaskGroup(of: Bool.self) { group in
            for target in targets {
                group.addTask {
                    do {
                        if let phased = try await connection.fetchPhasedRelease(versionId: target.versionId) {
                            try await storage.save(phased, id: "phased.\(target.versionId)")
                            return true
                        }
                    } catch {
                        Log.print.error("[Sync] Phased release failed for \(target.appName): \(error.localizedDescription)")
                    }
                    return false
                }
            }
            while let result = await group.next() {
                if result { saved += 1 }
            }
        }
        return saved
    }

    private nonisolated static func isAwaitingEligible(_ state: AppStoreState?) -> Bool {
        state?.isAwaitingReleaseEligible == true
    }

    private nonisolated static func saveMetadata(
        storage: PersistentStorable,
        accountId: String,
        appsSynced: Int,
        error: String?
    ) async {
        let metadata = SyncMetadata(
            accountId: accountId,
            lastSyncedAt: .now,
            lastError: error,
            appsSynced: appsSynced
        )
        try? await storage.save(metadata, id: "sync.account.\(accountId)")
    }
}

private extension Duration {
    /// Seconds, for the timing logs.
    var seconds: Double {
        let (seconds, attoseconds) = components
        return Double(seconds) + Double(attoseconds) / 1e18
    }
}
