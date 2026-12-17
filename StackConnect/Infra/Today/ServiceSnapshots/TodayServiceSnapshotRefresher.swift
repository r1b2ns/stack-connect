import Foundation

/// Keeps the network-fed snapshots Today's cards read up to date: the
/// TestFlight summary (`AppStoreTodayProvider`'s build cards, the delivery
/// tracker's testers), the App Store downloads of the last 7 days (Numbers)
/// and the Remote Config template (`FirebaseTodayProvider`'s publish card).
@MainActor
protocol TodayServiceSnapshotRefreshing: AnyObject {
    /// Fetches the snapshots that are missing or stale. Returns whether one
    /// was written (Today rebuilds its feed then).
    func refreshStale() async -> Bool
    /// `refreshStale()`, with the Firebase projects `firebaseProjectIds`
    /// (`FirebaseAnalyticsWidgetProject.id`) first in line for Remote Config:
    /// the projects Now's Remote Config widgets pin are never cut by the
    /// per-kind cap.
    func refreshStale(prioritizing firebaseProjectIds: Set<String>) async -> Bool
}

extension TodayServiceSnapshotRefreshing {
    func refreshStale(prioritizing firebaseProjectIds: Set<String>) async -> Bool {
        await refreshStale()
    }
}

/// Fetches, for the apps and Firebase projects Today shows, the snapshots
/// older than their freshness window, and stores them in the
/// `ServiceSnapshotCache` the providers read.
///
/// Cost is bounded:
/// - freshness: a TestFlight summary or a Remote Config template is asked
///   again after `testFlightMaxAge` / `remoteConfigMaxAge` (15 minutes), the
///   downloads after `downloadsMaxAge` (6 hours, Apple's reports are daily);
/// - a failed fetch is not retried for `retryInterval` (the cached value, if
///   any, stays);
/// - at most `maxItemsPerKind` apps / projects per kind, the first by name
///   (Firebase: the busiest first, as the Numbers grid orders them);
/// - at most `maxConcurrentFetches` requests in flight;
/// - one pass at a time (a call while one runs returns `false` at once).
///
/// Reads stored accounts only; an account without credentials is skipped by
/// its service (`ServiceSnapshotError.noCredentials`).
@MainActor
final class TodayServiceSnapshotRefresher: TodayServiceSnapshotRefreshing {

    static let testFlightMaxAge: TimeInterval = 15 * 60
    static let downloadsMaxAge: TimeInterval = 6 * 3600
    static let remoteConfigMaxAge: TimeInterval = 15 * 60
    static let retryInterval: TimeInterval = 15 * 60
    static let maxItemsPerKind = 20
    static let maxConcurrentFetches = 3

    /// One fetch to run: it stores its answer and says whether it did.
    struct Job: Sendable {
        let key: String
        let run: @MainActor @Sendable () async -> Bool
    }

    private let storage: PersistentStorable
    private let testFlight: any TestFlightSummaryFetching
    private let downloads: any AppStoreDownloadsFetching
    private let remoteConfig: any RemoteConfigSummaryFetching
    private let snapshot: @Sendable () -> FirebaseAnalyticsWidgetSnapshot?
    private let now: () -> Date
    private var isRefreshing = false
    /// When each key last failed (in memory: a relaunch tries again).
    private var failedAt: [String: Date] = [:]

    init(
        storage: PersistentStorable,
        keychain: KeyStorable = KeychainStorable.shared,
        testFlight: (any TestFlightSummaryFetching)? = nil,
        downloads: (any AppStoreDownloadsFetching)? = nil,
        remoteConfig: (any RemoteConfigSummaryFetching)? = nil,
        snapshot: @escaping @Sendable () -> FirebaseAnalyticsWidgetSnapshot? = { FirebaseAnalyticsWidgetSnapshotStore.load() },
        now: @escaping () -> Date = Date.init
    ) {
        self.storage = storage
        self.testFlight = testFlight ?? TestFlightSummaryService(keychain: keychain)
        self.downloads = downloads ?? AnalyticsReportsDownloadsService(keychain: keychain)
        self.remoteConfig = remoteConfig ?? RemoteConfigSummaryService(keychain: keychain)
        self.snapshot = snapshot
        self.now = now
    }

    /// The Firebase projects asked first (`refreshStale(prioritizing:)`).
    private var priorityProjectIds: Set<String> = []

    func refreshStale(prioritizing firebaseProjectIds: Set<String>) async -> Bool {
        priorityProjectIds = firebaseProjectIds
        return await refreshStale()
    }

    func refreshStale() async -> Bool {
        guard !isRefreshing else { return false }
        isRefreshing = true
        defer { isRefreshing = false }
        let jobs = await staleJobs()
        guard !jobs.isEmpty else { return false }
        Log.print.info("[Today] Refreshing \(jobs.count, privacy: .public) service snapshots")
        return await Self.run(jobs, limit: Self.maxConcurrentFetches)
    }

    // MARK: - Jobs

