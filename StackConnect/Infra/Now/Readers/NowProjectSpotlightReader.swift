import Foundation

/// Project spotlight (plan `now-tab.md` §6.2, D6): one project's current
/// version, CI/CD and reviews. Projects have no dashboard on this branch, so
/// the rows are built from what Now already reads, filtered by the project's
/// items:
///
/// | Row | Data | Opens |
/// |---|---|---|
/// | Current version | Release radar's rows of the project's apps | the project (`stackProject`) |
/// | CI/CD | the code host snapshots of the project's repositories (live runs, the latest run of each workflow of the last 24 hours) | the runs of the repository that failed, else the first one (`codeRuns`) |
/// | Reviews | the synced reviews of the project's apps | the App Store app's ratings and reviews (`ratingsReviews`), All reviews for Google Play only |
///
/// CI/CD shows only with a repository in the project, Reviews only with an app.
struct NowProjectSpotlightReader {

    let storage: PersistentStorable
    var featureFlags: FeatureFlags = .shared

    /// Every project, in the projects list's order; none with the projects
    /// feature off.
    func spotlights(context: TodayContext, releaseRadar: [NowWidgetRow], codeHost: NowCodeHostData,
                    reviews: [DashboardReview], allApps: [AppModel]? = nil) async -> [NowProjectSpotlight] {
        guard featureFlags.isEnabled(.projects) else { return [] }
        let projects = (try? await StackProjectStore(storage: storage).projects()) ?? []
        guard !projects.isEmpty else { return [] }
        let stored: [AppModel]
        if let allApps { stored = allApps } else { stored = (try? await storage.fetchAll(AppModel.self)) ?? [] }
        let apps = stored.filter { context.accounts[$0.accountId] != nil }
        return projects.map {
            Self.spotlight($0, releaseRadar: releaseRadar, apps: apps, snapshots: codeHost.snapshots, reviews: reviews, now: context.now)
        }
    }

    // MARK: - Building (pure, internal for tests)

    static func spotlight(_ project: StackProject, releaseRadar: [NowWidgetRow], apps: [AppModel],
                          snapshots: [CodeHostRepositorySnapshot], reviews: [DashboardReview], now: Date) -> NowProjectSpotlight {
        let items = project.knownItems
        let appKeys = Set(items.compactMap(appKey))
        var rows = [versionRow(project, releaseRadar: releaseRadar, appKeys: appKeys)]
        let repositories = snapshots.filter { snapshot in items.contains(where: snapshot.matches) }
        if let row = pipelinesRow(project, snapshots: repositories, now: now) {
            rows.append(row)
        }
        if !appKeys.isEmpty {
            rows.append(reviewsRow(project, items: items, apps: apps, appKeys: appKeys, reviews: reviews))
        }
        return NowProjectSpotlight(id: project.id, name: project.name, rows: rows)
    }

    /// A store app of the project as `provider.appId` (the same app reached
    /// through two accounts is one app).
    private static func appKey(_ item: StackProjectItem) -> String? {
        switch item {
        case .appStoreApp(_, let appId):         return "\(ProviderType.apple.rawValue).\(appId)"
        case .googlePlayApp(_, let packageName): return "\(ProviderType.googlePlay.rawValue).\(packageName)"
        default:                                 return nil
        }
    }

    private static func versionRow(_ project: StackProject, releaseRadar: [NowWidgetRow], appKeys: Set<String>) -> NowWidgetRow {
        let releases: [NowReleaseRadarItem] = releaseRadar.compactMap { row in
            guard case .release(let item) = row.content,
                  appKeys.contains("\(item.entry.provider.rawValue).\(item.entry.appId)") else { return nil }
            return item
        }
        return NowWidgetRow(id: "project.\(project.id.uuidString).version", date: nil, accountId: nil,
                            content: .projectFact(.version(releases: releases)), destination: .project(id: project.id))
    }

    private static func pipelinesRow(_ project: StackProject, snapshots: [CodeHostRepositorySnapshot], now: Date) -> NowWidgetRow? {
        guard let first = snapshots.first else { return nil }
        var running = 0, failed = 0, passed = 0
        var failing: CodeHostRepositorySnapshot?
        for snapshot in snapshots {
            running += snapshot.runs.filter(\.isLive).count
            for run in snapshot.latestCompletedRuns(now: now) {
                switch run.status {
                case .failed:
                    failed += 1
                    if failing == nil { failing = snapshot }
                case .succeeded:
                    passed += 1
                default:
                    break
                }
            }
        }
        let opened = failing ?? first
        return NowWidgetRow(
            id: "project.\(project.id.uuidString).pipelines",
            date: nil,
            accountId: nil,
            content: .projectFact(.pipelines(running: running, failed: failed, passed: passed, repositories: snapshots.count)),
            destination: .codeRuns(opened.repository, accountId: opened.accountId)
        )
    }

    private static func reviewsRow(_ project: StackProject, items: [StackProjectItem], apps: [AppModel], appKeys: Set<String>,
                                   reviews: [DashboardReview]) -> NowWidgetRow {
        let own = reviews.filter { appKeys.contains("\($0.provider.rawValue).\($0.appId)") }
        let ratings = own.map(\.review.rating).filter { (1...5).contains($0) }
        let average = ratings.isEmpty ? nil : Double(ratings.reduce(0, +)) / Double(ratings.count)
        let unreplied = own.filter { !$0.review.hasResponse }.count
        return NowWidgetRow(
            id: "project.\(project.id.uuidString).reviews",
            date: nil,
            accountId: nil,
            content: .projectFact(.reviews(average: average, count: own.count, unreplied: unreplied)),
            destination: reviewsDestination(items: items, apps: apps)
        )
    }

    /// The first App Store app of the project the app has stored: its
    /// ratings and reviews; All reviews otherwise (Google Play apps only, or
    /// an app not synced yet).
    static func reviewsDestination(items: [StackProjectItem], apps: [AppModel]) -> TodayDestination {
        for item in items {
            guard case .appStoreApp(let accountId, let appId) = item else { continue }
            let app = apps.first { $0.id == appId && $0.accountId == accountId } ?? apps.first { $0.id == appId }
            if let app {
                return .ratingsReviews(appId: app.id, bundleId: app.bundleId, appName: app.name, accountId: app.accountId)
            }
        }
        return .allReviews
    }
}
