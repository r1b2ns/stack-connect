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
/// full sync. Polls nothing when nothing is live; stops when a host asks to
/// slow down. Only the accounts the sync covers (`SyncService.isSynced`).
@MainActor
final class TodayLiveRefresher: TodayLiveRefreshing {

    static let interval: Duration = .seconds(30)

    /// A live run and where it is stored.
    struct LiveRun: Equatable {
        let accountId: String
        let snapshotId: String
        let run: CodePipelineRun
        let repository: CodeRepository
    }

    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let providers: (any CodeHostProviderMaking)?
    private let featureFlags: FeatureFlags
    private let interval: Duration
    private let sleep: @Sendable (Duration) async throws -> Void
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
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.storage = storage
        self.keychain = keychain
        self.providers = providers
        self.featureFlags = featureFlags
        self.interval = interval
        self.sleep = sleep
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
            guard !(await liveRuns()).isEmpty else {
                Log.print.info("[Today] Live refresh ended: nothing live")
                return
            }
            do {
                try await sleep(interval)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            let outcome = await poll()
            if outcome.changed {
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

    private func provider(accountId: String) async -> (any CodeHostProviding)? {
        if let cached = providerCache[accountId] { return cached }
        guard var account = try? await storage.fetch(AccountModel.self, id: accountId) else { return nil }
        account.fillMissingRules()
        guard let provider = (providers ?? BackendEnvironment.codeHostProviders).makeProvider(for: account, keychain: keychain) else { return nil }
        providerCache[accountId] = provider
        return provider
    }
}
