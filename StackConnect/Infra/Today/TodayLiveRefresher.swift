import Foundation

/// Polls what is live while Today is on screen (plan `today.md` §6.4).
@MainActor
protocol TodayLiveRefreshing: AnyObject {
    var isRunning: Bool { get }
    /// Starts polling, unless it already does. Ends on its own when nothing
    /// is live any more. `onChange` runs after a poll changed stored data.
    func start(onChange: @escaping @MainActor () async -> Void)
    /// Stops polling (Today left the screen, the app went to the background).
    func stop()
}

/// Polls the running and queued CI runs of the watched repositories by id
/// every `interval` (GitHub lists runs by creation only, so a run is
/// followed by its id) and writes each answer back into its
/// `CodeHostRepositorySnapshot`, so Today shows it pass or fail without a
/// full sync. Polls the TestFlight builds still processing of the apps
/// deliveries follow (`DeliveryTestFlightBuilds`) every `buildInterval`
/// (plan §6.4: 2 minutes), so a delivery moves to ready; those builds only
/// while flag `today` is ON (the Running Pipelines widget also runs this
/// refresher with Today OFF: CI runs only). Polls nothing when nothing is
/// live; stops when a host asks to slow down. Only the accounts the sync
/// covers (`SyncService.isSynced`).
@MainActor
final class TodayLiveRefresher: TodayLiveRefreshing {

    static let interval: Duration = .seconds(30)
    static let buildInterval: TimeInterval = 120
    /// A build processing longer than this is not polled (stuck: the sync
    /// covers it).
    static let processingMaxAge: TimeInterval = 6 * 3600

    /// A live run and where it is stored.
    struct LiveRun: Equatable {
        let accountId: String
        let snapshotId: String
        let run: CodePipelineRun
        let repository: CodeRepository
    }

    /// A TestFlight build still processing, and its app.
    struct ProcessingBuild: Equatable {
        let accountId: String
        let appId: String
        let buildId: String
    }

    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let providers: (any CodeHostProviderMaking)?
    private let featureFlags: FeatureFlags
    private let interval: Duration
    private let sleep: @Sendable (Duration) async throws -> Void
    private let builds: (any DeliveryBuildsFetching)?
    private let buildInterval: TimeInterval
    private let now: () -> Date
    private var lastBuildPoll: Date = .distantPast
    /// Records deliveries after a poll changed stored data (the memory; no
    /// notification: Today is on screen).
    private let recorder: (any DeliveryRecording)?
    private var task: Task<Void, Never>?
    /// Which `start` the running task belongs to (a late end of a stopped
    /// one must not clear a newer one).
    private var generation = 0
    private var providerCache: [String: any CodeHostProviding] = [:]

    var isRunning: Bool { task != nil }

    init(
        storage: PersistentStorable,
        keychain: KeyStorable = KeychainStorable.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        featureFlags: FeatureFlags = .shared,
        interval: Duration = TodayLiveRefresher.interval,
        builds: (any DeliveryBuildsFetching)? = nil,
        buildInterval: TimeInterval = TodayLiveRefresher.buildInterval,
        recorder: (any DeliveryRecording)? = nil,
        now: @escaping () -> Date = Date.init,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.storage = storage
        self.keychain = keychain
        self.providers = providers
        self.featureFlags = featureFlags
        self.interval = interval
        self.sleep = sleep
        self.builds = builds ?? DeliveryBuildsService(keychain: keychain)
        self.buildInterval = buildInterval
        self.recorder = recorder
        self.now = now
    }

    func start(onChange: @escaping @MainActor () async -> Void) {
        guard task == nil else { return }
        Log.print.info("[Today] Live refresh started")
        generation += 1
        let current = generation
        task = Task { [weak self] in
            await self?.loop(onChange: onChange)
            guard let self, self.generation == current else { return }
            self.task = nil
        }
    }

    /// Waits until the running task (if any) ends on its own. After it
    /// returns `isRunning` is false, unless a newer `start` began meanwhile.
    /// Internal for tests: the loop hops to the storage actor, so a fixed
    /// number of main-actor yields does not tell when it is done.
    func waitUntilEnded() async {
        await task?.value
    }

    func stop() {
        guard let task else { return }
        task.cancel()
        self.task = nil
        Log.print.info("[Today] Live refresh stopped")
    }

