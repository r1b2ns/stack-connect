#if DEBUG
import Foundation
import SwiftData

/// Composition root of the fake data mode (DEBUG only, see `docs/FAKE_DATA.md`).
///
/// Called once from `StackConnectApp.init` when `FakeDataMode.current.isEnabled`,
/// before any screen exists. It swaps every backend seam for its in-memory fake
/// and isolates everything the app persists:
///
/// | Seam | Real | Fake |
/// |---|---|---|
/// | SwiftData | App Group store | `Application Support/FakeData/FakeData.store` |
/// | Keys | Keychain | `FakeKeyStorable` (in memory, seeded each launch) |
/// | Authenticator codes | Keychain | `InMemoryAuthenticatorStore` (`FakeAuthenticatorCatalog`) |
/// | Preferences (`UserDefaultsStorable`) | standard defaults | `…fakedata` suite |
/// | App Store Connect / Google Play | Rust core | `FakeCoreProviderFactory` |
/// | Firebase REST APIs | URLSession + OAuth | `FakeFirebaseServer` |
/// | App Store rating summary | iTunes Lookup | `FakeRatingSummaryFetcher` |
/// | GitHub / GitLab / Azure DevOps | REST APIs | `FakeCodeHostProviderFactory` (`FakeCodeHostCatalog`) |
/// | Widget icon cache | App Group container | private folder (App Group with `-StackFakeDataWidgets YES`) |
/// | WidgetKit snapshot | App Group container | private folder (App Group with `-StackFakeDataWidgets YES`) |
/// | Firebase Analytics widgets snapshot | App Group container | private folder (App Group with `-StackFakeDataWidgets YES`) |
/// | `URLSession.shared` | network | `FakeNetworkURLProtocol` (fake images, everything else refused) |
/// | Revenue hooks and events | App Group container | private folder (`FakeRevenueCatalog`) |
enum FakeDataBootstrap {

    static let defaultsSuiteName = "zeroSixteen.stackconnect.fakedata"

