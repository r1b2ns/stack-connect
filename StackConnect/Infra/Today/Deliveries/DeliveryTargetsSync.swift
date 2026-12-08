import Foundation

/// The sync's delivery step (plan `today.md` §7, phase 4), after every
/// account leg, while flag `today` is ON: reads the store builds the
/// delivery correlator needs, kept light.
///
/// **Scope.** Only the apps a watched repository delivers to
/// (`DeliveryLinkResolver`: the store apps of the repository's project, or
/// the apps its name strongly matches when it is in no project), plus the
/// App Store apps whose builds were matched before (`DeliveryMemory`), at
/// most `maxTestFlightApps` App Store apps and `maxAppDistributionApps`
/// Firebase apps per run. No watched repository, no call.
///
/// - TestFlight: the app's latest `DeliveryTestFlightBuilds.limit` builds
///   (one call per app), merged into
///   `delivery.testflight.<accountId>.<appId>` (a build seen processing and
///   now processed gets its `processedAt`). Skipped for an account whose leg
///   just failed.
/// - Google Play: nothing here; the Play leg records when each versionCode
///   first appeared (`GooglePlayVersionCodesSeenCache`).
/// - Firebase App Distribution: the app's latest releases, only when the
///   account can read them without a new consent (a service account, or a
///   Google sign-in that already granted `cloud-platform`); otherwise
///   nothing is asked and its targets are simply not matched.
///
/// Failures are logged and keep the stored builds; they never fail the sync.
@MainActor
protocol DeliveryTargetsSyncing: AnyObject {
    /// - Parameters:
    ///   - failedAccountIds: the accounts whose leg failed in this run.
    ///   - notifies: the run may post local notifications (a background run).
    func run(failedAccountIds: Set<String>, notifies: Bool) async
}

@MainActor
final class DeliveryTargetsSync: DeliveryTargetsSyncing {

    static let maxTestFlightApps = 12
    static let maxAppDistributionApps = 6

    private let storage: PersistentStorable
    private let builds: any DeliveryBuildsFetching
    private let appDistribution: any AppDistributionReleasesFetching
    private let featureFlags: FeatureFlags
    private let projects: (any ProjectStoring)?
    private let now: () -> Date
    /// Records deliveries once the builds are stored (memory, notifications).
    private let recorder: (any DeliveryRecording)?

    init(
        storage: PersistentStorable,
        keychain: KeyStorable = KeychainStorable.shared,
        builds: (any DeliveryBuildsFetching)? = nil,
        appDistribution: (any AppDistributionReleasesFetching)? = nil,
        featureFlags: FeatureFlags = .shared,
        projects: (any ProjectStoring)? = nil,
        recorder: (any DeliveryRecording)? = nil,
        now: @escaping () -> Date = Date.init
    ) {
        self.storage = storage
        self.builds = builds ?? DeliveryBuildsService(keychain: keychain)
        self.appDistribution = appDistribution ?? AppDistributionReleasesService(keychain: keychain)
        self.featureFlags = featureFlags
        self.projects = projects
        self.recorder = recorder
        self.now = now
    }

    func run(failedAccountIds: Set<String>, notifies: Bool) async {
        guard featureFlags.isEnabled(.today) else { return }
        let loader = DeliveryDataLoader(storage: storage, featureFlags: featureFlags, projects: projects)
        let context = await loader.loadContext()
        let scope = Self.scope(context)
        for app in scope.testFlight where !failedAccountIds.contains(app.accountId) {
            guard let account = context.accounts[app.accountId] else { continue }
            await refreshTestFlight(app, account: account)
        }
        for app in scope.appDistribution {
            guard let account = context.accounts[app.accountId] else { continue }
            await refreshAppDistribution(app, account: account)
        }
        await recorder?.record(notifies: notifies)
    }

    // MARK: Scope

    struct Scope: Equatable {
        var testFlight: [DeliveryApp]
        var appDistribution: [DeliveryApp]
    }

    /// The linked apps, then the App Store apps matched before that are no
    /// longer linked (still in the catalog), capped.
    static func scope(_ context: DeliveryDataLoader.Context) -> Scope {
        let linked = context.linkedApps
        var testFlight = linked.filter { $0.store == .testFlight }
        let linkedKeys = Set(testFlight.map(\.key))
        let remembered = context.catalog
            .filter { $0.store == .testFlight }
            .map(\.deliveryApp)
            .filter { !linkedKeys.contains($0.key) && context.memory.matchedApps[$0.key] != nil }
        testFlight += remembered
        return Scope(
            testFlight: Array(testFlight.prefix(maxTestFlightApps)),
            appDistribution: Array(linked.filter { $0.store == .appDistribution }.prefix(maxAppDistributionApps))
        )
    }

    // MARK: Refresh

    /// Reads one app's latest builds and stores them over the previous
    /// ones. Internal: the live refresh polls a processing build with it.
    @discardableResult
    func refreshTestFlight(_ app: DeliveryApp, account: AccountModel) async -> Bool {
        do {
            let fresh = try await builds.recentBuilds(appId: app.appId, account: account)
            return await Self.store(fresh, of: app, storage: storage, now: now())
        } catch {
            Log.print.error("[Today][Delivery] TestFlight builds not read: \(String(describing: type(of: error)), privacy: .public)")
            return false
        }
    }

    /// Stores `fresh` over the app's stored builds; returns whether anything
    /// changed. Nothing is written once the account is gone.
    static func store(_ fresh: [BuildModel], of app: DeliveryApp, storage: PersistentStorable, now: Date) async -> Bool {
        let id = DeliveryTestFlightBuilds.storageId(accountId: app.accountId, appId: app.appId)
        let previous = (try? await storage.fetch(DeliveryTestFlightBuilds.self, id: id)) ?? nil
        let merged = DeliveryTestFlightBuilds.merged(fresh: fresh, previous: previous, accountId: app.accountId, appId: app.appId, now: now)
        guard ((try? await storage.fetch(AccountModel.self, id: app.accountId)) ?? nil) != nil else { return false }
        try? await storage.save(merged, id: id)
        return merged.builds != previous?.builds
    }

    private func refreshAppDistribution(_ app: DeliveryApp, account: AccountModel) async {
        do {
            let releases = try await appDistribution.releases(firebaseAppId: app.appId, account: account)
            let entry = DeliveryAppDistributionReleases(
                accountId: app.accountId, appId: app.appId,
                releases: Array(releases.prefix(DeliveryAppDistributionReleases.limit)), fetchedAt: now()
            )
            guard ((try? await storage.fetch(AccountModel.self, id: app.accountId)) ?? nil) != nil else { return }
            try? await storage.save(entry, id: entry.storageId)
        } catch ProjectWidgetServiceError.needsGoogleAccess {
            Log.print.info("[Today][Delivery] App Distribution skipped: Google Cloud access not granted")
        } catch {
            Log.print.error("[Today][Delivery] App Distribution releases not read: \(String(describing: type(of: error)), privacy: .public)")
        }
    }
}
