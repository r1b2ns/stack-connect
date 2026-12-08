import Foundation

/// Reads what deliveries are made of from storage (no network): the code
/// host snapshots of the watched repositories, the projects, the store apps
/// the device knows, each linked app's stored builds and the delivery
/// memory. Shared by Today's provider, the delivery tracker, the sync's
/// delivery step and the live refresh.
@MainActor
struct DeliveryDataLoader {

    /// Everything but the builds.
    struct Context {
        var accounts: [String: AccountModel]
        var repositories: [DeliveryRepositoryRuns]
        /// `CodeRepository.id` → the apps it delivers to.
        var links: [String: DeliveryLinkResolver.Link]
        var catalog: [DeliveryCatalogApp]
        var memory: DeliveryMemory

        /// Every app some watched repository delivers to, once.
        var linkedApps: [DeliveryApp] {
            var seen = Set<String>()
            return links.sorted { $0.key < $1.key }.flatMap(\.value.apps).filter { seen.insert($0.key).inserted }
        }
    }

    let storage: PersistentStorable
    var featureFlags: FeatureFlags = .shared
    var projects: (any ProjectStoring)?

    // MARK: Context

    /// - Parameter accounts: the stored accounts (rules filled), when the
    ///   caller already read them.
    func loadContext(accounts storedAccounts: [String: AccountModel]? = nil) async -> Context {
        let accounts: [String: AccountModel]
        if let given = storedAccounts {
            accounts = given
        } else {
            accounts = await loadAccounts()
        }
        let codeHostIds = Set(accounts.values.filter {
            $0.providerType.codeHost != nil && SyncService.isSynced($0, featureFlags: featureFlags)
        }.map(\.id))
        let snapshots = codeHostIds.isEmpty ? [] : ((try? await storage.fetchAll(CodeHostRepositorySnapshot.self)) ?? [])
            .filter { codeHostIds.contains($0.accountId) }
            .sorted { ($0.accountId, $0.repository.id) < ($1.accountId, $1.repository.id) }
        let memory = ((try? await storage.fetch(DeliveryMemory.self, id: DeliveryMemory.storageId)) ?? nil) ?? .empty
        guard !snapshots.isEmpty else {
            return Context(accounts: accounts, repositories: [], links: [:], catalog: [], memory: memory)
        }

        let projectList = (try? await (projects ?? ProjectStore.store(for: storage)).projects()) ?? []
        let catalog = await loadCatalog(accounts: accounts)
        let firebaseAccountIds = Set(accounts.values.filter { $0.providerType == .firebase }.map(\.id))
        var links: [String: DeliveryLinkResolver.Link] = [:]
        for snapshot in snapshots where links[snapshot.repository.id] == nil {
            if let link = DeliveryLinkResolver.link(for: snapshot.repository, projects: projectList, catalog: catalog,
                                                    firebaseAccountIds: firebaseAccountIds) {
                links[snapshot.repository.id] = link
            }
        }
        let repositories = snapshots.map {
            DeliveryRepositoryRuns(accountId: $0.accountId, repository: $0.repository, runs: $0.runs, events: $0.events ?? [])
        }
        return Context(accounts: accounts, repositories: repositories, links: links, catalog: catalog, memory: memory)
    }

    private func loadAccounts() async -> [String: AccountModel] {
        let stored = (try? await storage.fetchAll(AccountModel.self)) ?? []
        return Dictionary(stored.map { account -> (String, AccountModel) in
            var account = account
            account.fillMissingRules()
            return (account.id, account)
        }, uniquingKeysWith: { first, _ in first })
    }

    /// The App Store apps (TestFlight visible) and the Google Play apps of
    /// the stored accounts, archived ones left out.
    private func loadCatalog(accounts: [String: AccountModel]) async -> [DeliveryCatalogApp] {
        var catalog: [DeliveryCatalogApp] = []
        let apps = (try? await storage.fetchAll(AppModel.self)) ?? []
        for app in apps.sorted(by: { ($0.accountId, $0.id) < ($1.accountId, $1.id) }) where !app.isArchived {
            guard let account = accounts[app.accountId], account.providerType == .apple, account.canView(.testFlight) else { continue }
            catalog.append(DeliveryCatalogApp(store: .testFlight, accountId: app.accountId, appId: app.id, name: app.name,
                                              identifier: app.bundleId, iconUrl: app.iconUrl, platform: app.platform))
        }
        for account in accounts.values.filter({ $0.providerType == .googlePlay }).sorted(by: { $0.id < $1.id }) {
            let list = ((try? await storage.fetch([GooglePlayAppItem].self, id: GooglePlayAppItem.cacheKey(accountId: account.id))) ?? nil) ?? []
            for app in list where !app.isArchived {
                catalog.append(DeliveryCatalogApp(store: .googlePlay, accountId: account.id, appId: app.packageName,
                                                  name: app.displayName, identifier: app.packageName, iconUrl: app.iconUrl,
                                                  platform: "ANDROID"))
            }
        }
        return catalog
    }

    // MARK: Builds

    /// The stored builds of `apps`, by `DeliveryApp.key`.
    func loadBuilds(of apps: [DeliveryApp]) async -> [String: [DeliveryStoreBuild]] {
        var builds: [String: [DeliveryStoreBuild]] = [:]
        for app in apps where builds[app.key] == nil {
            switch app.store {
            case .testFlight:
                let id = DeliveryTestFlightBuilds.storageId(accountId: app.accountId, appId: app.appId)
                let stored = (try? await storage.fetch(DeliveryTestFlightBuilds.self, id: id)) ?? nil
                builds[app.key] = stored?.storeBuilds(appKey: app.key) ?? []
            case .googlePlay:
                let id = GooglePlayVersionCodesSeenCache.cacheKey(accountId: app.accountId, packageName: app.appId)
                let stored = (try? await storage.fetch(GooglePlayVersionCodesSeenCache.self, id: id)) ?? nil
                builds[app.key] = Self.storeBuilds(of: stored, appKey: app.key)
            case .appDistribution:
                let id = DeliveryAppDistributionReleases.storageId(accountId: app.accountId, appId: app.appId)
                let stored = (try? await storage.fetch(DeliveryAppDistributionReleases.self, id: id)) ?? nil
                builds[app.key] = stored?.storeBuilds(appKey: app.key) ?? []
            }
        }
        return builds
    }

    /// The versionCodes that appeared after the first record: each reached
    /// its track between the app's previous check and the one that saw it.
    static func storeBuilds(of record: GooglePlayVersionCodesSeenCache?, appKey: String) -> [DeliveryStoreBuild] {
        (record?.newSightings ?? []).map { track, sighting in
            DeliveryStoreBuild(
                id: "\(track).\(sighting.versionCode)", appKey: appKey, version: sighting.versionName,
                buildNumber: sighting.versionCode, earliest: sighting.notSeenAt ?? sighting.firstSeenAt,
                latest: sighting.firstSeenAt, state: .ready, track: track
            )
        }
    }
}