    /// Installs the fakes and returns the fake SwiftData container.
    @MainActor
    static func install(mode: FakeDataMode, clock: FakeClock = FakeClock()) throws -> ModelContainer {
        let directory = try baseDirectory()
        if mode.shouldReset || mode.startsEmpty {
            reset(directory: directory)
        }

        // Settings › "Delete All Accounts" ran in an earlier fake session:
        // the store stays empty (no demo data seeded again) until
        // `-StackFakeDataReset YES` wipes the directory, marker included.
        let seeds = !mode.startsEmpty && !hasFactoryResetMarker(in: directory)

        let container = try makeContainer(directory: directory)
        // Before any flag read below.
        FeatureFlags.sessionDefaults.merge(sessionDefaults(for: mode)) { _, fake in fake }
        // No Google Play account unless `googlePlayAccounts` is ON (launch
        // argument): this mode is used to capture App Store screenshots. The
        // flag is deliberately NOT turned on through `sessionDefaults`.
        let includesGooglePlay = FeatureFlags.shared.isEnabled(.googlePlayAccounts)
        // One Northwind account per code host (every host unless
        // `-StackFakeCodeHosts` narrows it).
        let codeHosts = mode.codeHosts
        if seeds {
            // `-StackFakeDataEmpty YES`: no account at all (UI tests).
            try FakeDataSeeder.seedIfNeeded(container: container, clock: clock, includesGooglePlay: includesGooglePlay,
                                            appleIdSession: mode.seedsAppleIdSession, codeHosts: codeHosts,
                                            extraAccounts: mode.extraAccounts)
        }
        if seeds {
            // One project linking an item of every store.
            try FakeDataSeeder.seedDemoProject(container: container, clock: clock, includesGooglePlay: includesGooglePlay,
                                               codeHosts: codeHosts)
            // `-StackFakeProjectIcons YES`: a second project with a symbol icon.
            if mode.seedsProjectIcons {
                try FakeDataSeeder.seedIconDemoProject(container: container, clock: clock)
            }
        }
        // Now's white label deliveries need its Azure DevOps repository.
        let includesWhiteLabel = codeHosts.contains(.azureDevOps)
        if seeds {
            // Now's TestFlight, downloads and Remote Config caches, fresh.
            // And the code host accounts' runs, pull requests and tags.
            try FakeDataSeeder.seedTodayCaches(container: container, clock: clock, codeHosts: codeHosts)
            // And the deliveries (push → CI → store).
            try FakeDataSeeder.seedDeliveries(container: container, clock: clock, includesWhiteLabel: includesWhiteLabel,
                                              includesGooglePlay: includesGooglePlay)
        }
        if let developerId = mode.playDeveloperId, seeds {
            try FakeDataSeeder.setPlayDeveloperId(developerId, container: container)
        }

        let keys = FakeKeyStorable()
        if seeds {
            // `-StackFakeExtraAccounts <n>`: the extra accounts' own credentials.
            let extras = FakeDataSeeder.extraAccounts(count: mode.extraAccounts, clock: clock,
                                                      includesGooglePlay: includesGooglePlay, codeHosts: codeHosts)
            FakeDataSeeder.writeCredentials(into: keys, appleIdSession: mode.seedsAppleIdSession, codeHosts: codeHosts,
                                            extraAccounts: extras)
        }
        KeychainStorable.shared = keys
        // Authenticator codes: in memory, seeded each launch (`-StackFakeDataEmpty YES`: none).
        AuthenticatorStore.shared = InMemoryAuthenticatorStore(
            accounts: !seeds ? [] : FakeAuthenticatorCatalog.accounts(clock: clock, includesGooglePlay: includesGooglePlay)
        )

        if let defaults = UserDefaults(suiteName: defaultsSuiteName) {
            UserDefaultsStorable.sharedDefaults = defaults
            if seeds {
                seedDashboardIfNeeded(UserDefaultsStorable(defaults: defaults))
            }
        }

        let playDevelopers = FakeGooglePlayCatalog.makeDevelopers(clock: clock)
        if mode.simulatesPlayQuota {
            // `-StackFakePlayQuota YES`: release summaries hit Google's quota.
            playDevelopers.forEach { $0.state.write { $0.releaseSummariesQuotaExceeded = true } }
        }
        BackendEnvironment.coreProviders = FakeCoreProviderFactory(
            appStoreConnect: FakeAppStoreConnectBackend(clock: clock, teams: FakeAppStoreConnectCatalog.makeTeams(
                clock: clock, includesWhiteLabel: includesWhiteLabel, includesTodaySignals: true
            )),
            googlePlay: FakeGooglePlayBackend(clock: clock, developers: playDevelopers)
        )
        // `-StackFakeFirebaseAnalyticsDenied YES`: the Analytics link answers 403.
        BackendEnvironment.firebaseProviders = FakeFirebaseProviderFactory(
            server: FakeFirebaseServer(clock: clock, deniesAnalyticsDetails: mode.deniesFirebaseAnalytics)
        )
        BackendEnvironment.ratingSummaryFetcher = FakeRatingSummaryFetcher()
        BackendEnvironment.codeHostProviders = FakeCodeHostProviderFactory(clock: clock)
        // Settings › Push never reaches the real relay with invented repositories.
        BackendEnvironment.pushRelay = FakePushRelayClient()
        // Nor App Store Connect's webhook endpoints, and the demo apps' hooks
        // never reach the App Group the extensions read.
        let webhooks = InMemoryAppStoreWebhookManager()
        BackendEnvironment.appStoreWebhooks = FakeAppStoreWebhookManagerFactory(manager: webhooks)
        // Nor the Google Play accounts' Google Cloud projects (Pub/Sub).
        BackendEnvironment.googlePubSub = FakeGooglePubSubSessionFactory()
        AppStoreHookDirectory.directoryOverride = directory.appendingPathComponent("PushAlerts", isDirectory: true)
        restoreAppStoreWebhooks(into: webhooks, removingOne: mode.removesAscWebhook && seeds)
        if seeds {
            // Revenue alerts on for the demo apps, and their events (the
            // Revenue screen), in the private folder above.
            FakeRevenueCatalog.seed(clock: clock, includesGooglePlay: includesGooglePlay, webhooks: webhooks)
        }

        if mode.feedsHomeScreenWidgets {
            // `-StackFakeDataWidgets YES`: the WidgetKit extension can only read
            // the App Group, so the snapshot and the icons go there (they replace
            // the real widget snapshot until the next real sync).
            WidgetIconCache.directoryOverride = nil
            WidgetDashboardSnapshotStore.directoryOverride = nil
            FirebaseAnalyticsWidgetSnapshotStore.directoryOverride = nil
        } else {
            WidgetIconCache.directoryOverride = directory.appendingPathComponent("WidgetIcons", isDirectory: true)
            WidgetDashboardSnapshotStore.directoryOverride = directory.appendingPathComponent("Widget", isDirectory: true)
            FirebaseAnalyticsWidgetSnapshotStore.directoryOverride = directory.appendingPathComponent("Widget", isDirectory: true)
        }
        if seeds {
            seedFirebaseWidgetProjects()
        }
        URLProtocol.registerClass(FakeNetworkURLProtocol.self)
        // `-StackFakeLiveActivities YES`: the demo Live Activities (ends the
        // running ones first), else the demo review hook leaves the App Group.
        FakeLiveActivityStarter.startIfRequested(mode: mode)

        Log.print.notice("[FakeData] Fake data mode ON (store: \(directory.path, privacy: .public), reset: \(mode.shouldReset), home-screen widgets: \(mode.feedsHomeScreenWidgets), Play quota: \(mode.simulatesPlayQuota), Apple ID session: \(mode.seedsAppleIdSession), extra accounts: \(mode.extraAccounts))")
        return container
    }