    /// The fetches due now, TestFlight first, then downloads, then Remote
    /// Config. Internal for tests.
    func staleJobs() async -> [Job] {
        let date = now()
        let accounts = await HomeWidgetDataLoader.loadAccounts(storage: storage)
        var jobs: [Job] = []

        let apps = await appStoreApps(accounts: accounts)
        let testFlightCache = ServiceSnapshotCache<TestFlightSummary>(storage: storage)
        for app in apps.filter({ accounts[$0.accountId]?.canView(.testFlight) != false }).prefix(Self.maxItemsPerKind) {
            guard let account = accounts[app.accountId] else { continue }
            let key = ServiceSnapshotKey.testFlight(accountId: app.accountId, appId: app.id)
            guard await isDue(key, maxAge: Self.testFlightMaxAge, now: date) else { continue }
            let service = testFlight
            jobs.append(job(key: key, accountId: app.accountId, cache: testFlightCache) {
                try await service.summary(appId: app.id, account: account)
            })
        }

        let downloadsCache = ServiceSnapshotCache<AppStoreDownloadsResult>(storage: storage)
        for app in apps.prefix(Self.maxItemsPerKind) {
            guard let account = accounts[app.accountId] else { continue }
            let key = ServiceSnapshotKey.downloads(accountId: app.accountId, appId: app.id, period: .week)
            guard await isDue(key, maxAge: Self.downloadsMaxAge, now: date) else { continue }
            let service = downloads
            jobs.append(job(key: key, accountId: app.accountId, cache: downloadsCache) {
                try await service.downloads(appId: app.id, account: account, period: .week)
            })
        }

        let remoteConfigCache = ServiceSnapshotCache<RemoteConfigSummary>(storage: storage)
        for project in firebaseProjects(accounts: accounts).prefix(Self.maxItemsPerKind) {
            guard let account = accounts[project.accountId] else { continue }
            let key = ServiceSnapshotKey.remoteConfig(accountId: project.accountId, projectId: project.projectId)
            guard await isDue(key, maxAge: Self.remoteConfigMaxAge, now: date) else { continue }
            let service = remoteConfig
            jobs.append(job(key: key, accountId: project.accountId, cache: remoteConfigCache) {
                try await service.summary(projectId: project.projectId, account: account)
            })
        }
        return jobs
    }

    /// The App Store apps Today's App Store cards consider: not archived, of
    /// a stored App Store Connect account; by name.
    private func appStoreApps(accounts: [String: AccountModel]) async -> [AppModel] {
        guard accounts.values.contains(where: { $0.providerType == .apple }) else { return [] }
        let all = (try? await storage.fetchAll(AppModel.self)) ?? []
        return HomeWidgetDataLoader.filterKnownAccounts(all.filter { !$0.isArchived }, accountsMap: accounts)
            .filter { accounts[$0.accountId]?.providerType == .apple }
            .sorted { lhs, rhs in
                let order = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
                return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
            }
    }

    /// The Firebase projects of the Analytics snapshot Today's Firebase cards
    /// read, of a stored Firebase account; the busiest first.
    private func firebaseProjects(accounts: [String: AccountModel]) -> [FirebaseAnalyticsWidgetProject] {
        guard let snapshot = snapshot() else { return [] }
        let priority = priorityProjectIds
        return snapshot.projects
            .filter { accounts[$0.accountId]?.providerType == .firebase }
            .sorted { lhs, rhs in
                let left = priority.contains(lhs.id), right = priority.contains(rhs.id)
                if left != right { return left }
                return (lhs.metrics?.dau ?? -1, rhs.displayName) > (rhs.metrics?.dau ?? -1, lhs.displayName)
            }
    }

    /// Missing or older than `maxAge`, and not failed in the last
    /// `retryInterval`.
    private func isDue(_ key: String, maxAge: TimeInterval, now: Date) async -> Bool {
        if let failed = failedAt[key], now.timeIntervalSince(failed) < Self.retryInterval { return false }
        guard let entry = try? await storage.fetch(ServiceSnapshotEntry.self, id: ServiceSnapshotEntry.storageId(key: key)) else {
            return true
        }
        return now.timeIntervalSince(entry.fetchedAt) >= maxAge
    }

    private func job<Value: Codable & Sendable>(
        key: String,
        accountId: String,
        cache: ServiceSnapshotCache<Value>,
        fetch: @escaping @MainActor @Sendable () async throws -> Value
    ) -> Job {
        Job(key: key) { [weak self] in
            do {
                let value = try await fetch()
                await cache.save(value, key: key, accountId: accountId, at: self?.now() ?? Date())
                self?.failedAt[key] = nil
                return true
            } catch {
                // The key names an app or a project: hashed in the log.
                Log.print.error("[Today] Service snapshot \(key, privacy: .private(mask: .hash)) failed: \(String(describing: type(of: error)), privacy: .public)")
                self?.failedAt[key] = self?.now() ?? Date()
                return false
            }
        }
    }

    /// Runs `jobs` with at most `limit` in flight. Whether one stored its
    /// answer.
    static func run(_ jobs: [Job], limit: Int) async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            var pending = jobs.makeIterator()
            for _ in 0..<max(1, limit) {
                guard let job = pending.next() else { break }
                group.addTask { await job.run() }
            }
            var wrote = false
            while let result = await group.next() {
                if result { wrote = true }
                if let job = pending.next() {
                    group.addTask { await job.run() }
                }
            }
            return wrote
        }
    }
}
