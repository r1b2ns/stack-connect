import Combine
import Foundation
import StackProtocols
import WidgetKit

// MARK: - Protocol

@MainActor
protocol AppListViewModelProtocol: ObservableObject {
    var uiState: AppListUiState { get set }
    func loadApps() async
    func refresh() async
    func toggleArchive(app: AppModel) async
    func toggleFavorite(app: AppModel) async
    /// The reconnect wizard closed: re-checks the account's status.
    func reconnectDidFinish() async
}

// MARK: - UiState

struct AppListUiState {
    var apps: [AppModel] = []
    var isLoading = false
    var isSyncing = false
    var showSyncToast = false
    var syncError: String?
    var account: AccountModel
    var searchQuery = ""
    var toastMessage: ToastMessage?
    /// Cached phased releases keyed by version id (and app id as a single-platform
    /// fallback), matching the `"phased.{versionId}"` scheme written by SyncService.
    var phasedByVersionId: [String: PhasedReleaseModel] = [:]
    /// The account's problem (`AccountStatusResolving`), shown as a notice
    /// above the apps; `nil` when it has none.
    var accountStatus: AccountStatus?
    /// How the banner reconnects a disconnected account ("Sign In Again",
    /// "Re-import File"); `nil` when it can't be fixed here (working,
    /// reconnecting on its own, needs attention, key file), so the banner
    /// isn't tappable.
    var reconnectMethod: AccountWizardMethod?

    /// Non-archived apps, filtered by search query.
    var filteredApps: [AppModel] {
        let nonArchived = apps.filter { !$0.isArchived }
        guard !searchQuery.trimmingCharacters(in: .whitespaces).isEmpty else { return nonArchived }
        let query = searchQuery.lowercased()
        return nonArchived.filter {
            $0.name.lowercased().contains(query) ||
            $0.bundleId.lowercased().contains(query)
        }
    }

    var favoriteApps: [AppModel] {
        filteredApps.filter { $0.isFavorite }
    }

    var regularApps: [AppModel] {
        filteredApps.filter { !$0.isFavorite }
    }
}

// MARK: - Implementation

@MainActor
final class AppListViewModel: AppListViewModelProtocol {

    @Published var uiState: AppListUiState

    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let firstAppsLoaded: FirstAppsLoadedTracker
    private let statusProvider: AccountStatusProviding
    private var cancellables = Set<AnyCancellable>()

    init(
        account: AccountModel,
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        firstAppsLoaded: FirstAppsLoadedTracker = .shared,
        statusProvider: AccountStatusProviding? = nil,
        notificationCenter: NotificationCenter = .default
    ) {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.uiState = AppListUiState(account: account)
        self.storage = storage
        self.keychain = keychain
        self.analytics = analytics
        self.firstAppsLoaded = firstAppsLoaded
        self.statusProvider = statusProvider ?? AccountStatusService(storage: storage, keychain: keychain)

        // A re-import in place posts `accountsDidChange` (new expiry).
        self.statusProvider.changes
            .merge(with: notificationCenter.publisher(for: .accountsDidChange).map { _ in () }.receive(on: DispatchQueue.main))
            .sink { [weak self] in
                Task { await self?.reloadAccountStatus() }
            }
            .store(in: &cancellables)
    }

    func loadApps() async {
        await reloadAccountStatus()
        _ = await syncApps()
        await reloadAccountStatus()
    }

    /// Pull-to-refresh: same load, tracked as a `refresh` action with its outcome.
    func refresh() async {
        let synced = await syncApps()
        await reloadAccountStatus()
        analytics.track(.action(.refresh, on: .appList, result: synced ? .success : .failure))
    }

    /// Re-reads the stored account (a sync may flag or clear its pending
    /// agreements) and resolves its status.
    func reloadAccountStatus() async {
        let status = await statusProvider.status(forAccountId: uiState.account.id)
        uiState.accountStatus = status
        uiState.reconnectMethod = AccountReconnect.method(for: uiState.account, status: status, keychain: keychain)
    }

    func reconnectDidFinish() async {
        await reloadAccountStatus()
        Log.print.info("[AppList] Reconnect closed; account status: \(String(describing: self.uiState.accountStatus?.level))")
    }

