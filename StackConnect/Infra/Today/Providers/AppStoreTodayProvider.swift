import Foundation

/// App Store Connect's cards (plan `today.md` §5), from stored data only:
///
/// | Card | Section | Data |
/// |---|---|---|
/// | Version in App Review | Live | synced apps (`AppModel` states) |
/// | Version rejected | Needs attention | same |
/// | Awaiting release / phased release | Live | same + `phased.<versionId>` |
/// | TestFlight build processing / ready / failed | Live → Activity, Attention | TestFlight service snapshot (`servicesnapshot.testflight.*`, `TodayServiceSnapshotRefresher`) |
/// | Downloads, last 7 days | Numbers | Downloads service snapshot (`servicesnapshot.downloads.*.week`) |
///
/// Reviews of both stores come from `StoreReviewsTodayProvider`.
struct AppStoreTodayProvider: TodayCardProviding {

    /// A processed build stays Live this long, then moves to Activity.
    static let readyBuildLiveWindow: TimeInterval = 3600
    /// A build older than this leaves Today.
    static let buildWindow: TimeInterval = 3 * 24 * 3600
    /// A downloads number fetched longer ago is too old to show.
    static let downloadsMaxAge: TimeInterval = 14 * 24 * 3600

    enum Priority {
        static let failedBuild = 90
        static let readyBuild = 45
        static let processingBuild = 40
        static let readyBuildActivity = 10
        static let downloads = 90
    }

    let storage: PersistentStorable

    func cards(context: TodayContext) async -> [TodayCard] {
        let accounts = context.accounts
        guard accounts.values.contains(where: { $0.providerType == .apple }) else { return [] }
        let allApps = (try? await storage.fetchAll(AppModel.self)) ?? []
        let apps = HomeWidgetDataLoader.filterKnownAccounts(allApps.filter { !$0.isArchived }, accountsMap: accounts)
            .filter { accounts[$0.accountId]?.providerType == .apple }
        guard !apps.isEmpty else { return [] }

        let phased = await HomeWidgetDataLoader.loadPhasedReleases(for: apps, storage: storage)
        var cards = TodayReleaseCards.inReviewCards(DashboardEntryBuilder.appStoreInReview(apps, accounts: accounts))
        cards += TodayReleaseCards.awaitingReleaseCards(
            DashboardEntryBuilder.appStoreAwaitingRelease(apps, phasedByVersionId: phased, accounts: accounts)
        )
        cards += await testFlightCards(apps: apps, accounts: accounts, now: context.now)
        if let downloads = await downloadsCard(apps: apps, now: context.now) {
            cards.append(downloads)
        }
        return cards
    }

    // MARK: TestFlight

    private func testFlightCards(apps: [AppModel], accounts: [String: AccountModel], now: Date) async -> [TodayCard] {
        let cache = ServiceSnapshotCache<TestFlightSummary>(storage: storage)
        var cards: [TodayCard] = []
        for app in apps where accounts[app.accountId]?.canView(.testFlight) != false {
            guard let summary = await cache.load(key: ServiceSnapshotKey.testFlight(accountId: app.accountId, appId: app.id))?.value,
                  let build = summary.latestBuild,
                  let card = Self.testFlightCard(build: build, app: app, now: now) else { continue }
            cards.append(card)
        }
        return cards
    }

    /// The card of an app's latest build, or `nil` when it is too old,
    /// expired or in a state Today doesn't show. Internal for tests.
    static func testFlightCard(build: BuildModel, app: AppModel, now: Date) -> TodayCard? {
        guard let uploaded = build.uploadedDate, !build.isExpired else { return nil }
        let age = now.timeIntervalSince(uploaded)
        guard age < buildWindow else { return nil }

        let state: TodayTestFlightBuild.State
        let section: TodaySection
        let priority: Int
        switch build.processingState?.uppercased() {
        case "PROCESSING":
            (state, section, priority) = (.processing, .live, Priority.processingBuild)
        case "VALID":
            let isFresh = age < readyBuildLiveWindow
            (state, section, priority) = (.ready, isFresh ? .live : .activity,
                                          isFresh ? Priority.readyBuild : Priority.readyBuildActivity)
        case "FAILED", "INVALID":
            (state, section, priority) = (.failed, .attention, Priority.failedBuild)
        default:
            return nil
        }
        let content = TodayTestFlightBuild(
            appName: app.name,
            iconUrl: build.iconUrl ?? app.iconUrl,
            platform: DashboardPlatform(raw: build.platform ?? app.platform),
            version: build.marketingVersion,
            buildNumber: build.version,
            state: state
        )
        return TodayCard(
            id: "today.testflight.\(app.accountId).\(app.id).\(build.id)",
            section: section,
            priority: priority,
            date: uploaded,
            source: TodaySource(provider: .apple, accountId: app.accountId),
            dedupeKey: "testflight.\(app.id).\(build.id)",
            content: .testFlightBuild(content),
            destination: .testFlight(appId: app.id, accountId: app.accountId)
        )
    }

    // MARK: Downloads

    /// The latest weekly report of every app, summed ("Last 7 days"). Only
    /// apps whose number was already fetched (`TodayServiceSnapshotRefresher`).
    private func downloadsCard(apps: [AppModel], now: Date) async -> TodayCard? {
        let cache = ServiceSnapshotCache<AppStoreDownloadsResult>(storage: storage)
        var total = 0
        var counted = Set<String>()
        var latest: Date?
        var accountId: String?
        for app in apps where !counted.contains(app.id) {
            guard let cached = await cache.load(key: ServiceSnapshotKey.downloads(accountId: app.accountId, appId: app.id, period: .week)),
                  now.timeIntervalSince(cached.fetchedAt) < Self.downloadsMaxAge,
                  case .units(let units, _) = cached.value else { continue }
            counted.insert(app.id)
            total += units
            if latest.map({ cached.fetchedAt > $0 }) ?? true {
                latest = cached.fetchedAt
                accountId = app.accountId
            }
        }
        guard let latest, let accountId, !counted.isEmpty else { return nil }
        return TodayCard(
            id: "today.metric.downloads",
            section: .numbers,
            priority: Priority.downloads,
            date: latest,
            source: TodaySource(provider: .apple, accountId: accountId),
            dedupeKey: nil,
            content: .metric(TodayMetric(kind: .downloads, value: Double(total), scope: nil, sampleCount: counted.count)),
            // No screen gathers every app's numbers yet (Q14): All apps.
            destination: .allApps
        )
    }
}
