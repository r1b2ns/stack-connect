import Foundation
import WidgetKit
import StackProtocols

// MARK: - Access

/// Whether the app may fetch a Firebase account's Analytics numbers without
/// asking the user anything.
enum FirebaseAnalyticsWidgetAccess: Equatable, Sendable {
    case ready
    /// A Google sign-in that hasn't granted Analytics, or expired: only the
    /// Analytics dashboard can ask (never a background refresh).
    case needsAccess
}

/// Decides `FirebaseAnalyticsWidgetAccess` from local state only (Keychain,
/// Google login grants, sign-in status stores): no network, no prompt.
@MainActor
protocol FirebaseAnalyticsWidgetAccessChecking {
    func access(for account: AccountModel) -> FirebaseAnalyticsWidgetAccess
}

@MainActor
struct FirebaseAnalyticsWidgetAccessChecker: FirebaseAnalyticsWidgetAccessChecking {
    let keychain: KeyStorable
    var googleAuth: (any GoogleAuthServicing)?
    var signInExpiry: ExpiredSignInResolving?

    func access(for account: AccountModel) -> FirebaseAnalyticsWidgetAccess {
        // A service account reaches Analytics whenever its key works.
        guard let loginId = GoogleLoginReferences.loginId(of: account, keychain: keychain) else { return .ready }
        let expiry = signInExpiry ?? ExpiredSignInResolver(keychain: keychain)
        guard expiry.expiredSignIns(in: [account]).isEmpty else { return .needsAccess }
        let auth = googleAuth ?? GoogleAuthService.shared
        return auth.hasGranted([GoogleSensitiveScopeFeature.analytics.scope], for: loginId) ? .ready : .needsAccess
    }
}

// MARK: - Protocols

/// Feeds the Firebase Analytics widgets' snapshot from what a screen already
/// loaded (no extra request).
@MainActor
protocol FirebaseAnalyticsWidgetRecording: AnyObject {
    /// The Analytics dashboard loaded `projectId`: its numbers become the
    /// project's widget numbers, now.
    func record(_ summary: AnalyticsWidgetSummary, projectId: String, displayName: String, account: AccountModel) async
    /// The Firebase project list of `account` loaded: the projects the widgets
    /// can pin (numbers already fetched are kept).
    func recordProjects(_ projects: [FirebaseProjectModel], account: AccountModel) async
}

/// Keeps the Firebase Analytics widgets' snapshot up to date for the Home.
@MainActor
protocol FirebaseAnalyticsWidgetRefreshing: AnyObject {
    /// The snapshot as last written, `nil` before the first one.
    func currentSnapshot() -> FirebaseAnalyticsWidgetSnapshot?
    /// Rebuilds the list of projects from storage (no network) and writes it
    /// when it changed. Returns the snapshot.
    @discardableResult
    func syncProjects(pinned: [HomeWidgetFirebaseTarget]) async -> FirebaseAnalyticsWidgetSnapshot
    /// `syncProjects(pinned:)`, then fetches the numbers of the pinned
    /// projects and of those already fetched once, in parallel, at most every
    /// `minimumInterval` per project. A project that fails keeps its previous
    /// numbers; a Google sign-in without Analytics access is skipped silently.
    func refresh(pinned: [HomeWidgetFirebaseTarget]) async
    func access(for account: AccountModel) -> FirebaseAnalyticsWidgetAccess
}

// MARK: - Implementation

@MainActor
final class FirebaseAnalyticsWidgetRefresher: FirebaseAnalyticsWidgetRefreshing, FirebaseAnalyticsWidgetRecording {

    typealias FetcherFactory = @MainActor (AccountModel) -> (any AnalyticsWidgetSummaryFetching)?

    /// At most one fetch per project in this interval.
    static let minimumInterval: TimeInterval = 15 * 60
    /// At most one crash-free users by version report per project in this
    /// interval (Today's crash spike card): a heavier GA4 query whose
    /// numbers move slowly, so it doesn't ride every 15-minute refresh.
    static let versionStabilityInterval: TimeInterval = 6 * 3600