    /// Loads cached apps, then syncs from the API. Returns `true` when the API
    /// sync completed.
    private func syncApps() async -> Bool {
        uiState.isLoading = true

        // 1. Load cached apps from SwiftData (offline-first)
        do {
            let allApps: [AppModel] = try await storage.fetchAll(AppModel.self)
            let cachedApps = allApps
                .filter { $0.accountId == self.uiState.account.id }
                // Defense-in-depth: hide any pre-existing cached row excluded by
                // the per-app export scope (nil/empty scope ⇒ keeps every app).
                .filter { self.uiState.account.allowsApp(bundleId: $0.bundleId) }
                .sorted { a, b in
                    switch (a.lastModifiedDate, b.lastModifiedDate) {
                    case let (dateA?, dateB?): return dateA > dateB
                    case (_?, nil):            return true
                    case (nil, _?):            return false
                    case (nil, nil):           return a.name < b.name
                    }
                }
            if !cachedApps.isEmpty {
                uiState.apps = cachedApps
                uiState.isLoading = false
                // Offline-first phased read: covers the no-credentials path below,
                // which returns before the network sync runs.
                await loadCachedPhased(for: uiState.apps)
            }
        } catch {
            Log.print.error("[AppList] Failed to load cached apps: \(error.localizedDescription)")
        }

        // 2. Sync from API
        uiState.isSyncing = true
        if !uiState.apps.isEmpty {
            uiState.showSyncToast = true
        }

        do {
            guard let credentials: AppleCredentials = keychain.object(forKey: "credentials.\(self.uiState.account.id)") else {
                Log.print.error("[AppList] No credentials found for account: \(self.uiState.account.name)")
                uiState.isLoading = false
                uiState.isSyncing = false
                return false
            }

            let connection = AppleAccountConnection(credentials: credentials)
            // Per-app export scope: exclude apps outside the imported account's
            // allowlist so they are never persisted or shown (nil/empty ⇒ all).
            let remoteApps = try await connection.fetchApps().filter {
                self.uiState.account.allowsApp(bundleId: $0.bundleId)
            }

            var appModels = remoteApps.map { appInfo in
                let cached = self.uiState.apps.first { $0.id == appInfo.id }
                return AppModel(
                    id: appInfo.id,
                    name: appInfo.name,
                    bundleId: appInfo.bundleId,
                    platform: appInfo.platform,
                    accountId: self.uiState.account.id,
                    iconUrl: cached?.iconUrl,
                    appStoreState: cached?.appStoreState,
                    versionString: cached?.versionString,
                    lastModifiedDate: cached?.lastModifiedDate,
                    isArchived: cached?.isArchived ?? false,
                    isFavorite: cached?.isFavorite ?? false,
                    platformVersions: cached?.platformVersions,
                    awaitingVersions: cached?.awaitingVersions
                )
            }.sorted { a, b in
                switch (a.lastModifiedDate, b.lastModifiedDate) {
                case let (dateA?, dateB?): return dateA > dateB
                case (_?, nil):            return true
                case (nil, _?):            return false
                case (nil, nil):           return a.name < b.name
                }
            }

            // 3. Enrich only non-archived apps (expensive API calls)
            let nonArchived = appModels.filter { !$0.isArchived }
            let enriched = await enrichApps(nonArchived, using: connection)
            let enrichedMap = Dictionary(uniqueKeysWithValues: enriched.map { ($0.id, $0) })

            appModels = appModels.map { app in
                enrichedMap[app.id] ?? app
            }

            uiState.apps = appModels

            // Re-read phased against the freshly enriched per-version ids.
            await loadCachedPhased(for: uiState.apps)

            // 4. Persist enriched models to SwiftData
            for app in appModels {
                try await storage.save(app, id: "\(self.uiState.account.id).\(app.id)")
            }

            Log.print.info("[AppList] Synced \(appModels.count) apps for account: \(self.uiState.account.name)")
            await firstAppsLoaded.recordAppsLoaded(count: appModels.count, provider: .apple, on: .appList)

        } catch {
            uiState.syncError = error.userFacingMessage
            Log.print.error("[AppList] Sync failed: \(error.localizedDescription)")
            uiState.isLoading = false
            uiState.isSyncing = false
            return false
        }

        uiState.isLoading = false
        uiState.isSyncing = false
        return true
    }

    func toggleArchive(app: AppModel) async {
        analytics.track(.buttonTap(.archive, on: .appList))
        guard let idx = uiState.apps.firstIndex(where: { $0.id == app.id }) else { return }
        uiState.apps[idx].isArchived.toggle()
        let updated = uiState.apps[idx]
        let parameters = [AnalyticsParameterKey.enabled: AnalyticsValue.bool(updated.isArchived)]

        do {
            try await storage.save(updated, id: "\(uiState.account.id).\(updated.id)")
            // Refresh widgets so archived apps' reviews disappear immediately.
            WidgetCenter.shared.reloadAllTimelines()
            let text = updated.isArchived
                ? String(localized: "App archived")
                : String(localized: "App unarchived")
            uiState.toastMessage = ToastMessage(text, icon: "archivebox.fill")
            Log.print.info("[AppList] Toggled archive for \(updated.name): \(updated.isArchived)")
            analytics.track(.action(.toggleArchive, on: .appList, result: .success, parameters: parameters))
        } catch {
            uiState.apps[idx].isArchived.toggle() // revert
            Log.print.error("[AppList] Toggle archive failed: \(error.localizedDescription)")
            analytics.track(.action(.toggleArchive, on: .appList, result: .failure, parameters: parameters))
        }
    }

