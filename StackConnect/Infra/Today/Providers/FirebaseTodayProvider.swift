import Foundation

/// Firebase's cards (plan `today.md` §5), from stored data only:
///
/// | Card | Section | Data |
/// |---|---|---|
/// | Active now (last 30 min) | Numbers | Firebase Analytics widgets' snapshot (`FirebaseAnalyticsWidgets.json`) |
/// | Users, 7 days | Numbers | same (`wau`) |
/// | Crash-free users | Numbers | same |
/// | Remote Config published | Activity | Remote Config project widget cache (`projectwidget.remoteconfig.*`) |
/// | Crash spike by version | Needs attention | same snapshot (`versionStability`, `CrashSpikeDetector`) |
///
/// The snapshot holds the numbers of the projects the app fetched (pinned
/// Home widgets, opened dashboards); projects without numbers add nothing.
@MainActor
struct FirebaseTodayProvider: TodayCardProviding {

    /// Numbers fetched longer ago are too old to show.
    static let metricsMaxAge: TimeInterval = 7 * 24 * 3600
    /// A Remote Config publish older than this leaves Activity.
    static let remoteConfigWindow: TimeInterval = 3 * 24 * 3600
    /// Crash-free users by version read longer ago are too old to flag.
    static let crashSpikeMaxAge: TimeInterval = 2 * 24 * 3600
    /// The most crash spikes one project shows (the most users affected).
    static let crashSpikesPerProject = 2

    enum Priority {
        static let activeNow = 70
        static let users = 60
        static let crashFree = 50
        static let remoteConfig = 20
        /// Above a failed pipeline (85), below a failed TestFlight build (90).
        static let crashSpike = 87
    }

    let storage: PersistentStorable
    /// The Firebase Analytics widgets' snapshot (a file in the App Group).
    var snapshot: @MainActor () -> FirebaseAnalyticsWidgetSnapshot? = { FirebaseAnalyticsWidgetSnapshotStore.load() }
    /// The projects linking Firebase projects to store apps (`nil`: the
    /// storage's `ProjectStore`).
    var projects: (any ProjectStoring)?

    func cards(context: TodayContext) async -> [TodayCard] {
        guard context.accounts.values.contains(where: { $0.providerType == .firebase }),
              let snapshot = snapshot() else { return [] }
        let projects = snapshot.projects.filter { context.accounts[$0.accountId]?.providerType == .firebase }
        // The busiest project first: its numbers win the grid's slots.
        let ranked = projects.sorted { ($0.metrics?.dau ?? -1, $1.displayName) > ($1.metrics?.dau ?? -1, $0.displayName) }
        var cards: [TodayCard] = []
        var links: [String: TodayStoreAppLinks]?
        for (rank, project) in ranked.enumerated() {
            cards += Self.metricCards(project: project, rank: rank, now: context.now)
            var spikes = Self.crashSpikeCards(project: project, now: context.now)
            if !spikes.isEmpty {
                if links == nil { links = await storeAppLinks() }
                spikes = Self.linking(spikes, to: links?[project.id] ?? TodayStoreAppLinks())
            }
            cards += spikes
        }
        let cache = ProjectWidgetCache<RemoteConfigSummary>(storage: storage)
        for project in projects {
            let target = HomeWidgetFirebaseTarget(project)
            guard let summary = await cache.load(key: RemoteConfigWidget.cacheKey(target))?.value,
                  let card = Self.remoteConfigCard(summary: summary, project: project, now: context.now) else { continue }
            cards.append(card)
        }
        return cards
    }

    /// Active now, users (7 days) and crash-free users of one project.
    /// Internal for tests.
    static func metricCards(project: FirebaseAnalyticsWidgetProject, rank: Int, now: Date) -> [TodayCard] {
        guard let metrics = project.metrics, now.timeIntervalSince(metrics.updatedAt) < metricsMaxAge else { return [] }
        let values: [(TodayMetricKind, Double?, Int)] = [
            (.activeNow, metrics.realtimeTotal.map(Double.init), Priority.activeNow),
            (.users, metrics.wau.map(Double.init), Priority.users),
            (.crashFreeUsers, metrics.crashFreeRate, Priority.crashFree)
        ]
        let target = HomeWidgetFirebaseTarget(project)
        return values.compactMap { kind, value, priority in
            guard let value else { return nil }
            return TodayCard(
                id: "today.firebase.\(kind.rawValue).\(project.accountId).\(project.projectId)",
                section: .numbers,
                priority: priority - rank,
                date: metrics.updatedAt,
                source: TodaySource(provider: .firebase, accountId: project.accountId),
                dedupeKey: nil,
                content: .metric(TodayMetric(kind: kind, value: value, scope: project.displayName, sampleCount: nil)),
                destination: .analytics(target)
            )
        }
    }