    /// The apps turned on in an earlier fake session get their webhooks back
    /// (the in-memory App Store Connect starts empty). `removingOne`
    /// (`-StackFakeAscWebhookRemoved YES`): the first enabled app's webhook
    /// stays missing, as if deleted in App Store Connect; with no app on,
    /// Northwind's Ledger Pocket is listed as on with no webhook behind it.
    @MainActor
    private static func restoreAppStoreWebhooks(into webhooks: InMemoryAppStoreWebhookManager, removingOne: Bool) {
        let hooks = AppStoreHookDirectory.shared
        var entries = hooks.allEntries()
        if removingOne {
            if let removed = entries.firstIndex(where: \.isEnabled) {
                entries.remove(at: removed)
            } else {
                let ledger = FakeAppStoreConnectCatalog.ledger
                let missing = AppStoreHookEntry(
                    hookId: "fake-asc-removed", accountId: FakeDataSeeder.AccountID.northwindAppStore, appId: ledger.id,
                    appName: ledger.name, bundleId: ledger.bundleId, iconUrl: nil, webhookId: "fake-removed-webhook",
                    isEnabled: true, eventTypes: AppStoreWebhookEvents.all, versions: [:], enabledAt: Date()
                )
                do {
                    try hooks.write(hooks.allEntries().filter { $0.appKey != missing.appKey } + [missing])
                } catch {
                    Log.print.error("[FakeData] Removed webhook seed failed: \(error.localizedDescription)")
                }
            }
            Log.print.notice("[FakeData] One App Store Connect webhook left missing (-StackFakeAscWebhookRemoved)")
        }
        webhooks.restoreWebhooks(of: entries)
    }

    /// The flags the fake data mode turns ON for the launch
    /// (`FeatureFlags.sessionDefaults`: never persisted, a stored value such
    /// as a `-featureFlag.X NO` launch argument still wins):
    /// - `googlePlayReleaseWrites`: release writes run against the in-memory
    ///   Play backend (plan R6).
    static func sessionDefaults(for mode: FakeDataMode) -> [FeatureFlag: Bool] {
        [.googlePlayReleaseWrites: true]
    }

    /// A fresh fake session opens on a full dashboard (every Home widget):
    /// the Firebase Analytics widgets pin Trailhead (realtime, active users)
    /// and Mosaic Notes (stability), so the Home refreshes both projects.
    /// Running Pipelines comes first, at the top of the scroll: the Home
    /// opens on the live CI runs of the GitHub, GitLab and Azure DevOps
    /// accounts, then the store and analytics widgets. Only written when no layout is stored: an existing
    /// fake session needs `-StackFakeDataReset YES` to get it.
    private static func seedDashboardIfNeeded(_ preferences: KeyStorable) {
        guard preferences.data(forKey: HomeViewModel.widgetsStorageKey) == nil else { return }
        preferences.setObject(seededDashboard(), forKey: HomeViewModel.widgetsStorageKey)
    }

