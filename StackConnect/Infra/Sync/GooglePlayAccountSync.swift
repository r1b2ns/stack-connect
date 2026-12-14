import Foundation

/// Everything the background sync reads from one Google Play account: the app
/// listing, the public icon lookup, the release summaries and the first page of
/// reviews. Deliberately **no** edit-based seam (app details, listings, tracks,
/// bundles, writes): a background read must never open a Play edit, which would
/// cancel an edit the same service account has open elsewhere, e.g. a CI upload
/// (plan D14, H2). The leg's only edit-based read is the opt-in rollout read of
/// the release alerts (`GooglePlayAccountSync.rolloutReader`), kept apart.
typealias GooglePlaySyncConnecting = GooglePlayAppListConnecting & GooglePlayReviewsConnecting

/// What `SyncService` builds per Play account: the edit-free seams, plus the
/// edit-based track read handed to the leg only for the rollout alerts of an
/// account with "Release and rollout alerts" ON.
typealias GooglePlayReleaseAlertsSyncConnecting = GooglePlaySyncConnecting & GooglePlayTracksFetching

/// Where the lightweight (background) sync resumes reading reviews for one Play
/// account (plan H5). Stored under `storageId(accountId:)`, removed by
/// `AccountCascadeDeleter`.
struct GooglePlayReviewRotation: Codable, Hashable, Sendable {
    let accountId: String
    /// Index (in package-name order) of the first app the next run reads.
    var nextIndex: Int

    static func storageId(accountId: String) -> String {
        "googleplay-review-rotation.\(accountId)"
    }

    /// The next `limit` packages starting at `cursor`, wrapping around, and the
    /// cursor of the run after. Everything fits in one run when there are at
    /// most `limit` packages (the cursor then stays at 0).
    static func batch(_ packages: [String], cursor: Int, limit: Int) -> (batch: [String], nextCursor: Int) {
        guard !packages.isEmpty, limit > 0 else { return ([], 0) }
        guard packages.count > limit else { return (packages, 0) }
        let start = ((cursor % packages.count) + packages.count) % packages.count
        let batch = (0..<limit).map { packages[(start + $0) % packages.count] }
        return (batch, (start + limit) % packages.count)
    }
}

/// The Google Play leg of `SyncService` (plan S1): refreshes one account's app
/// list, missing icons, release summaries and recent reviews, never opening an
/// edit.
///
/// - Apps: same merge as the Play app list (`GooglePlayAppListSync.merge`), only
///   apps in the account's per-app scope, saved to `googleplay-apps.{accountId}`.
/// - Icons: public store page, at most `maxConcurrentIconFetches` at once.
/// - Release summaries (`canView(.version)` only): an automatic
///   `GooglePlayReleaseSummariesRefresher` run — nothing during a Google Play
///   quota cooldown, apps refreshed in the last minutes skipped, only the
///   tracks known to hold a release, stopped at the first quota hit, at most
///   `maxConcurrentSummaryFetches` at once; an app's `googleplay-releases.*`
///   entry is replaced only when every track asked answered. Lifecycle changes
///   become `SyncChange.StatusChange`s (H8) while flag `ciLiveActivity` is
///   OFF (`GooglePlayReleaseAlertsMode.legacy`). With the flag ON they follow
///   the account's "Release and rollout alerts": ON, new releases and
///   lifecycle changes become `GooglePlayReleaseAlert`s; OFF, nothing.
/// - Rollouts (`GooglePlayReleaseAlertsMode.on`, lightweight runs only, a
///   `rolloutReader` given): the edit-based track read of the apps that may
///   have a staged rollout to follow (`GooglePlayRolloutRules.shouldRead`),
///   at most `GooglePlayRolloutRules.maxReadsPerRun` apps per run and
///   `maxConcurrentReads` at once, none during a quota cooldown; compared with
///   the app's `GooglePlayRolloutSnapshot` (percentage changed, halted,
///   resumed, completed). **Each read opens a Play edit** (deleted right after
///   by the core), which cancels an edit the same service account has open
///   for the app elsewhere (a CI upload): that is why reads are kept to the
///   apps with a rollout to follow and to the background runs.
/// - Reviews (`canView(.review)` only): the first page per app, saved as
///   `CustomerReviewModel` under `review.{packageName}.{reviewId}` next to the
///   App Store ones (plan H4). Full sync reads every app, at most
///   `maxConcurrentReviewFetches` at once; lightweight sync reads at most
///   `lightweightReviewAppLimit` apps per run, rotating through the rest on
///   later runs, to stay well under Google's review quota (plan H5).
struct GooglePlayAccountSync: Sendable {