    private let storageOverride: PersistentStorable?
    private let fileURL: () -> URL?
    private let fetcherFactory: FetcherFactory
    private let accessChecker: FirebaseAnalyticsWidgetAccessChecking
    private let reloadTimelines: @MainActor () -> Void
    private let now: () -> Date
    private let minimumInterval: TimeInterval

    /// The last fetch attempt per project (`FirebaseAnalyticsWidgetProject.id`),
    /// so a failing project isn't retried on every Home load.
    private var lastAttempts: [String: Date] = [:]
    /// The last per-version report asked per project, so a failing one
    /// waits `versionStabilityInterval` too.
    private var lastVersionAttempts: [String: Date] = [:]
    private var inFlight: Task<Void, Never>?

    /// - Parameters:
    ///   - storage: `nil` ⇒ `SwiftDataStorable.shared`, resolved on first use.
    ///   - fetcherFactory: `nil` ⇒ `AnalyticsDashboardService` with the
    ///     account's stored credentials.
    init(
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        googleAuth: (any GoogleAuthServicing)? = nil,
        accessChecker: FirebaseAnalyticsWidgetAccessChecking? = nil,
        fetcherFactory: FetcherFactory? = nil,
        fileURL: @escaping () -> URL? = { FirebaseAnalyticsWidgetSnapshotStore.fileURL() },
        reloadTimelines: @escaping @MainActor () -> Void = FirebaseAnalyticsWidgetRefresher.reloadWidgetTimelines,
        now: @escaping () -> Date = Date.init,
        minimumInterval: TimeInterval = FirebaseAnalyticsWidgetRefresher.minimumInterval
    ) {
        self.storageOverride = storage
        self.fileURL = fileURL
        self.accessChecker = accessChecker ?? FirebaseAnalyticsWidgetAccessChecker(keychain: keychain, googleAuth: googleAuth)
        self.fetcherFactory = fetcherFactory ?? { account in
            guard let credentials: FirebaseCredentials = keychain.object(forKey: "credentials.\(account.id)"),
                  let provider = BackendEnvironment.firebaseProviders.makeProvider(credentials: credentials, tokens: googleAuth)
            else { return nil }
            return AnalyticsDashboardService(provider: provider)
        }
        self.reloadTimelines = reloadTimelines
        self.now = now
        self.minimumInterval = minimumInterval
    }

    private var storage: PersistentStorable { storageOverride ?? SwiftDataStorable.shared }

    static func reloadWidgetTimelines() {
        FirebaseAnalyticsWidgetKinds.all.forEach { WidgetCenter.shared.reloadTimelines(ofKind: $0) }
    }

    func access(for account: AccountModel) -> FirebaseAnalyticsWidgetAccess {
        accessChecker.access(for: account)
    }

    func currentSnapshot() -> FirebaseAnalyticsWidgetSnapshot? {
        FirebaseAnalyticsWidgetSnapshotStore.load(from: fileURL())
    }

    // MARK: - Project list

    @discardableResult
    func syncProjects(pinned: [HomeWidgetFirebaseTarget]) async -> FirebaseAnalyticsWidgetSnapshot {
        let previous = currentSnapshot()
        let accounts = await firebaseAccounts()
        let snapshot = await catalog(previous: previous, accounts: accounts, pinned: pinned)
        write(snapshot, previous: previous)
        return snapshot
    }

