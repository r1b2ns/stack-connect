import Foundation

/// Firebase's cards (plan `today.md` §5), from stored data only:
///
/// | Card | Section | Data |
/// |---|---|---|
/// | Active now (last 30 min) | Numbers | Firebase Analytics widgets' snapshot (`FirebaseAnalyticsWidgets.json`) |
/// | Users, 7 days | Numbers | same (`wau`) |
/// | Crash-free users | Numbers | same |
/// | Remote Config published | Activity | Remote Config project widget cache (`projectwidget.remoteconfig.*`) |
///
/// The snapshot holds the numbers of the projects the app fetched (pinned
/// Home widgets, opened dashboards); projects without numbers add nothing.
@MainActor
struct FirebaseTodayProvider: TodayCardProviding {

    /// Numbers fetched longer ago are too old to show.
    static let metricsMaxAge: TimeInterval = 7 * 24 * 3600
    /// A Remote Config publish older than this leaves Activity.
    static let remoteConfigWindow: TimeInterval = 3 * 24 * 3600

    enum Priority {
        static let activeNow = 70
        static let users = 60
        static let crashFree = 50
        static let remoteConfig = 20
    }

    let storage: PersistentStorable
    /// The Firebase Analytics widgets' snapshot (a file in the App Group).
    var snapshot: @MainActor () -> FirebaseAnalyticsWidgetSnapshot? = { FirebaseAnalyticsWidgetSnapshotStore.load() }

    func cards(context: TodayContext) async -> [TodayCard] {
        guard context.accounts.values.contains(where: { $0.providerType == .firebase }),
              let snapshot = snapshot() else { return [] }
        let projects = snapshot.projects.filter { context.accounts[$0.accountId]?.providerType == .firebase }
        // The busiest project first: its numbers win the grid's slots.
        let ranked = projects.sorted { ($0.metrics?.dau ?? -1, $1.displayName) > ($1.metrics?.dau ?? -1, $0.displayName) }
        var cards: [TodayCard] = []
        for (rank, project) in ranked.enumerated() {
            cards += Self.metricCards(project: project, rank: rank, now: context.now)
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