    func toggleFavorite(app: AppModel) async {
        analytics.track(.buttonTap(.favorite, on: .appList))
        guard let idx = uiState.apps.firstIndex(where: { $0.id == app.id }) else { return }
        uiState.apps[idx].isFavorite.toggle()
        let updated = uiState.apps[idx]
        let parameters = [AnalyticsParameterKey.enabled: AnalyticsValue.bool(updated.isFavorite)]

        do {
            try await storage.save(updated, id: "\(uiState.account.id).\(updated.id)")
            let text = updated.isFavorite
                ? String(localized: "Added to favorites")
                : String(localized: "Removed from favorites")
            uiState.toastMessage = ToastMessage(text, icon: updated.isFavorite ? "star.fill" : "star")
            Log.print.info("[AppList] Toggled favorite for \(updated.name): \(updated.isFavorite)")
            analytics.track(.action(.toggleFavorite, on: .appList, result: .success, parameters: parameters))
        } catch {
            uiState.apps[idx].isFavorite.toggle() // revert
            Log.print.error("[AppList] Toggle favorite failed: \(error.localizedDescription)")
            analytics.track(.action(.toggleFavorite, on: .appList, result: .failure, parameters: parameters))
        }
    }

    // MARK: - Private

    /// Offline read of cached phased releases (keyed by version id, matching the
    /// `"phased.{versionId}"` scheme written by SyncService) for every per-platform
    /// version id (plus the app id as a fallback for single-platform apps that
    /// predate per-version ids). Never throws.
    private func loadCachedPhased(for apps: [AppModel]) async {
        var keys = Set<String>()
        for app in apps {
            let ids = ((app.awaitingVersions ?? []) + (app.platformVersions ?? [])).compactMap { $0.id }
            if ids.isEmpty { keys.insert(app.id) } else { keys.formUnion(ids) }
        }
        var map: [String: PhasedReleaseModel] = [:]
        for key in keys {
            if let phased = try? await storage.fetch(PhasedReleaseModel.self, id: "phased.\(key)") {
                map[key] = phased
            }
        }
        uiState.phasedByVersionId = map
    }

    private struct AppEnrichment: Sendable {
        let appId: String
        let iconUrl: String?
        let appStoreState: AppStoreState?
        let versionString: String?
        let lastModifiedDate: Date?
        let platformVersions: [AppPlatformVersion]
        let awaitingVersions: [AppPlatformVersion]
    }

    private func enrichApps(_ apps: [AppModel], using connection: AppleAccountConnection) async -> [AppModel] {
        let enrichments = await withTaskGroup(of: AppEnrichment.self) { group in
            for app in apps {
                let appId = app.id
                let hasIcon = app.iconUrl != nil
                group.addTask {
                    async let iconUrl = hasIcon ? nil : connection.fetchIconUrl(appId: appId)
                    let versions = (try? await connection.fetchAppStoreVersions(appId: appId, limit: 20)) ?? []
                    // Most recent first, so the overall "latest" and the per-platform
                    // latest both come out correctly.
                    let sorted = versions.sorted { ($0.createdDate ?? .distantPast) > ($1.createdDate ?? .distantPast) }
                    let latestVersion = sorted.first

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
                                id: version.id
                            )
                        )
                    }

                    // Every awaiting-eligible version (not deduped to latest-per-platform),
                    // so a still-phasing readyForSale version survives a newer prepared one.
                    let awaitingVersions: [AppPlatformVersion] = sorted.compactMap { version in
                        guard version.appStoreState?.isAwaitingReleaseEligible == true,
                              let platform = version.platform?.rawValue else { return nil }
                        return AppPlatformVersion(
                            platform: platform,
                            appStoreState: version.appStoreState,
                            versionString: version.versionString,
                            id: version.id
                        )
                    }

                    let icon = await iconUrl

                    return AppEnrichment(
                        appId: appId,
                        iconUrl: icon,
                        appStoreState: latestVersion?.appStoreState,
                        versionString: latestVersion?.versionString,
                        lastModifiedDate: latestVersion?.createdDate,
                        platformVersions: platformVersions,
                        awaitingVersions: awaitingVersions
                    )
                }
            }

            var result: [AppEnrichment] = []
            for await enrichment in group {
                result.append(enrichment)
            }
            return result
        }

        let enrichmentMap = Dictionary(uniqueKeysWithValues: enrichments.map { ($0.appId, $0) })

        var enrichedApps = apps.map { app in
            var enriched = app
            if let e = enrichmentMap[app.id] {
                if let url = e.iconUrl { enriched.iconUrl = url }
                if let state = e.appStoreState { enriched.appStoreState = state }
                if let ver = e.versionString { enriched.versionString = ver }
                if let date = e.lastModifiedDate { enriched.lastModifiedDate = date }
                if !e.platformVersions.isEmpty {
                    enriched.platformVersions = e.platformVersions
                    enriched.awaitingVersions = e.awaitingVersions
                }
                enriched.hasReviewPending = enriched.appStoreState?.isReviewPending ?? false
            }
            return enriched
        }

        // Sort by last modified date (most recent first), apps without date at the end
        enrichedApps.sort { a, b in
            switch (a.lastModifiedDate, b.lastModifiedDate) {
            case let (dateA?, dateB?): return dateA > dateB
            case (_?, nil):            return true
            case (nil, _?):            return false
            case (nil, nil):           return a.name < b.name
            }
        }

        return enrichedApps
    }

}
