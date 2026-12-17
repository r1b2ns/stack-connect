import XCTest
@testable import StackConnect

/// Today's providers (plan `today.md` §5, §12): stored data → cards, and a
/// card leaves when its cause ends. Stored data only: no network seam is
/// injected because none is called.
@MainActor
final class TodayProviderTests: XCTestCase {

    private typealias F = TodayFixtures
    private var storage: MockPersistentStorable!

    private let apple = AccountModel(id: "asc", name: "Northwind", providerType: .apple, createdAt: F.now.addingTimeInterval(-86_400 * 30))
    private let play = AccountModel(id: "play", name: "Northwind Play", providerType: .googlePlay, createdAt: F.now.addingTimeInterval(-86_400 * 20))
    private let firebase = AccountModel(id: "fb", name: "Northwind Firebase", providerType: .firebase, createdAt: F.now.addingTimeInterval(-86_400 * 10))

    override func setUp() async throws {
        storage = MockPersistentStorable()
    }

    private func context(_ accounts: [AccountModel]) -> TodayContext {
        TodayContext(now: F.now, accounts: Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0) }))
    }

    // MARK: - App Store: versions

    func testAVersionInReviewIsLiveAndARejectionNeedsAttention() async throws {
        try await save(app("1", "Trailhead", state: .inReview, minutesAgo: 30))
        try await save(app("2", "Ledger", state: .rejected, minutesAgo: 60))

        let cards = await AppStoreTodayProvider(storage: storage).cards(context: context([apple]))

        let inReview = try XCTUnwrap(cards.first { $0.content.analyticsKind == "version_in_review" })
        XCTAssertEqual(inReview.section, .live)
        XCTAssertEqual(inReview.date, F.now.addingTimeInterval(-30 * 60))
        XCTAssertEqual(inReview.source, TodaySource(provider: .apple, accountId: "asc"))
        let rejected = try XCTUnwrap(cards.first { $0.content.analyticsKind == "version_rejected" })
        XCTAssertEqual(rejected.section, .attention)
        if case .app(.appStore(let target), let accountId, _) = rejected.destination {
            XCTAssertEqual(target.id, "2")
            XCTAssertEqual(accountId, "asc")
        } else {
            XCTFail("A rejection opens its app")
        }
    }

    func testAVersionAwaitingTheDeveloperIsLive() async throws {
        try await save(app("1", "Trailhead", state: .pendingDeveloperRelease, minutesAgo: 5))

        let cards = await AppStoreTodayProvider(storage: storage).cards(context: context([apple]))

        XCTAssertEqual(cards.map(\.content.analyticsKind), ["awaiting_release"])
        XCTAssertEqual(cards.first?.section, .live)
    }

    func testTheVersionCardLeavesOnceTheVersionIsLive() async throws {
        try await save(app("1", "Trailhead", state: .inReview, minutesAgo: 5))
        let provider = AppStoreTodayProvider(storage: storage)
        let before = await provider.cards(context: context([apple]))
        XCTAssertEqual(before.count, 1)

        try await save(app("1", "Trailhead", state: .readyForSale, minutesAgo: 1))
        let after = await provider.cards(context: context([apple]))

        XCTAssertTrue(after.isEmpty, "Ready for sale without a phased release: nothing live")
    }

    func testArchivedAppsAndAppsOfUnknownAccountsAddNothing() async throws {
        var archived = app("1", "Old", state: .inReview, minutesAgo: 5)
        archived.isArchived = true
        try await save(archived)
        try await save(app("2", "Orphan", state: .inReview, minutesAgo: 5, accountId: "gone"))

        let cards = await AppStoreTodayProvider(storage: storage).cards(context: context([apple]))

        XCTAssertTrue(cards.isEmpty)
    }

    func testNoAppStoreAccountMeansNoCard() async throws {
        try await save(app("1", "Trailhead", state: .inReview, minutesAgo: 5))

        let cards = await AppStoreTodayProvider(storage: storage).cards(context: context([firebase]))

        XCTAssertTrue(cards.isEmpty)
    }

    // MARK: - App Store: TestFlight

    func testABuildReadyInTheLastHourIsLiveThenMovesToActivity() async throws {
        let trailhead = app("1", "Trailhead", state: .readyForSale, minutesAgo: 9000)
        try await save(trailhead)
        try await saveTestFlight(build(state: "VALID", minutesAgo: 20), for: trailhead)
        let provider = AppStoreTodayProvider(storage: storage)

        let fresh = await provider.cards(context: context([apple]))
        XCTAssertEqual(fresh.map(\.section), [.live])
        XCTAssertEqual(fresh.first?.content.analyticsKind, "testflight_ready")
        XCTAssertEqual(fresh.first?.destination, .testFlight(appId: "1", accountId: "asc"))

        try await saveTestFlight(build(state: "VALID", minutesAgo: 180), for: trailhead)
        let later = await provider.cards(context: context([apple]))
        XCTAssertEqual(later.map(\.section), [.activity])
    }

    func testABuildProcessingIsLiveAndAFailedOneNeedsAttention() {
        let trailhead = app("1", "Trailhead", state: nil, minutesAgo: 0)

        XCTAssertEqual(AppStoreTodayProvider.testFlightCard(build: build(state: "PROCESSING", minutesAgo: 5), app: trailhead, now: F.now)?.section, .live)
        XCTAssertEqual(AppStoreTodayProvider.testFlightCard(build: build(state: "FAILED", minutesAgo: 5), app: trailhead, now: F.now)?.section, .attention)
        XCTAssertEqual(AppStoreTodayProvider.testFlightCard(build: build(state: "INVALID", minutesAgo: 5), app: trailhead, now: F.now)?.content.analyticsKind, "testflight_failed")
    }

    func testOldOrExpiredBuildsLeaveToday() {
        let trailhead = app("1", "Trailhead", state: nil, minutesAgo: 0)
        var expired = build(state: "VALID", minutesAgo: 5)
        expired.isExpired = true

        XCTAssertNil(AppStoreTodayProvider.testFlightCard(build: build(state: "VALID", minutesAgo: 60 * 24 * 4), app: trailhead, now: F.now))
        XCTAssertNil(AppStoreTodayProvider.testFlightCard(build: expired, app: trailhead, now: F.now))
        XCTAssertNil(AppStoreTodayProvider.testFlightCard(build: BuildModel(id: "x", processingState: "VALID"), app: trailhead, now: F.now), "No upload date")
    }

    func testNoTestFlightCacheMeansNoBuildCard() async throws {
        try await save(app("1", "Trailhead", state: .readyForSale, minutesAgo: 9000))

        let cards = await AppStoreTodayProvider(storage: storage).cards(context: context([apple]))

        XCTAssertTrue(cards.isEmpty)
    }

    // MARK: - App Store: downloads

    func testDownloadsSumTheLatestWeeklyReports() async throws {
        let trailhead = app("1", "Trailhead", state: .readyForSale, minutesAgo: 9000)
        let ledger = app("2", "Ledger", state: .readyForSale, minutesAgo: 9000)
        try await save(trailhead)
        try await save(ledger)
        let cache = ServiceSnapshotCache<AppStoreDownloadsResult>(storage: storage)
        await cache.save(.units(120, processingDate: nil), key: ServiceSnapshotKey.downloads(accountId: trailhead.accountId, appId: trailhead.id, period: .week), accountId: "asc", at: F.now.addingTimeInterval(-3600))
        await cache.save(.units(30, processingDate: nil), key: ServiceSnapshotKey.downloads(accountId: ledger.accountId, appId: ledger.id, period: .week), accountId: "asc", at: F.now.addingTimeInterval(-7200))
        await cache.save(.units(9999, processingDate: nil), key: ServiceSnapshotKey.downloads(accountId: ledger.accountId, appId: ledger.id, period: .month), accountId: "asc", at: F.now)

        let cards = await AppStoreTodayProvider(storage: storage).cards(context: context([apple]))

        let metric = try XCTUnwrap(cards.first { $0.section == .numbers })
        guard case .metric(let value) = metric.content else { return XCTFail("A metric") }
        XCTAssertEqual(value.kind, .downloads)
        XCTAssertEqual(value.value, 150, "Weekly reports only")
        XCTAssertEqual(value.sampleCount, 2)
        XCTAssertEqual(metric.destination, .allApps, "No per-app numbers screen yet (Q14)")
    }

    func testDownloadsWithoutAReportAddNoTile() async throws {
        let trailhead = app("1", "Trailhead", state: .readyForSale, minutesAgo: 9000)
        try await save(trailhead)
        await ServiceSnapshotCache<AppStoreDownloadsResult>(storage: storage)
            .save(.reportsNotEnabled, key: ServiceSnapshotKey.downloads(accountId: trailhead.accountId, appId: trailhead.id, period: .week), accountId: "asc", at: F.now)

        let cards = await AppStoreTodayProvider(storage: storage).cards(context: context([apple]))

        XCTAssertTrue(cards.isEmpty)
    }

    // MARK: - Google Play

    func testAStagedRolloutIsLiveAndLeavesWhenItReachesTheWholeAudience() async throws {
        try await savePlayApp()
        try await savePlay(summaries: [summary("production", "4.2.0 (420)", .published, "420")],
                           tracks: [GooglePlayTrackModel(track: "production", releases: [release("4.2.0 (420)", .inProgress, "420", fraction: 0.2)])])
        let provider = GooglePlayTodayProvider(storage: storage)

        let rolling = await provider.cards(context: context([play]))
        XCTAssertEqual(rolling.map(\.content.analyticsKind), ["rollout"])
        XCTAssertEqual(rolling.first?.section, .live)
        XCTAssertEqual(rolling.first?.source.provider, .googlePlay)

        try await savePlay(summaries: [summary("production", "4.2.0 (420)", .published, "420")],
                           tracks: [GooglePlayTrackModel(track: "production", releases: [release("4.2.0 (420)", .completed, "420", fraction: nil)])])
        let done = await provider.cards(context: context([play]))
        XCTAssertTrue(done.isEmpty, "100 %: the card is gone")
    }

    func testAPlayReleaseInReviewIsLiveAndANotApprovedOneNeedsAttention() async throws {
        try await savePlayApp()
        try await savePlay(summaries: [
            summary("beta", "2.0 (20)", .inReview, "20"),
            summary("production", "1.9 (19)", .notApproved, "19")
        ], tracks: nil)

        let cards = await GooglePlayTodayProvider(storage: storage).cards(context: context([play]))

        XCTAssertEqual(Set(cards.map(\.section)), [.live, .attention])
        XCTAssertEqual(cards.first { $0.section == .attention }?.content.analyticsKind, "version_rejected")
    }

    // MARK: - Card ids (plan now-tab.md §3.2)

    func testAnAppStoreVersionGetsANewIdWhenItsStateChangesAndKeepsItOtherwise() async throws {
        let provider = AppStoreTodayProvider(storage: storage)
        try await save(app("1", "Trailhead", state: .inReview, minutesAgo: 30))
        let inReviewCards = await provider.cards(context: context([apple]))
        let inReview = try XCTUnwrap(inReviewCards.first)
        XCTAssertTrue(inReview.id.hasSuffix(".inReview"), inReview.id)

        try await save(app("1", "Trailhead", state: .inReview, minutesAgo: 10))
        let stillInReviewCards = await provider.cards(context: context([apple]))
        let stillInReview = try XCTUnwrap(stillInReviewCards.first)
        XCTAssertEqual(stillInReview.id, inReview.id, "Same state: same id")

        try await save(app("1", "Trailhead", state: .rejected, minutesAgo: 5))
        let rejectedCards = await provider.cards(context: context([apple]))
        let rejected = try XCTUnwrap(rejectedCards.first)
        XCTAssertTrue(rejected.id.hasSuffix(".rejected"), rejected.id)
        XCTAssertNotEqual(rejected.id, inReview.id, "In review → rejected: a new occurrence")
        XCTAssertEqual(rejected.dedupeKey, inReview.dedupeKey, "Dedupe still names the release")
    }

    func testAGooglePlayRolloutGetsANewIdWhenItsPercentageChanges() async throws {
        try await savePlayApp()
        let provider = GooglePlayTodayProvider(storage: storage)
        func rollout(_ fraction: Double) async throws -> TodayCard {
            try await savePlay(summaries: [summary("production", "4.2.0 (420)", .published, "420")],
                               tracks: [GooglePlayTrackModel(track: "production", releases: [release("4.2.0 (420)", .inProgress, "420", fraction: fraction)])])
            let cards = await provider.cards(context: context([play]))
            return try XCTUnwrap(cards.first)
        }

        let twenty = try await rollout(0.2)
        XCTAssertTrue(twenty.id.hasSuffix(".rollout.20"), twenty.id)
        let twentyAgain = try await rollout(0.2)
        XCTAssertEqual(twentyAgain.id, twenty.id, "Same percentage: same id")
        let fifty = try await rollout(0.5)
        XCTAssertTrue(fifty.id.hasSuffix(".rollout.50"), fifty.id)
        XCTAssertNotEqual(fifty.id, twenty.id, "20 % → 50 %: a new occurrence")
    }

    // MARK: - Reviews

    func testRecentUnrepliedReviewsAreNewAndLowOnesNeedAttention() async throws {
        try await save(app("1", "Trailhead", state: .readyForSale, minutesAgo: 9000))
        try await save(review("good", rating: 5, hoursAgo: 2))
        try await save(review("bad", rating: 1, hoursAgo: 3))
        try await save(review("old", rating: 4, hoursAgo: 24 * 10))

        let cards = await StoreReviewsTodayProvider(storage: storage).cards(context: context([apple]))

        let reviewIds = cards.filter { $0.section == .reviews }.map(\.id).sorted()
        XCTAssertEqual(reviewIds, ["today.review.apple.1.bad", "today.review.apple.1.good"])
        XCTAssertEqual(cards.filter { $0.section == .attention }.map(\.id), ["today.review.low.apple.1.bad"])
        let bad = cards.filter { $0.id.hasSuffix(".bad") }
        XCTAssertEqual(Set(bad.compactMap(\.dedupeKey)).count, 1, "Same dedupe key: the feed shows it once, in Needs attention")
    }

    func testAReplyRemovesTheReviewCards() async throws {
        try await save(app("1", "Trailhead", state: .readyForSale, minutesAgo: 9000))
        var bad = review("bad", rating: 1, hoursAgo: 3)
        bad.responseBody = "Thanks, fixed in 2.1"
        try await save(bad)

        let cards = await StoreReviewsTodayProvider(storage: storage).cards(context: context([apple]))

        XCTAssertTrue(cards.filter { $0.section != .numbers }.isEmpty)
    }

    func testTheAverageRatingTileCoversTheSyncedReviews() async throws {
        try await save(app("1", "Trailhead", state: .readyForSale, minutesAgo: 9000))
        try await save(review("a", rating: 5, hoursAgo: 300))
        try await save(review("b", rating: 3, hoursAgo: 400))

        let cards = await StoreReviewsTodayProvider(storage: storage).cards(context: context([apple]))

        let tile = try XCTUnwrap(cards.first { $0.section == .numbers })
        guard case .metric(let metric) = tile.content else { return XCTFail("A metric") }
        XCTAssertEqual(metric.kind, .averageRating)
        XCTAssertEqual(metric.value, 4, accuracy: 0.001)
        XCTAssertEqual(metric.sampleCount, 2)
        XCTAssertEqual(tile.destination, .allReviews)
    }

    func testReviewsOfUnknownAppsAddNothing() async throws {
        try await save(review("x", rating: 1, hoursAgo: 1, appId: "unknown"))

        let cards = await StoreReviewsTodayProvider(storage: storage).cards(context: context([apple]))

        XCTAssertTrue(cards.isEmpty)
    }

    // MARK: - Firebase

    func testFirebaseNumbersComeFromTheStoredSnapshot() async {
        let project = firebaseProject(realtime: 42, wau: 1200, crashFree: 0.995, updatedMinutesAgo: 10)
        let stored = Self.snapshot([project])
        let provider = FirebaseTodayProvider(storage: storage, snapshot: { stored })

        let cards = await provider.cards(context: context([firebase]))

        let kinds = cards.compactMap { card -> TodayMetricKind? in
            if case .metric(let metric) = card.content { return metric.kind }
            return nil
        }
        XCTAssertEqual(kinds, [.activeNow, .users, .crashFreeUsers])
        XCTAssertTrue(cards.allSatisfy { $0.section == .numbers })
        let target = HomeWidgetFirebaseTarget(project)
        XCTAssertEqual(cards.map(\.destination), [.analytics(target), .growthMetrics(target), .analytics(target)],
                       "Active now and crash-free open the dashboard, users Growth metrics (now-tab.md §4.2)")
    }

    func testAProjectWithoutNumbersOrWithOldNumbersAddsNoTile() {
        XCTAssertTrue(FirebaseTodayProvider.metricCards(project: firebaseProject(), rank: 0, now: F.now).isEmpty)
        let stale = firebaseProject(realtime: 1, wau: 1, crashFree: 1, updatedMinutesAgo: 60 * 24 * 8)
        XCTAssertTrue(FirebaseTodayProvider.metricCards(project: stale, rank: 0, now: F.now).isEmpty)
    }

    func testProjectsOfUnknownAccountsAddNothing() async {
        var project = firebaseProject(realtime: 1, wau: 1, crashFree: 1, updatedMinutesAgo: 1)
        project.accountId = "gone"
        let stored = Self.snapshot([project])
        let provider = FirebaseTodayProvider(storage: storage, snapshot: { stored })

        let cards = await provider.cards(context: context([firebase]))

        XCTAssertTrue(cards.isEmpty)
    }

    func testARecentRemoteConfigPublishIsActivityAndLeavesAfterThreeDays() async {
        let project = firebaseProject()
        let target = HomeWidgetFirebaseTarget(project)
        let cache = ServiceSnapshotCache<RemoteConfigSummary>(storage: storage)
        let stored = Self.snapshot([project])
        let provider = FirebaseTodayProvider(storage: storage, snapshot: { stored })

        await cache.save(remoteConfig(publishedMinutesAgo: 90), key: ServiceSnapshotKey.remoteConfig(accountId: target.accountId, projectId: target.projectId), accountId: "fb")
        let recent = await provider.cards(context: context([firebase]))
        XCTAssertEqual(recent.map(\.section), [.activity])
        XCTAssertEqual(recent.first?.content.analyticsKind, "remote_config_published")
        XCTAssertEqual(recent.first?.destination, .remoteConfig(target))

        await cache.save(remoteConfig(publishedMinutesAgo: 60 * 24 * 4), key: ServiceSnapshotKey.remoteConfig(accountId: target.accountId, projectId: target.projectId), accountId: "fb")
        let old = await provider.cards(context: context([firebase]))
        XCTAssertTrue(old.isEmpty)
    }

    // MARK: - Every provider

    func testEveryProviderReadsStoredDataOnlyAndAddsNothingWithoutAccounts() async throws {
        try await save(app("1", "Trailhead", state: .inReview, minutesAgo: 5))
        let cards = await TodayProviders.cards(from: TodayProviders.live(storage: storage), context: context([]))

        XCTAssertTrue(cards.isEmpty)
    }

    // MARK: - Every element navigates (now-tab.md §4.2)

    /// Walks the cards of every store and Firebase source (releases of both
    /// stores, TestFlight builds, reviews, every metric) and fails on one
    /// that opens nothing.
    func testNoCardOfTheStoresOrFirebaseOpensNothing() async throws {
        let trailhead = app("1", "Trailhead", state: .readyForSale, minutesAgo: 9000)
        try await save(trailhead)
        try await save(app("2", "Ledger", state: .inReview, minutesAgo: 30))
        try await save(app("3", "Compass", state: .rejected, minutesAgo: 60))
        try await save(app("4", "Atlas", state: .pendingDeveloperRelease, minutesAgo: 90))
        try await saveTestFlight(build(state: "FAILED", minutesAgo: 20), for: trailhead)
        try await save(review("good", rating: 5, hoursAgo: 2))
        try await save(review("bad", rating: 1, hoursAgo: 3))
        await ServiceSnapshotCache<AppStoreDownloadsResult>(storage: storage)
            .save(.units(10, processingDate: nil), key: ServiceSnapshotKey.downloads(accountId: "asc", appId: "1", period: .week), accountId: "asc", at: F.now)
        try await savePlayApp()
        try await savePlay(summaries: [summary("beta", "2.0 (20)", .inReview, "20"), summary("alpha", "1.9 (19)", .notApproved, "19"),
                                       summary("production", "4.2.0 (420)", .published, "420")],
                           tracks: [GooglePlayTrackModel(track: "production", releases: [release("4.2.0 (420)", .inProgress, "420", fraction: 0.2)])])
        let stored = Self.snapshot([firebaseProject(realtime: 42, wau: 1200, crashFree: 0.995, updatedMinutesAgo: 10)])
        let accounts = context([apple, play, firebase])

        var cards = await AppStoreTodayProvider(storage: storage).cards(context: accounts)
        cards += await GooglePlayTodayProvider(storage: storage).cards(context: accounts)
        cards += await StoreReviewsTodayProvider(storage: storage).cards(context: accounts)
        cards += await FirebaseTodayProvider(storage: storage, snapshot: { stored }).cards(context: accounts)

        let kinds = Set(cards.map(\.content.analyticsKind))
        for kind in ["version_in_review", "version_rejected", "awaiting_release", "rollout", "testflight_failed",
                     "review", "low_rating_review", "metric_downloads", "metric_average_rating",
                     "metric_active_now", "metric_users", "metric_crash_free_users"] {
            XCTAssertTrue(kinds.contains(kind), "The walk covers \(kind)")
        }
        for card in cards {
            XCTAssertNotEqual(card.destination, .none, "\(card.content.analyticsKind) (\(card.section)) opens nothing")
        }
    }

    // MARK: - Fixtures

    private func app(_ id: String, _ name: String, state: AppStoreState?, minutesAgo: Double, accountId: String = "asc") -> AppModel {
        AppModel(id: id, name: name, bundleId: "com.northwind.\(id)", platform: "IOS", accountId: accountId,
                 appStoreState: state, versionString: "2.0", lastModifiedDate: F.now.addingTimeInterval(-minutesAgo * 60))
    }

    private func save(_ app: AppModel) async throws {
        try await storage.save(app, id: app.id)
    }

    private func build(state: String, minutesAgo: Double) -> BuildModel {
        BuildModel(id: "b1", version: "412", marketingVersion: "2.5.0", processingState: state,
                   uploadedDate: F.now.addingTimeInterval(-minutesAgo * 60))
    }

    private func saveTestFlight(_ build: BuildModel, for app: AppModel) async throws {
        let summary = TestFlightSummary(latestBuild: build, groupCount: 1, externalGroupCount: 0, testerCount: 3)
        await ServiceSnapshotCache<TestFlightSummary>(storage: storage).save(summary, key: ServiceSnapshotKey.testFlight(accountId: app.accountId, appId: app.id), accountId: app.accountId, at: F.now)
    }

    private func review(_ id: String, rating: Int, hoursAgo: Double, appId: String = "1") -> CustomerReviewModel {
        var review = CustomerReviewModel(id: id, rating: rating, body: "Body", createdDate: F.now.addingTimeInterval(-hoursAgo * 3600))
        review.appId = appId
        return review
    }

    private func save(_ review: CustomerReviewModel) async throws {
        try await storage.save(review, id: CustomerReviewModel.storageId(appId: review.appId ?? "-", reviewId: review.id))
    }

    private let packageName = "com.northwind.trailhead"

    private func savePlayApp() async throws {
        try await storage.save([GooglePlayAppItem(id: packageName, packageName: packageName, title: "Trailhead", isManuallyAdded: false)],
                               id: GooglePlayAppItem.cacheKey(accountId: play.id))
    }

    private func savePlay(summaries: [GooglePlayReleaseSummaryModel], tracks: [GooglePlayTrackModel]?) async throws {
        let entry = GooglePlayReleaseSummariesCache(accountId: play.id, packageName: packageName, summaries: summaries, fetchedAt: F.now)
        try await storage.save(entry, id: entry.cacheKey)
        if let tracks {
            let cache = GooglePlayTracksCache(accountId: play.id, packageName: packageName, tracks: tracks, fetchedAt: F.now)
            try await storage.save(cache, id: cache.cacheKey)
        }
    }

    private func summary(_ track: String, _ name: String, _ state: GooglePlayReleaseLifecycleState, _ code: String) -> GooglePlayReleaseSummaryModel {
        GooglePlayReleaseSummaryModel(track: track, name: name, lifecycleState: state, versionCodes: [code])
    }

    private func release(_ name: String, _ status: GooglePlayReleaseStatus, _ code: String, fraction: Double?) -> GooglePlayReleaseModel {
        GooglePlayReleaseModel(name: name, status: status, versionCodes: [code], userFraction: fraction, releaseNotes: [], inAppUpdatePriority: nil)
    }

    private func firebaseProject(realtime: Int? = nil, wau: Int? = nil, crashFree: Double? = nil, updatedMinutesAgo: Double? = nil) -> FirebaseAnalyticsWidgetProject {
        let metrics = updatedMinutesAgo.map {
            FirebaseAnalyticsWidgetMetrics(updatedAt: F.now.addingTimeInterval(-$0 * 60), realtimeTotal: realtime, realtimePerMinute: [],
                                           dau: 100, wau: wau, mau: nil, dauSeries: [], crashFreeRate: crashFree)
        }
        return FirebaseAnalyticsWidgetProject(accountId: "fb", projectId: "trailhead-1", displayName: "Trailhead", metrics: metrics)
    }

    private static func snapshot(_ projects: [FirebaseAnalyticsWidgetProject]) -> FirebaseAnalyticsWidgetSnapshot {
        FirebaseAnalyticsWidgetSnapshot(generatedAt: F.now, firebaseAccountCount: 1, projects: projects)
    }

    private func remoteConfig(publishedMinutesAgo: Double) -> RemoteConfigSummary {
        RemoteConfigSummary(versionNumber: "12", updateTime: F.now.addingTimeInterval(-publishedMinutesAgo * 60),
                            updatedBy: nil, parameterCount: 8, conditionCount: 1)
    }
}