    static let maxConcurrentIconFetches = 4
    static let maxConcurrentSummaryFetches = GooglePlayReleaseSummariesRefresher.maxConcurrentFetches
    static let maxConcurrentReviewFetches = 5
    static let lightweightReviewAppLimit = 20

    let account: AccountModel
    let connection: any GooglePlaySyncConnecting
    let storage: PersistentStorable
    let mode: SyncMode
    /// What the release summaries and rollouts notify for this account.
    let releaseAlerts: GooglePlayReleaseAlertsMode
    /// The edit-based track read of the rollout alerts. `nil`: no rollout is
    /// read (the leg then opens no edit at all, H2).
    let rolloutReader: (any GooglePlayTracksFetching)?
    /// Clock of the release-summary intervals and quota cooldown. Injected for tests.
    let now: @Sendable () -> Date

    init(
        account: AccountModel,
        connection: any GooglePlaySyncConnecting,
        storage: PersistentStorable,
        mode: SyncMode,
        releaseAlerts: GooglePlayReleaseAlertsMode = .legacy,
        rolloutReader: (any GooglePlayTracksFetching)? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        var account = account
        account.fillMissingRules()
        self.account = account
        self.connection = connection
        self.storage = storage
        self.mode = mode
        self.releaseAlerts = releaseAlerts
        self.rolloutReader = rolloutReader
        self.now = now
    }

    /// Runs the whole leg. A failed app listing fails the account (recorded in
    /// its `SyncMetadata`) and keeps every cache as it was.
    func run() async -> SyncChange {
        let cached = (try? await storage.fetch([GooglePlayAppItem].self, id: listKey)) ?? []
        let remote: [GooglePlayAppItem]
        do {
            let fetched = try await connection.fetchApps().filter { account.allowsApp(bundleId: $0.bundleId) }
            remote = GooglePlayAppListSync.merge(remote: fetched, into: cached.filter(isInScope))
        } catch {
            Log.print.error("[Sync][GooglePlay] \(account.name) failed: \(error.localizedDescription)")
            await saveMetadata(appsSynced: 0, error: error.userFacingMessage)
            return .failed(accountId: account.id, category: AnalyticsErrorCategory(connectionError: error))
        }

        var apps = remote
        let icons = await GooglePlayAppListSync.fetchIcons(
            packageNames: apps.filter { $0.iconUrl == nil }.map(\.packageName),
            using: connection,
            maxConcurrent: Self.maxConcurrentIconFetches
        )
        for index in apps.indices where apps[index].iconUrl == nil {
            apps[index].iconUrl = icons[apps[index].packageName]
        }
        do {
            try await storage.save(apps, id: listKey)
        } catch {
            Log.print.error("[Sync][GooglePlay] Saving the app list failed for \(account.name): \(error.localizedDescription)")
        }

        var change = SyncChange()
        // Archived apps are kept (and persisted above) but skip the expensive
        // per-app calls, like the App Store leg (`SyncService`).
        let activeApps = apps.filter { !$0.isArchived }
        if account.canView(.version) {
            let releases = await syncReleaseSummaries(for: activeApps)
            change.statusChanges = releases.statusChanges
            change.releaseAlerts = releases.alerts
            switch releaseAlerts {
            case .on where mode == .lightweight && !releases.isCoolingDown:
                if let rolloutReader {
                    change.releaseAlerts += await syncRollouts(for: activeApps, summaries: releases.summaries, reader: rolloutReader)
                }
            case .off:
                await forgetRolloutSnapshots(of: apps)
            default:
                break
            }
        }
        var reviewsSaved = 0
        if account.canView(.review) {
            let result = await syncReviews(for: activeApps)
            change.newReviews = result.new
            reviewsSaved = result.saved
        }

        change.loadedApps = [SyncChange.LoadedApps(provider: .googlePlay, count: apps.count)]
        await saveMetadata(appsSynced: apps.count, error: nil)
        let modeLabel = mode == .lightweight ? "lightweight" : "full"
        Log.print.notice("[Sync][GooglePlay] \(account.name): \(apps.count) apps, \(reviewsSaved) reviews (\(modeLabel))")
        return change
    }

    // MARK: - Release summaries