    /// The projects every stored Firebase account can show, from what the app
    /// already has: the previous snapshot, the Growth projects cache, the
    /// account's scope (`appsBundles`) and the pinned widgets. Projects of
    /// accounts that are gone, or outside an account's scope, are dropped.
    private func catalog(
        previous: FirebaseAnalyticsWidgetSnapshot?,
        accounts: [AccountModel]?,
        pinned: [HomeWidgetFirebaseTarget]
    ) async -> FirebaseAnalyticsWidgetSnapshot {
        // Accounts unreadable: keep what was there, never "no account".
        guard let accounts else { return previous ?? .empty }
        let repository = GrowthRepository(storage: storage)
        var projects: [FirebaseAnalyticsWidgetProject] = []
        for account in accounts {
            let scope = GrowthScope(account: account)
            var byId: [String: FirebaseAnalyticsWidgetProject] = [:]
            func add(_ projectId: String, name: String?) {
                guard scope.allows(projectExternalId: projectId) else { return }
                var entry = byId[projectId] ?? FirebaseAnalyticsWidgetProject(accountId: account.id, projectId: projectId, displayName: projectId)
                if let name, !name.isEmpty { entry.displayName = name }
                byId[projectId] = entry
            }
            for bundle in account.appsBundles ?? [] { add(bundle, name: nil) }
            for target in pinned where target.accountId == account.id { add(target.projectId, name: target.displayName) }
            for project in previous?.projects ?? [] where project.accountId == account.id {
                add(project.projectId, name: project.displayName)
                byId[project.projectId]?.metrics = project.metrics
                byId[project.projectId]?.needsAccess = project.needsAccess
                byId[project.projectId]?.versionStability = project.versionStability
            }
            let growth = (try? await repository.projects(accountId: account.id)) ?? []
            for project in growth where project.origin.provider == .firebase {
                add(project.origin.externalId, name: project.name)
            }
            projects += byId.values.map { finished($0, account: account) }
        }
        return FirebaseAnalyticsWidgetSnapshot(
            generatedAt: previous?.generatedAt ?? now(),
            firebaseAccountCount: accounts.count,
            projects: Self.sorted(projects)
        )
    }

    /// Fills what the entry derives from its account (name, deep link).
    private func finished(_ project: FirebaseAnalyticsWidgetProject, account: AccountModel) -> FirebaseAnalyticsWidgetProject {
        var project = project
        project.accountName = account.name
        project.deepLink = DeepLink.analyticsDashboard(accountId: account.id, projectId: project.projectId).url.absoluteString
        return project
    }

    private static func sorted(_ projects: [FirebaseAnalyticsWidgetProject]) -> [FirebaseAnalyticsWidgetProject] {
        projects.sorted {
            let byName = $0.displayName.localizedCaseInsensitiveCompare($1.displayName)
            if byName != .orderedSame { return byName == .orderedAscending }
            return ($0.accountName ?? $0.accountId).localizedCaseInsensitiveCompare($1.accountName ?? $1.accountId) == .orderedAscending
        }
    }

    /// The stored Firebase accounts, `nil` when they can't be read.
    private func firebaseAccounts() async -> [AccountModel]? {
        guard let accounts: [AccountModel] = try? await storage.fetchAll(AccountModel.self) else { return nil }
        return accounts.filter { $0.providerType == .firebase }
    }

    // MARK: - Refresh

    func refresh(pinned: [HomeWidgetFirebaseTarget]) async {
        // One refresh at a time: Home loads overlap (sync, pull to refresh).
        if let inFlight {
            await inFlight.value
            return
        }
        let task = Task { await performRefresh(pinned: pinned) }
        inFlight = task
        await task.value
        inFlight = nil
    }

    private struct Job {
        let id: String
        let projectId: String
        let includesVersionStability: Bool
        let fetcher: any AnalyticsWidgetSummaryFetching
    }