    /// The Needs attention cards of a project's crash spikes (at most
    /// `crashSpikesPerProject`). Internal for tests.
    static func crashSpikeCards(project: FirebaseAnalyticsWidgetProject, now: Date) -> [TodayCard] {
        guard let stability = project.versionStability, now.timeIntervalSince(stability.fetchedAt) < crashSpikeMaxAge else { return [] }
        let target = HomeWidgetFirebaseTarget(project)
        return CrashSpikeDetector.spikes(in: stability).prefix(crashSpikesPerProject).map { spike in
            let key = "\(project.projectId).\(spike.platform).\(spike.appVersion)"
            return TodayCard(
                id: "today.crashspike.\(project.accountId).\(key)",
                section: .attention,
                priority: Priority.crashSpike,
                date: stability.fetchedAt,
                source: TodaySource(provider: .firebase, accountId: project.accountId),
                dedupeKey: "crashspike.\(key)",
                content: .crashSpike(TodayCrashSpike(projectName: project.displayName, spike: spike, windowStart: stability.windowStart)),
                destination: .analytics(target)
            )
        }
    }

    /// `cards` (crash spikes) with the store apps their reviews come from.
    static func linking(_ cards: [TodayCard], to links: TodayStoreAppLinks) -> [TodayCard] {
        cards.map { card in
            guard case .crashSpike(var item) = card.content else { return card }
            item.linkedAppIds = links.appIds(forPlatform: item.spike.platform)
            return TodayCard(id: card.id, section: card.section, priority: card.priority, date: card.date, source: card.source,
                             dedupeKey: card.dedupeKey, content: .crashSpike(item), destination: card.destination)
        }
    }

    /// The store apps of every Firebase project, by
    /// `FirebaseAnalyticsWidgetProject.id`.
    private func storeAppLinks() async -> [String: TodayStoreAppLinks] {
        let store = projects ?? ProjectStore.store(for: storage)
        let linked = (try? await store.projects()) ?? []
        let apps = (try? await storage.fetchAll(AppModel.self)) ?? []
        var growth: [GrowthProject] = []
        let repository = GrowthRepository(storage: storage)
        // The Firebase apps (bundle IDs, package names) of the accounts
        // with numbers.
        for accountId in Set(snapshot()?.projects.map(\.accountId) ?? []) {
            growth += (try? await repository.projects(accountId: accountId)) ?? []
        }
        return Self.storeAppLinks(projects: linked, growthProjects: growth, appStoreApps: apps)
    }

    /// Which store apps each Firebase project reaches (by
    /// `FirebaseAnalyticsWidgetProject.id`). Pure, internal for tests.
    ///
    /// - A project (Projects) linking the Firebase project, or one of its
    ///   apps, reaches every App Store and Google Play app it links.
    /// - A Firebase app reaches the App Store apps with its bundle ID (iOS)
    ///   and the Google Play app with its package name (Android).
    static func storeAppLinks(projects: [ProjectModel], growthProjects: [GrowthProject], appStoreApps: [AppModel]) -> [String: TodayStoreAppLinks] {
        var result: [String: TodayStoreAppLinks] = [:]
        for project in projects {
            let items = project.links.map(\.item)
            let firebase = Set(items.compactMap { item -> String? in
                switch item {
                case .firebaseProject(let accountId, let projectId), .firebaseApp(let accountId, let projectId, _):
                    return FirebaseAnalyticsWidgetProject.id(accountId: accountId, projectId: projectId)
                default:
                    return nil
                }
            })
            guard !firebase.isEmpty else { continue }
            var links = TodayStoreAppLinks()
            for item in items {
                switch item {
                case .appStoreApp(_, let appId):            links.appStore.insert(appId)
                case .googlePlayApp(_, let packageName):    links.googlePlay.insert(packageName)
                default:                                    break
                }
            }
            for id in firebase {
                result[id, default: TodayStoreAppLinks()].appStore.formUnion(links.appStore)
                result[id, default: TodayStoreAppLinks()].googlePlay.formUnion(links.googlePlay)
            }
        }
        let appIdsByBundle = Dictionary(grouping: appStoreApps, by: { $0.bundleId.lowercased() }).mapValues { Set($0.map(\.id)) }
        for project in growthProjects where project.origin.provider == .firebase {
            let id = FirebaseAnalyticsWidgetProject.id(accountId: project.origin.accountId, projectId: project.origin.externalId)
            for app in project.apps {
                guard let identifier = app.identifier?.lowercased(), !identifier.isEmpty else { continue }
                switch app.platform {
                case .ios:
                    result[id, default: TodayStoreAppLinks()].appStore.formUnion(appIdsByBundle[identifier] ?? [])
                case .android:
                    result[id, default: TodayStoreAppLinks()].googlePlay.insert(identifier)
                case .web, .unknown:
                    break
                }
            }
        }
        return result
    }

    /// The Activity card of a recent publish. Internal for tests.
    static func remoteConfigCard(summary: RemoteConfigSummary, project: FirebaseAnalyticsWidgetProject, now: Date) -> TodayCard? {
        guard let published = summary.updateTime, now.timeIntervalSince(published) < remoteConfigWindow else { return nil }
        return TodayCard(
            id: "today.remoteconfig.\(project.accountId).\(project.projectId).\(summary.versionNumber ?? "-")",
            section: .activity,
            priority: Priority.remoteConfig,
            date: published,
            source: TodaySource(provider: .firebase, accountId: project.accountId),
            dedupeKey: "remoteconfig.\(project.projectId).\(summary.versionNumber ?? "-")",
            content: .remoteConfigPublished(TodayRemoteConfigPublish(
                projectName: project.displayName,
                versionNumber: summary.versionNumber,
                parameterCount: summary.parameterCount
            )),
            destination: .remoteConfig(HomeWidgetFirebaseTarget(project))
        )
    }
}