    /// What the release summaries of one run found.
    struct ReleaseSummariesResult: Sendable {
        /// Lifecycle changes, `legacy` mode only.
        var statusChanges: [SyncChange.StatusChange] = []
        /// New releases and lifecycle changes, `on` mode only.
        var alerts: [GooglePlayReleaseAlert] = []
        /// Each app's summaries after the run: refreshed, else cached.
        var summaries: [String: [GooglePlayReleaseSummaryModel]] = [:]
        /// A Google Play quota cooldown is in force after the run.
        var isCoolingDown = false
    }

    /// Fetches and caches the summaries of the apps due a refresh (an automatic
    /// run shared with the Play app list, see
    /// `GooglePlayReleaseSummariesRefresher`); compares each refreshed app with
    /// the cache it replaced (new releases and the first sync are skipped for
    /// lifecycle changes, like App Store status changes, plan H8; the first
    /// sync is skipped for new releases).
    private func syncReleaseSummaries(for apps: [GooglePlayAppItem]) async -> ReleaseSummariesResult {
        let refresher = GooglePlayReleaseSummariesRefresher(
            accountId: account.id,
            storage: storage,
            fetcher: connection,
            maxConcurrent: Self.maxConcurrentSummaryFetches,
            logTag: "Sync][GooglePlay",
            now: now
        )
        // The refresher saves the entries (also when this leg shares a run the
        // Play app list started) and hands back the ones they replaced.
        let outcome = await refresher.refresh(packages: apps.map(\.packageName), trigger: .automatic)

        var result = ReleaseSummariesResult()
        result.isCoolingDown = outcome.skippedForCooldown || (outcome.cooldown?.isActive(at: now()) ?? false)
        for app in apps {
            guard let entry = outcome.entries[app.packageName] else {
                if releaseAlerts == .on {
                    let cached = await GooglePlayAppCacheStore<GooglePlayReleaseSummariesCache>(
                        storage: storage, accountId: account.id, packageName: app.packageName
                    ).load()
                    result.summaries[app.packageName] = cached?.summaries
                }
                continue
            }
            result.summaries[app.packageName] = entry.summaries
            await recordVersionCodes(of: entry)
            let previous = outcome.previousEntries[app.packageName]?.summaries
            switch releaseAlerts {
            case .legacy:
                guard let previous else { continue }
                result.statusChanges += Self.statusChanges(from: previous, to: entry.summaries, app: app, accountId: account.id)
            case .on:
                result.alerts += GooglePlayReleaseAlertDiff.newReleases(from: previous, to: entry.summaries, app: app, accountId: account.id)
                result.alerts += GooglePlayReleaseAlertDiff.lifecycleChanges(from: previous, to: entry.summaries, app: app, accountId: account.id)
            case .off:
                break
            }
        }
        return result
    }

    /// Records when each versionCode of the refreshed entry first appeared
    /// on its track (Today's deliveries date Play builds by it: tracks have
    /// no timestamps).
    private func recordVersionCodes(of entry: GooglePlayReleaseSummariesCache) async {
        let store = GooglePlayAppCacheStore<GooglePlayVersionCodesSeenCache>(
            storage: storage, accountId: account.id, packageName: entry.packageName
        )
        let updated = GooglePlayVersionCodesSeenCache.updated(
            await store.load(),
            summaries: entry.summaries,
            accountId: account.id,
            packageName: entry.packageName,
            checkedAt: entry.fetchedAt ?? now()
        )
        await store.save(updated)
    }

    /// Releases (by track + version codes) present in both lists whose
    /// lifecycle state differs.
    static func statusChanges(
        from previous: [GooglePlayReleaseSummaryModel],
        to current: [GooglePlayReleaseSummaryModel],
        app: GooglePlayAppItem,
        accountId: String
    ) -> [SyncChange.StatusChange] {
        let before = Dictionary(previous.map { ($0.releaseKey, $0.lifecycleState) }, uniquingKeysWith: { first, _ in first })
        return current.compactMap { summary in
            guard let old = before[summary.releaseKey], old != summary.lifecycleState else { return nil }
            return SyncChange.StatusChange(
                accountId: accountId,
                appId: app.packageName,
                appName: app.displayName,
                status: SyncChange.StatusLabel(googlePlay: summary)
            )
        }
    }

    // MARK: - Rollouts

