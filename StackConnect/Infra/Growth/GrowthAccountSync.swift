import Foundation
import StackProtocols

/// What a Growth sync may fetch for an account. Built on the main actor
/// (Google login scopes live in the Keychain), then shipped to the sync.
struct GrowthSyncOptions: Equatable, Sendable {
    /// Flags and audiences: a Google sign-in login must have granted Remote
    /// Config's scope (no request for a certain 403, and no prompt in the
    /// background).
    var includesFlags = true
    /// Metrics: a Google sign-in login must have granted the Analytics scope.
    var includesMetrics = true

    /// A service account reaches everything; a Google sign-in login only what
    /// it granted.
    @MainActor
    static func options(for account: AccountModel, keychain: KeyStorable, auth: any GoogleAuthServicing) -> GrowthSyncOptions {
        guard let loginId = GoogleLoginReferences.loginId(of: account, keychain: keychain) else { return GrowthSyncOptions() }
        return GrowthSyncOptions(
            includesFlags: auth.hasGranted([GoogleSensitiveScopeFeature.remoteConfig.scope], for: loginId),
            includesMetrics: auth.hasGranted([GoogleSensitiveScopeFeature.analytics.scope], for: loginId)
        )
    }
}

/// One Growth account's leg of the app sync (`SyncService`, only while the
/// `accountCategories` flag is ON): fetch → normalize (adapter) → store
/// (`GrowthRepository`, with the account's scope).
///
/// Projects come first; a project's flags or metrics failing keeps that
/// project's cache and doesn't fail the leg. Metrics are skipped by the
/// lightweight (background) run.
struct GrowthAccountSync: Sendable {

    /// Days of metrics fetched (the Firebase dashboard's range).
    static let metricsDays = 30

    let account: AccountModel
    let adapter: (any GrowthServiceAdapter)?
    let options: GrowthSyncOptions
    let storage: PersistentStorable
    let mode: SyncMode

    func run() async -> SyncChange {
        guard let adapter else {
            Log.print.error("[Sync.Growth] No credentials for \(account.id, privacy: .public)")
            await saveMetadata(projects: 0, error: "Missing credentials")
            return .failed(accountId: account.id, category: .invalidCredentials)
        }
        let repository = GrowthRepository(storage: storage)
        let scope = GrowthScope(account: account)

        let projects: [GrowthProject]
        do {
            let fetched = try await adapter.projects.fetchProjects()
            // Deleted while fetching: write nothing.
            guard await DeletedAccountGuard.exists(accountId: account.id, storage: storage) else {
                await DeletedAccountGuard.purgeIfDeleted(accountId: account.id, storage: storage)
                return SyncChange()
            }
            projects = try await repository.saveProjects(fetched, scope: scope)
        } catch {
            Log.print.error("[Sync.Growth] Projects of \(account.id, privacy: .public) failed: \(error.localizedDescription)")
            await saveMetadata(projects: 0, error: error.userFacingMessage)
            return .failed(accountId: account.id, category: AnalyticsErrorCategory(connectionError: error))
        }

        for project in projects {
            // Deleted mid-sync: stop writing, drop what was written.
            if await DeletedAccountGuard.purgeIfDeleted(accountId: account.id, storage: storage) {
                return SyncChange()
            }
            if options.includesFlags, let flags = adapter.flags {
                do {
                    try await repository.saveDocument(try await flags.fetchDocument(for: project), scope: scope)
                } catch {
                    Log.print.error("[Sync.Growth] Flags of \(project.origin.externalId, privacy: .public) failed, cache kept: \(error.localizedDescription)")
                }
            }
            if mode == .full, options.includesMetrics, let metrics = adapter.metrics {
                do {
                    let series = try await metrics.fetchMetrics(for: project, days: Self.metricsDays)
                    try await repository.saveMetrics(series, projectId: project.id, scope: scope)
                } catch {
                    Log.print.error("[Sync.Growth] Metrics of \(project.origin.externalId, privacy: .public) failed, cache kept: \(error.localizedDescription)")
                }
            }
        }

        if await DeletedAccountGuard.purgeIfDeleted(accountId: account.id, storage: storage) {
            return SyncChange()
        }
        await saveMetadata(projects: projects.count, error: nil)
        Log.print.info("[Sync.Growth] Synced \(projects.count) project(s) of \(account.id, privacy: .public)")
        return SyncChange()
    }

    private func saveMetadata(projects: Int, error: String?) async {
        let metadata = SyncMetadata(accountId: account.id, lastSyncedAt: .now, lastError: error, appsSynced: projects)
        try? await storage.save(metadata, id: "sync.account.\(account.id)")
    }
}