    /// Waits `interval`, polls, again, until nothing is live, the task is
    /// cancelled or a host asks to slow down.
    private func loop(onChange: @escaping @MainActor () async -> Void) async {
        while !Task.isCancelled {
            let hasLiveRuns = !(await liveRuns()).isEmpty
            let hasProcessingBuilds = !(await processingBuilds()).isEmpty
            guard hasLiveRuns || hasProcessingBuilds else {
                Log.print.info("[Today] Live refresh ended: nothing live")
                return
            }
            do {
                try await sleep(hasLiveRuns ? interval : .seconds(buildInterval))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            var outcome = hasLiveRuns ? await poll() : (changed: false, rateLimited: false)
            if hasProcessingBuilds, now().timeIntervalSince(lastBuildPoll) >= buildInterval {
                lastBuildPoll = now()
                if await pollBuilds() { outcome.changed = true }
            }
            if outcome.changed {
                await recorder?.record(notifies: false)
                await onChange()
            }
            if outcome.rateLimited {
                Log.print.notice("[Today] Live refresh ended: rate limited")
                return
            }
        }
    }

    // MARK: - Polling

    /// The stored runs not completed, of the accounts the sync covers.
    func liveRuns() async -> [LiveRun] {
        let accounts = ((try? await storage.fetchAll(AccountModel.self)) ?? [])
            .filter { $0.providerType.codeHost != nil && SyncService.isSynced($0, featureFlags: featureFlags) }
        let accountIds = Set(accounts.map(\.id))
        guard !accountIds.isEmpty else { return [] }
        let snapshots = ((try? await storage.fetchAll(CodeHostRepositorySnapshot.self)) ?? [])
            .filter { accountIds.contains($0.accountId) }
            .sorted { $0.storageId < $1.storageId }
        return snapshots.flatMap { snapshot in
            snapshot.runs.filter(\.isLive).map {
                LiveRun(accountId: snapshot.accountId, snapshotId: snapshot.storageId, run: $0, repository: snapshot.repository)
            }
        }
    }

    /// Reads every live run again by id and stores what changed. Internal
    /// for tests.
    func poll() async -> (changed: Bool, rateLimited: Bool) {
        let live = await liveRuns()
        var changed = false
        for item in live {
            guard !Task.isCancelled, let provider = await provider(accountId: item.accountId) else { continue }
            do {
                guard let fresh = try await provider.pipelineRun(id: item.run.id, in: item.repository), fresh != item.run else { continue }
                // The snapshot as stored now: a sync may have written it
                // meanwhile.
                guard var snapshot = try? await storage.fetch(CodeHostRepositorySnapshot.self, id: item.snapshotId),
                      snapshot.replace(fresh) else { continue }
                try? await storage.save(snapshot, id: item.snapshotId)
                changed = true
            } catch {
                let codeHostError = CodeHostError.from(error)
                Log.print.error("[Today] Live refresh of a run failed: \(codeHostError.category, privacy: .public)")
                if case .rateLimited = codeHostError { return (changed, true) }
            }
        }
        return (changed, false)
    }

    // MARK: - Processing builds

    /// The stored TestFlight builds of the delivery apps still processing,
    /// uploaded in the last `processingMaxAge`, of the stored accounts; none
    /// while `today` is OFF (deliveries are Today's).
    func processingBuilds() async -> [ProcessingBuild] {
        guard featureFlags.isEnabled(.today) else { return [] }
        let histories = (try? await storage.fetchAll(DeliveryTestFlightBuilds.self)) ?? []
        guard !histories.isEmpty else { return [] }
        let accountIds = Set(((try? await storage.fetchAll(AccountModel.self)) ?? []).filter { $0.providerType == .apple }.map(\.id))
        let floor = now().addingTimeInterval(-Self.processingMaxAge)
        return histories
            .filter { accountIds.contains($0.accountId) }
            .sorted { ($0.accountId, $0.appId) < ($1.accountId, $1.appId) }
            .flatMap { history in
                history.builds
                    .filter { $0.isProcessing && !$0.isExpired && ($0.uploadedDate ?? .distantPast) >= floor }
                    .map { ProcessingBuild(accountId: history.accountId, appId: history.appId, buildId: $0.id) }
            }
    }

    /// Reads again the builds of every app with a processing build (one
    /// call per app) and stores them. Returns whether anything changed.
    /// Internal for tests.
    func pollBuilds() async -> Bool {
        guard let builds else { return false }
        var changed = false
        var done = Set<String>()
        for item in await processingBuilds() where done.insert("\(item.accountId).\(item.appId)").inserted {
            guard !Task.isCancelled, var account = try? await storage.fetch(AccountModel.self, id: item.accountId) else { continue }
            account.fillMissingRules()
            let app = DeliveryApp(store: .testFlight, accountId: item.accountId, appId: item.appId, name: "")
            do {
                let fresh = try await builds.recentBuilds(appId: item.appId, account: account)
                if await DeliveryTargetsSync.store(fresh, of: app, storage: storage, now: now()) {
                    changed = true
                    await updateTestFlightWidget(accountId: item.accountId, appId: item.appId, fresh: fresh)
                }
            } catch {
                Log.print.error("[Today] Live refresh of a TestFlight build failed: \(String(describing: type(of: error)), privacy: .public)")
            }
        }
        return changed
    }

    /// Keeps the TestFlight snapshot (`servicesnapshot.testflight.*`) in step
    /// when its latest build is one just read.
    private func updateTestFlightWidget(accountId: String, appId: String, fresh: [BuildModel]) async {
        let cache = ServiceSnapshotCache<TestFlightSummary>(storage: storage)
        let key = ServiceSnapshotKey.testFlight(accountId: accountId, appId: appId)
        guard var cached = await cache.load(key: key), let latest = cached.value.latestBuild,
              let updated = fresh.first(where: { $0.id == latest.id }), updated != latest else { return }
        cached.value.latestBuild = updated
        await cache.save(cached.value, key: key, accountId: accountId, at: now())
    }

    private func provider(accountId: String) async -> (any CodeHostProviding)? {
        if let cached = providerCache[accountId] { return cached }
        guard var account = try? await storage.fetch(AccountModel.self, id: accountId) else { return nil }
        account.fillMissingRules()
        guard let provider = (providers ?? BackendEnvironment.codeHostProviders).makeProvider(for: account, keychain: keychain) else { return nil }
        providerCache[accountId] = provider
        return provider
    }
}