    /// Reads the tracks of the apps that may have a staged rollout to follow
    /// (`GooglePlayRolloutRules.shouldRead`, oldest snapshot first, at most
    /// `maxReadsPerRun`), saves their snapshot (and the tracks cache the
    /// Tracks screen and the Home read) and returns their rollout changes. A
    /// first snapshot is a baseline. Stops starting reads at the first quota
    /// hit.
    private func syncRollouts(
        for apps: [GooglePlayAppItem],
        summaries: [String: [GooglePlayReleaseSummaryModel]],
        reader: any GooglePlayTracksFetching
    ) async -> [GooglePlayReleaseAlert] {
        let date = now()
        var candidates: [(app: GooglePlayAppItem, snapshot: GooglePlayRolloutSnapshot?, summaries: [GooglePlayReleaseSummaryModel])] = []
        for app in apps {
            guard let current = summaries[app.packageName] else { continue }
            let snapshot = await rolloutStore(app.packageName).load()
            guard GooglePlayRolloutRules.shouldRead(snapshot: snapshot, summaries: current, at: date) else { continue }
            candidates.append((app, snapshot, current))
        }
        guard !candidates.isEmpty else { return [] }
        let selected = candidates
            .sorted { ($0.snapshot?.checkedAt ?? .distantPast) < ($1.snapshot?.checkedAt ?? .distantPast) }
            .prefix(GooglePlayRolloutRules.maxReadsPerRun)

        var alerts: [GooglePlayReleaseAlert] = []
        var reads = 0
        var stopped = false
        var pending = selected[...]
        await withTaskGroup(of: RolloutRead.self) { group in
            func schedule(_ candidate: (app: GooglePlayAppItem, snapshot: GooglePlayRolloutSnapshot?, summaries: [GooglePlayReleaseSummaryModel])) {
                reads += 1
                group.addTask {
                    await readRollouts(of: candidate.app, previous: candidate.snapshot, summaries: candidate.summaries,
                                       reader: reader, at: date)
                }
            }
            for _ in 0..<GooglePlayRolloutRules.maxConcurrentReads {
                guard let candidate = pending.popFirst() else { break }
                schedule(candidate)
            }
            for await read in group {
                switch read {
                case .alerts(let found):
                    alerts += found
                case .quotaHit:
                    stopped = true
                case .failed:
                    break
                }
                if !stopped, !Task.isCancelled, let candidate = pending.popFirst() { schedule(candidate) }
            }
        }
        Log.print.info("[Sync][GooglePlay] Rollouts: \(reads, privacy: .public) of \(candidates.count, privacy: .public) apps read (edit-based), \(alerts.count, privacy: .public) change(s)\(stopped ? " (stopped at a quota hit)" : "", privacy: .public)")
        return alerts
    }

    private enum RolloutRead: Sendable {
        case alerts([GooglePlayReleaseAlert])
        case quotaHit
        case failed
    }

    private func readRollouts(
        of app: GooglePlayAppItem,
        previous: GooglePlayRolloutSnapshot?,
        summaries: [GooglePlayReleaseSummaryModel],
        reader: any GooglePlayTracksFetching,
        at date: Date
    ) async -> RolloutRead {
        let tracks: [GooglePlayTrackModel]
        do {
            tracks = try await reader.fetchTracks(packageName: app.packageName)
        } catch {
            if GooglePlayQuota.isQuotaExceeded(error) {
                Log.print.warning("[Sync][GooglePlay] Rollout read of \(app.packageName, privacy: .private) hit a quota")
                return .quotaHit
            }
            Log.print.error("[Sync][GooglePlay] Rollout read failed for \(app.packageName, privacy: .private): \(error.localizedDescription)")
            return .failed
        }
        // Cancelled at the run's deadline: the next run reads again (and
        // notifies what changed).
        guard !Task.isCancelled else { return .failed }
        let releases = GooglePlayRolloutRelease.releases(of: tracks)
        let alerts = GooglePlayRolloutRules.alerts(from: previous, to: releases, app: app, accountId: account.id)
        await rolloutStore(app.packageName).save(GooglePlayRolloutSnapshot(
            accountId: account.id,
            packageName: app.packageName,
            checkedAt: date,
            publishedReleaseIds: GooglePlayRolloutRules.publishedReleaseIds(of: summaries),
            releases: releases
        ))
        await GooglePlayAppCacheStore<GooglePlayTracksCache>(storage: storage, accountId: account.id, packageName: app.packageName)
            .save(GooglePlayTracksCache(accountId: account.id, packageName: app.packageName, tracks: tracks, fetchedAt: date))
        return .alerts(alerts)
    }