    /// The Home widgets of a fresh fake session, in order.
    static func seededDashboard() -> [HomeWidgetConfiguration] {
        let trailhead = firebaseWidgetTarget(FakeFirebaseCatalog.trailhead)
        let mosaic = firebaseWidgetTarget(FakeFirebaseCatalog.mosaic)
        let kinds = [.runningPipelines] + HomeWidgetKind.allCases.filter { $0 != .runningPipelines }
        return kinds.map { kind -> HomeWidgetConfiguration in
            switch kind {
            case .firebaseRealtime, .firebaseActiveUsers:
                return HomeWidgetConfiguration(kind: kind, firebaseProject: trailhead)
            case .firebaseStability:
                return HomeWidgetConfiguration(kind: kind, firebaseProject: mosaic)
            default:
                return HomeWidgetConfiguration(kind: kind)
            }
        }
    }

    private static func firebaseWidgetTarget(_ project: FakeFirebaseCatalog.Project) -> HomeWidgetFirebaseTarget {
        HomeWidgetFirebaseTarget(accountId: FakeDataSeeder.AccountID.northwindFirebase, projectId: project.projectId,
                                 displayName: project.displayName, accountName: "Northwind Labs")
    }

    /// Lists the fake Firebase projects in the Firebase Analytics widgets'
    /// snapshot (pickers of Customize Widgets and of the home-screen widgets),
    /// keeping numbers already fetched. The Home fetches the numbers.
    private static func seedFirebaseWidgetProjects() {
        let accountId = FakeDataSeeder.AccountID.northwindFirebase
        let previous = FirebaseAnalyticsWidgetSnapshotStore.load()
        let fake = FakeFirebaseCatalog.projects.map { project in
            var entry = previous?.project(accountId: accountId, projectId: project.projectId)
                ?? FirebaseAnalyticsWidgetProject(accountId: accountId, projectId: project.projectId, displayName: project.displayName)
            entry.accountName = "Northwind Labs"
            entry.deepLink = DeepLink.analyticsDashboard(accountId: accountId, projectId: project.projectId).url.absoluteString
            return entry
        }
        let snapshot = FirebaseAnalyticsWidgetSnapshot(
            generatedAt: Date(),
            firebaseAccountCount: 1,
            projects: fake.sorted { $0.displayName < $1.displayName }
        )
        do {
            try FirebaseAnalyticsWidgetSnapshotStore.save(snapshot)
        } catch {
            Log.print.error("[FakeData] Firebase widgets snapshot seed failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Factory reset

    /// The file that says Settings › "Delete All Accounts" emptied this fake
    /// store (`FakeDataBootstrap.reset(directory:)` removes it).
    static let factoryResetMarkerName = "FactoryReset.marker"

    static func hasFactoryResetMarker(in directory: URL) -> Bool {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent(factoryResetMarkerName).path)
    }

    /// Called by the factory reset in fake data mode: later launches without
    /// `-StackFakeDataReset YES` keep the store empty instead of seeding the
    /// demo accounts again.
    static func markFactoryReset(in directory: URL? = nil) {
        do {
            let directory = try directory ?? baseDirectory()
            try Data().write(to: directory.appendingPathComponent(factoryResetMarkerName))
            Log.print.notice("[FakeData] Factory reset: no demo data until -StackFakeDataReset YES")
        } catch {
            Log.print.error("[FakeData] Factory reset marker not written: \(error.localizedDescription)")
        }
    }

    // MARK: - Store

    static func baseDirectory() throws -> URL {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        let directory = support.appendingPathComponent("FakeData", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    static func storeURL(in directory: URL) -> URL {
        directory.appendingPathComponent("FakeData.store")
    }

    static func makeContainer(directory: URL) throws -> ModelContainer {
        let configuration = ModelConfiguration("FakeData", url: storeURL(in: directory))
        return try ModelContainer(for: PersistedItem.self, configurations: configuration)
    }

    /// Deletes the fake store (and its WAL/SHM files), the fake icon cache and
    /// the fake preferences suite, so the next container starts empty.
    static func reset(directory: URL) {
        let fileManager = FileManager.default
        if let contents = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            for url in contents {
                try? fileManager.removeItem(at: url)
            }
        }
        UserDefaults.standard.removePersistentDomain(forName: defaultsSuiteName)
        Log.print.notice("[FakeData] Fake store reset")
    }
}
#endif