    private func performRefresh(pinned: [HomeWidgetFirebaseTarget]) async {
        let previous = currentSnapshot()
        let accounts = await firebaseAccounts()
        var snapshot = await catalog(previous: previous, accounts: accounts, pinned: pinned)
        let accountsById = Dictionary((accounts ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let pinnedIds = Set(pinned.map(\.id))
        let start = now()

        var access: [String: FirebaseAnalyticsWidgetAccess] = [:]
        var jobs: [Job] = []
        for (index, project) in snapshot.projects.enumerated() {
            guard let account = accountsById[project.accountId] else { continue }
            let accountAccess = access[account.id] ?? accessChecker.access(for: account)
            access[account.id] = accountAccess
            // Never a prompt from here: the widgets say what to do.
            snapshot.projects[index].needsAccess = accountAccess == .needsAccess ? true : nil
            guard pinnedIds.contains(project.id) || project.metrics != nil,
                  !isThrottled(project, at: start) else { continue }
            guard accountAccess == .ready else {
                Log.print.info("[FirebaseWidgets] Skipping \(project.projectId, privacy: .public): Analytics access needed")
                continue
            }
            guard let fetcher = fetcherFactory(account) else {
                Log.print.error("[FirebaseWidgets] No credentials for account \(account.id, privacy: .public)")
                continue
            }
            lastAttempts[project.id] = start
            let includesVersions = isVersionStabilityDue(project, at: start)
            if includesVersions { lastVersionAttempts[project.id] = start }
            jobs.append(Job(id: project.id, projectId: project.projectId, includesVersionStability: includesVersions, fetcher: fetcher))
        }

        if !jobs.isEmpty {
            let results = await Self.fetch(jobs)
            for (id, result) in results {
                guard let index = snapshot.projects.firstIndex(where: { $0.id == id }) else { continue }
                switch result {
                case .success(let summary):
                    snapshot.projects[index].metrics = FirebaseAnalyticsWidgetMetrics(summary: summary, updatedAt: now())
                    snapshot.projects[index].needsAccess = nil
                    // A per-version report that failed keeps the previous one.
                    if let stability = summary.versionStability {
                        snapshot.projects[index].versionStability = stability
                    }
                case .failure(let error):
                    if Self.isAccessError(error) {
                        snapshot.projects[index].needsAccess = true
                    }
                    // Anything else keeps the previous numbers.
                    Log.print.error("[FirebaseWidgets] Refresh of \(snapshot.projects[index].projectId, privacy: .public) failed: \(error.localizedDescription)")
                }
            }
            Log.print.info("[FirebaseWidgets] Refreshed \(results.filter { (try? $0.1.get()) != nil }.count) of \(jobs.count) projects")
        }
        write(snapshot, previous: previous)
    }

    private func isThrottled(_ project: FirebaseAnalyticsWidgetProject, at date: Date) -> Bool {
        if let updatedAt = project.metrics?.updatedAt, date.timeIntervalSince(updatedAt) < minimumInterval { return true }
        if let attempt = lastAttempts[project.id], date.timeIntervalSince(attempt) < minimumInterval { return true }
        return false
    }

    /// The per-version report is asked when the stored one (if any) and the
    /// last attempt are older than `versionStabilityInterval`.
    private func isVersionStabilityDue(_ project: FirebaseAnalyticsWidgetProject, at date: Date) -> Bool {
        if let fetchedAt = project.versionStability?.fetchedAt, date.timeIntervalSince(fetchedAt) < Self.versionStabilityInterval { return false }
        if let attempt = lastVersionAttempts[project.id], date.timeIntervalSince(attempt) < Self.versionStabilityInterval { return false }
        return true
    }

    private nonisolated static func fetch(_ jobs: [Job]) async -> [(String, Result<AnalyticsWidgetSummary, Error>)] {
        await withTaskGroup(of: (String, Result<AnalyticsWidgetSummary, Error>).self) { group in
            for job in jobs {
                let fetcher = job.fetcher
                let id = job.id
                let projectId = job.projectId
                let includesVersions = job.includesVersionStability
                group.addTask {
                    do {
                        return (id, .success(try await fetcher.fetchWidgetSummary(projectId: projectId,
                                                                                   includesVersionStability: includesVersions)))
                    } catch {
                        return (id, .failure(error))
                    }
                }
            }
            var results: [(String, Result<AnalyticsWidgetSummary, Error>)] = []
            for await result in group { results.append(result) }
            return results
        }
    }

    /// The Google login must sign in again, or lacks the Analytics scope.
    private static func isAccessError(_ error: Error) -> Bool {
        if let authError = error as? GoogleAuthError, authError.requiresSignIn { return true }
        return GoogleAccessRecovery.isScopeInsufficient(error)
    }

    // MARK: - Recording

    func record(_ summary: AnalyticsWidgetSummary, projectId: String, displayName: String, account: AccountModel) async {
        var snapshot = currentSnapshot() ?? FirebaseAnalyticsWidgetSnapshot(generatedAt: now(), firebaseAccountCount: nil, projects: [])
        let previous = snapshot
        let id = FirebaseAnalyticsWidgetProject.id(accountId: account.id, projectId: projectId)
        var entry = snapshot.project(id: id) ?? FirebaseAnalyticsWidgetProject(accountId: account.id, projectId: projectId, displayName: displayName)
        entry.displayName = displayName
        entry.metrics = FirebaseAnalyticsWidgetMetrics(summary: summary, updatedAt: now())
        entry.needsAccess = nil
        if let stability = summary.versionStability {
            entry.versionStability = stability
        }
        snapshot.projects.removeAll { $0.id == id }
        snapshot.projects = Self.sorted(snapshot.projects + [finished(entry, account: account)])
        lastAttempts[id] = now()
        write(snapshot, previous: previous)
    }

    func recordProjects(_ projects: [FirebaseProjectModel], account: AccountModel) async {
        var snapshot = currentSnapshot() ?? FirebaseAnalyticsWidgetSnapshot(generatedAt: now(), firebaseAccountCount: nil, projects: [])
        let previous = snapshot
        let kept = Dictionary(
            snapshot.projects.filter { $0.accountId == account.id }.map { ($0.projectId, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        // The list is the account's whole (scoped) project list: it replaces
        // the account's entries, keeping the numbers already fetched.
        // A project without an id ("–", see the project list) can't be pinned.
        let entries = projects.filter { !$0.projectId.isEmpty && $0.projectId != "–" }.map { project -> FirebaseAnalyticsWidgetProject in
            var entry = kept[project.projectId] ?? FirebaseAnalyticsWidgetProject(accountId: account.id, projectId: project.projectId, displayName: project.displayName)
            entry.displayName = project.displayName
            return finished(entry, account: account)
        }
        snapshot.projects = Self.sorted(snapshot.projects.filter { $0.accountId != account.id } + entries)
        write(snapshot, previous: previous)
    }

    // MARK: - Writing

    /// Saves `snapshot` and reloads the widgets, unless nothing they draw changed.
    private func write(_ snapshot: FirebaseAnalyticsWidgetSnapshot, previous: FirebaseAnalyticsWidgetSnapshot?) {
        guard snapshot.projects != previous?.projects || snapshot.firebaseAccountCount != previous?.firebaseAccountCount else { return }
        var snapshot = snapshot
        snapshot.generatedAt = now()
        do {
            try FirebaseAnalyticsWidgetSnapshotStore.save(snapshot, to: fileURL())
            Log.print.info("[FirebaseWidgets] Snapshot written: \(snapshot.projects.count) projects, \(snapshot.projects.filter { $0.metrics != nil }.count) with numbers")
        } catch {
            Log.print.error("[FirebaseWidgets] Snapshot write failed: \(error.localizedDescription)")
            return
        }
        reloadTimelines()
    }
}

// MARK: - Mapping

extension FirebaseAnalyticsWidgetMetrics {

    /// The widgets' numbers from a summary: realtime minutes oldest first,
    /// the last `seriesDays` days of daily active users.
    init(summary: AnalyticsWidgetSummary, updatedAt: Date) {
        let daily = summary.activeUsers.points
            .filter { $0.series == .dau }
            .sorted { $0.date < $1.date }
            .map(\.value)
        let hasDays = !summary.activeUsers.points.isEmpty
        self.init(
            updatedAt: updatedAt,
            realtimeTotal: summary.realtime?.totalUsers,
            // The API's minute 0 is now: draw it last.
            realtimePerMinute: summary.realtime.map { Array($0.usersPerMinute.prefix(Self.realtimeMinutes).reversed()) } ?? [],
            dau: hasDays ? summary.activeUsers.currentDAU : nil,
            wau: hasDays ? summary.activeUsers.currentWAU : nil,
            mau: hasDays ? summary.activeUsers.currentMAU : nil,
            dauSeries: Array(daily.suffix(Self.seriesDays)),
            crashFreeRate: summary.crashFreeUsersRate
        )
    }
}