    /// "Release and rollout alerts" OFF: the snapshots go, so turning them
    /// back on starts from a new baseline instead of notifying what changed
    /// while they were off.
    private func forgetRolloutSnapshots(of apps: [GooglePlayAppItem]) async {
        for app in apps {
            try? await storage.delete(GooglePlayRolloutSnapshot.self, id: rolloutStore(app.packageName).key)
        }
    }

    private func rolloutStore(_ packageName: String) -> GooglePlayAppCacheStore<GooglePlayRolloutSnapshot> {
        GooglePlayAppCacheStore(storage: storage, accountId: account.id, packageName: packageName)
    }

    // MARK: - Reviews

    private func syncReviews(for apps: [GooglePlayAppItem]) async -> (saved: Int, new: [SyncChange.NewReview]) {
        let ordered = apps.sorted { $0.packageName < $1.packageName }
        let selected: [GooglePlayAppItem]
        switch mode {
        case .full:
            selected = ordered
        case .lightweight:
            let rotationId = GooglePlayReviewRotation.storageId(accountId: account.id)
            let cursor = (try? await storage.fetch(GooglePlayReviewRotation.self, id: rotationId))?.nextIndex ?? 0
            let (batch, next) = GooglePlayReviewRotation.batch(
                ordered.map(\.packageName), cursor: cursor, limit: Self.lightweightReviewAppLimit
            )
            let byPackage = Dictionary(ordered.map { ($0.packageName, $0) }, uniquingKeysWith: { first, _ in first })
            selected = batch.compactMap { byPackage[$0] }
            try? await storage.save(GooglePlayReviewRotation(accountId: account.id, nextIndex: next), id: rotationId)
        }
        guard !selected.isEmpty else { return (0, []) }

        // The newest page of 10 in both modes (one request per app): a smaller
        // background page missed new-review notifications between runs.
        let limit = 10
        var saved = 0
        var newReviews: [SyncChange.NewReview] = []
        var pending = selected[...]
        await withTaskGroup(of: (Int, [SyncChange.NewReview]).self) { group in
            func schedule(_ app: GooglePlayAppItem) {
                group.addTask { await fetchAndPersistReviews(for: app, limit: limit) }
            }
            for _ in 0..<Self.maxConcurrentReviewFetches {
                guard let app = pending.popFirst() else { break }
                schedule(app)
            }
            for await (count, new) in group {
                saved += count
                newReviews += new
                if let app = pending.popFirst() { schedule(app) }
            }
        }
        return (saved, newReviews)
    }

    private func fetchAndPersistReviews(for app: GooglePlayAppItem, limit: Int) async -> (Int, [SyncChange.NewReview]) {
        do {
            let page = try await connection.fetchCustomerReviewsPage(
                packageName: app.packageName, filterRating: nil, limit: limit, pageToken: nil
            )
            // Cancelled at the run's deadline: left for the next run to save
            // (and notify as new).
            guard !Task.isCancelled else { return (0, []) }
            var saved = 0
            var new: [SyncChange.NewReview] = []
            for var review in page.reviews {
                review.appId = app.packageName
                let storageId = CustomerReviewModel.storageId(appId: app.packageName, reviewId: review.id)
                let alreadyStored = ((try? await storage.fetch(CustomerReviewModel.self, id: storageId)) ?? nil) != nil
                do {
                    try await storage.save(review, id: storageId)
                    saved += 1
                    if !alreadyStored {
                        new.append(SyncChange.NewReview(
                            accountId: account.id, appId: app.packageName, appName: app.displayName, reviewId: review.id
                        ))
                    }
                } catch {
                    Log.print.error("[Sync][GooglePlay] Save review failed for \(app.packageName): \(error.localizedDescription)")
                }
            }
            return (saved, new)
        } catch {
            Log.print.error("[Sync][GooglePlay] Fetch reviews failed for \(app.packageName): \(error.localizedDescription)")
            return (0, [])
        }
    }

    // MARK: - Helpers

    private var listKey: String {
        GooglePlayAppItem.cacheKey(accountId: account.id)
    }

    private func isInScope(_ app: GooglePlayAppItem) -> Bool {
        account.allowsApp(bundleId: app.packageName)
    }

    private func saveMetadata(appsSynced: Int, error: String?) async {
        let metadata = SyncMetadata(accountId: account.id, lastSyncedAt: .now, lastError: error, appsSynced: appsSynced)
        try? await storage.save(metadata, id: "sync.account.\(account.id)")
    }
}
