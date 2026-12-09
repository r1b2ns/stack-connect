import XCTest
import StackCore
import APIProviderFirebase
@testable import StackConnect

/// The project-only widgets (plan `projects.md` §5, phase 4): each one's data
/// mapping and scope filtering, the network-fed ones with their cache, the
/// kinds' rules (project-only, sizes, feeding) and the cascade of their
/// caches.
@MainActor
final class ProjectWidgetsTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var refresher: MockFirebaseAnalyticsWidgetRefresher!

    private let apple = AccountModel(id: "asc", name: "ASC", providerType: .apple)
    private let play = AccountModel(id: "play", name: "Play", providerType: .googlePlay)
    private let firebase = AccountModel(id: "fb", name: "Northwind", providerType: .firebase)

    private let linkedIOS = LinkedItemRef.appStoreApp(accountId: "asc", appId: "1")
    private let linkedPlay = LinkedItemRef.googlePlayApp(accountId: "play", packageName: "com.linked")
    private let linkedFirebase = LinkedItemRef.firebaseProject(accountId: "fb", projectId: "linked-prod")

    private lazy var scope = WidgetScope.project(ProjectScope(projectId: UUID(), items: [linkedIOS, linkedPlay, linkedFirebase]))

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        refresher = MockFirebaseAnalyticsWidgetRefresher()
        for account in [apple, play, firebase] {
            try await storage.save(account, id: account.id)
        }

        // App Store: app 1 (linked: iOS on sale, macOS in review) and app 2
        // (not linked, a newer version).
        var linked = AppModel(id: "1", name: "Linked iOS", bundleId: "com.linked", platform: "IOS", accountId: apple.id,
                              appStoreState: .readyForSale, versionString: "2.6.0")
        linked.platformVersions = [
            AppPlatformVersion(platform: "IOS", appStoreState: .readyForSale, versionString: "2.6.0", id: "v-ios"),
            AppPlatformVersion(platform: "MAC_OS", appStoreState: .inReview, versionString: "2.5", id: "v-mac")
        ]
        try await storage.save(linked, id: "asc.1")
        let other = AppModel(id: "2", name: "Other iOS", bundleId: "com.other", platform: "IOS", accountId: apple.id,
                             appStoreState: .readyForSale, versionString: "9.9")
        try await storage.save(other, id: "asc.2")

        // Google Play: com.linked (production 2.6 rolling out, beta 2.7) and
        // com.other (not linked).
        let items = ["com.linked", "com.other"].map {
            GooglePlayAppItem(id: $0, packageName: $0, title: $0 == "com.linked" ? "Linked Android" : "Other Android", isManuallyAdded: false)
        }
        try await storage.save(items, id: GooglePlayAppItem.cacheKey(accountId: play.id))
        for item in items {
            let summaries = GooglePlayReleaseSummariesCache(accountId: play.id, packageName: item.packageName, summaries: [
                GooglePlayReleaseSummaryModel(track: "beta", name: "2.7 (270)", lifecycleState: .inReview, versionCodes: ["270"]),
                GooglePlayReleaseSummaryModel(track: "production", name: "2.6 (260)", lifecycleState: .published, versionCodes: ["260"])
            ], fetchedAt: Date())
            try await storage.save(summaries, id: summaries.cacheKey)
        }
        let tracks = GooglePlayTracksCache(accountId: play.id, packageName: "com.linked", tracks: [
            GooglePlayTrackModel(track: "production", releases: [
                GooglePlayReleaseModel(name: "2.6 (260)", status: .inProgress, versionCodes: ["260"], userFraction: 0.3, releaseNotes: [])
            ])
        ])
        try await storage.save(tracks, id: tracks.cacheKey)

        // Reviews: linked iOS 5 (replied) and 3; linked Android 4; others 1.
        let reviews: [(String, String, Int, Bool)] = [
            ("1", "a", 5, true), ("1", "b", 3, false), ("com.linked", "c", 4, false), ("2", "d", 1, false), ("com.other", "e", 1, false)
        ]
        for (appId, id, rating, replied) in reviews {
            var review = CustomerReviewModel(id: id, rating: rating, createdDate: Date())
            review.appId = appId
            if replied { review.responseBody = "Thanks!" }
            try await storage.save(review, id: CustomerReviewModel.storageId(appId: appId, reviewId: id))
        }
    }

    override func tearDown() async throws {
        storage = nil
        refresher = nil
        try await super.tearDown()
    }

    // MARK: - Kinds

    func testTheNewKindsAreProjectOnly() {
        let new: [HomeWidgetKind] = [.currentRelease, .ratingAllStores, .crashesByRelease, .downloads, .playTracks, .remoteConfig, .testFlight, .projectApps]
        XCTAssertTrue(new.allSatisfy(\.isProjectOnly))
        XCTAssertFalse(new.contains { WidgetScope.everything.canFeed($0) }, "Never on the global Home")
        XCTAssertTrue(new.allSatisfy { !$0.requiresFirebaseProject })
        XCTAssertEqual(HomeWidgetKind.projectApps.supportedSizes, [.expanded])
        XCTAssertEqual(HomeWidgetKind.currentRelease.supportedSizes, [.compact, .expanded])
        XCTAssertTrue(HomeWidgetKind.crashesByRelease.readsFirebaseSnapshot)
        XCTAssertFalse(HomeWidgetKind.remoteConfig.readsFirebaseSnapshot)
    }

    func testEachNewKindDeclaresWhatFeedsIt() {
        XCTAssertEqual(HomeWidgetKind.currentRelease.feedingServices, [.appStore, .googlePlay])
        XCTAssertEqual(HomeWidgetKind.ratingAllStores.feedingServices, [.appStore, .googlePlay])
        XCTAssertEqual(HomeWidgetKind.projectApps.feedingServices, [.appStore, .googlePlay])
        XCTAssertEqual(HomeWidgetKind.downloads.feedingServices, [.appStore])
        XCTAssertEqual(HomeWidgetKind.testFlight.feedingServices, [.appStore])
        XCTAssertEqual(HomeWidgetKind.playTracks.feedingServices, [.googlePlay])
        XCTAssertEqual(HomeWidgetKind.remoteConfig.feedingServices, [.firebase])
        XCTAssertEqual(HomeWidgetKind.crashesByRelease.feedingServices, [.firebase, .appStore, .googlePlay])
    }

    func testCrashesByReleaseNeedsFirebaseAndAStore() {
        func canFeed(_ items: Set<LinkedItemRef>) -> Bool {
            WidgetScope.project(ProjectScope(projectId: UUID(), items: items)).canFeed(.crashesByRelease)
        }
        XCTAssertFalse(canFeed([linkedFirebase]), "Firebase alone: no releases to mark")
        XCTAssertFalse(canFeed([linkedIOS, linkedPlay]), "Stores alone: no crash data")
        XCTAssertTrue(canFeed([linkedFirebase, linkedIOS]))
        XCTAssertTrue(canFeed([.firebaseApp(accountId: "fb", projectId: "p", appId: "a"), linkedPlay]))
    }

    // MARK: - Current Release

    func testCurrentReleaseCombinesTheProjectsStores() async {
        let widget = CurrentReleaseWidget(configuration: .init(kind: .currentRelease), storage: storage, scope: scope)

        await widget.load()

        let summary = widget.summary
        XCTAssertEqual(summary.latestVersion, "2.6.0", "9.9 belongs to an app outside the project")
        XCTAssertEqual(summary.rows.map(\.appName), ["Linked iOS", "Linked iOS", "Linked Android"])
        XCTAssertEqual(summary.rows.map(\.platform), [.iOS, .macOS, .android])
        XCTAssertEqual(summary.rowsOnLatest.map(\.platform), [.iOS, .android], "\"2.6\" on Play is the same version as \"2.6.0\"")
        XCTAssertEqual(summary.rowsBehind.first?.statusText, AppStoreState.inReview.displayName)
        let android = summary.rows[2]
        XCTAssertEqual(android.rollout, 0.3, "The rollout of the tracks cache")
        XCTAssertEqual(android.statusColor, .blue)
        XCTAssertTrue(android.isLive)
        XCTAssertEqual(android.version, "2.6")
    }

    func testCurrentReleaseWithoutAStoreAppIsEmpty() async {
        let firebaseOnly = WidgetScope.project(ProjectScope(projectId: UUID(), items: [linkedFirebase]))
        let widget = CurrentReleaseWidget(configuration: .init(kind: .currentRelease), storage: storage, scope: firebaseOnly)

        await widget.load()

        XCTAssertEqual(widget.summary, .empty)
    }

    // MARK: - Project Apps

    func testProjectAppsListsEachLinkedStoreApp() async {
        let widget = ProjectAppsWidget(configuration: .init(kind: .projectApps), storage: storage, scope: scope)

        await widget.load()

        XCTAssertEqual(widget.rows.map(\.appName), ["Linked iOS", "Linked Android"])
        XCTAssertEqual(widget.rows.first?.platforms, [.iOS, .macOS])
        XCTAssertEqual(widget.rows.first?.version, "2.6.0")
        XCTAssertEqual(widget.rows.last?.platforms, [.android])
        XCTAssertEqual(widget.rows.last?.version, "2.6")
        XCTAssertEqual(widget.rows.last?.statusText, ProjectReleaseStatusBuilder.rolloutText(0.3, halted: false))
    }

    // MARK: - Play Tracks

    func testPlayTracksListsTheTracksOfTheProjectsPlayApps() async {
        let widget = PlayTracksWidget(configuration: .init(kind: .playTracks), storage: storage, scope: scope)

        await widget.load()

        XCTAssertEqual(widget.apps.map(\.appName), ["Linked Android"])
        let rows = widget.apps.first?.rows ?? []
        XCTAssertEqual(rows.map(\.track), ["production", "beta"], "Production first")
        XCTAssertEqual(rows.map(\.version), ["2.6", "2.7"])
        XCTAssertEqual(rows.first?.rollout, 0.3)
        XCTAssertNil(rows.last?.rollout)
        XCTAssertEqual(rows.last?.statusText, GooglePlayReleaseLifecycleState.inReview.displayName)
        XCTAssertTrue(widget.apps.first?.hasRollout ?? false)
    }

    // MARK: - Ratings

    func testRatingsAggregateTheProjectsReviewsAcrossStores() async {
        let widget = RatingAllStoresWidget(configuration: .init(kind: .ratingAllStores), storage: storage, scope: scope)

        await widget.load()

        let summary = widget.summary
        XCTAssertEqual(summary.overall.reviewCount, 3, "Reviews of apps outside the project are left out")
        XCTAssertEqual(summary.overall.average, 4)
        XCTAssertEqual(summary.overall.unanswered, 2)
        XCTAssertEqual(summary.appStore, RatingAggregate(reviewCount: 2, average: 4, unanswered: 1))
        XCTAssertEqual(summary.googlePlay, RatingAggregate(reviewCount: 1, average: 4, unanswered: 1))
        XCTAssertEqual(summary.apps.map(\.appName), ["Linked Android", "Linked iOS"], "Ties on unanswered sort by name")
    }

    func testRatingsWithoutReviewsAreEmpty() async {
        let iosOnly = WidgetScope.project(ProjectScope(projectId: UUID(), items: [.appStoreApp(accountId: "asc", appId: "missing")]))
        let widget = RatingAllStoresWidget(configuration: .init(kind: .ratingAllStores), storage: storage, scope: iosOnly)

        await widget.load()

        XCTAssertEqual(widget.summary, .empty)
    }

    // MARK: - Crashes by Release

    func testCrashesByReleaseShowsTheRateAndMarksTheLiveReleases() async throws {
        let metrics = FirebaseAnalyticsWidgetMetrics(updatedAt: Date(), realtimeTotal: nil, realtimePerMinute: [], dau: nil, wau: nil,
                                                     mau: nil, dauSeries: [], crashFreeRate: 0.993)
        refresher.snapshot = FirebaseAnalyticsWidgetSnapshot(generatedAt: Date(), firebaseAccountCount: 1, projects: [
            FirebaseAnalyticsWidgetProject(accountId: "fb", projectId: "linked-prod", displayName: "Linked Prod", metrics: metrics),
            FirebaseAnalyticsWidgetProject(accountId: "fb", projectId: "other", displayName: "Other", metrics: metrics)
        ])
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        try await storage.save(PhasedReleaseModel(id: "p", state: .active, startDate: start, currentDayNumber: 2), id: "phased.v-ios")
        let widget = CrashesByReleaseWidget(configuration: .init(kind: .crashesByRelease), storage: storage, scope: scope, refresher: refresher)

        await widget.load()

        XCTAssertEqual(widget.projects.map(\.name), ["Linked Prod"])
        XCTAssertEqual(widget.projects.first?.rate, 0.993)
        XCTAssertEqual(widget.markers.map(\.version), ["2.6.0", "2.6"], "Dated release first, the in-review macOS version isn't live")
        XCTAssertEqual(widget.markers.first?.date, start, "The phased release start dates the iOS release")
        XCTAssertNil(widget.markers.last?.date, "Google Play gives no date")
        XCTAssertEqual(widget.targets.map(\.projectId), ["linked-prod"])
    }

    // MARK: - Downloads

    func testDownloadsSumsTheProjectsAppsAndCachesTheAnswer() async throws {
        let service = MockAppStoreDownloadsFetcher()
        service.results["1.week"] = .units(120, processingDate: "2026-12-01")
        service.results["1.month"] = .units(900, processingDate: "2026-11-30")
        let widget = DownloadsWidget(configuration: .init(kind: .downloads), storage: storage, scope: scope, service: service)

        await widget.load()

        XCTAssertEqual(widget.rows.map(\.app.name), ["Linked iOS"], "Only the project's App Store apps")
        XCTAssertEqual(widget.total, 120)
        XCTAssertEqual(service.calls.map(\.appId), ["1"])
        let cached = await ProjectWidgetCache<AppStoreDownloadsResult>(storage: storage).load(key: DownloadsWidget.cacheKey(widget.rows[0].app, period: .week))
        XCTAssertEqual(cached?.value, .units(120, processingDate: "2026-12-01"))

        await widget.load()
        XCTAssertEqual(service.calls.count, 1, "A fresh cached answer needs no network")

        await widget.select(.month)
        XCTAssertEqual(widget.total, 900)
        XCTAssertEqual(service.calls.last?.period, .month)
    }

    func testDownloadsReloadsAStaleCacheAndKeepsItWhenTheFetchFails() async throws {
        let service = MockAppStoreDownloadsFetcher()
        service.failingAppIds = ["1"]
        let stored = try await storage.fetch(AppModel.self, id: "asc.1")
        let app = try XCTUnwrap(stored)
        await ProjectWidgetCache<AppStoreDownloadsResult>(storage: storage).save(
            .units(50, processingDate: nil), key: DownloadsWidget.cacheKey(app, period: .week), accountId: "asc",
            at: Date().addingTimeInterval(-DownloadsWidget.maxAge - 60)
        )
        let widget = DownloadsWidget(configuration: .init(kind: .downloads), storage: storage, scope: scope, service: service)

        await widget.load()

        XCTAssertEqual(service.calls.count, 1, "A stale answer is fetched again")
        XCTAssertEqual(widget.total, 50, "The failure keeps the cached answer")
    }

    func testDownloadsWithoutACacheShowTheFailure() async {
        let service = MockAppStoreDownloadsFetcher()
        service.failingAppIds = ["1"]
        let widget = DownloadsWidget(configuration: .init(kind: .downloads), storage: storage, scope: scope, service: service)

        await widget.load()

        XCTAssertEqual(widget.rows.first?.state, .failed(.failed))
        XCTAssertNil(widget.total)
    }

    func testFirstTimeDownloadsSumOnlyTheFirstTimeRows() {
        let content = AnalyticsReportContent(
            headers: ["Date", "App Name", "Download Type", "Territory", "Counts"],
            rows: [
                ["2026-12-01", "Stack", "First-time download", "US", "1,200"],
                ["2026-12-01", "Stack", "Redownload", "US", "300"],
                ["2026-12-01", "Stack", "First-time download", "BR", "45"],
                ["2026-12-01", "Stack", "Auto-update", "BR", "999"]
            ],
            rowCount: 4
        )
        XCTAssertEqual(AnalyticsReportsDownloadsService.firstTimeDownloads(in: content), 1_245)

        let untyped = AnalyticsReportContent(headers: ["Date", "Counts"], rows: [["d", "3"], ["d", "4"]], rowCount: 2)
        XCTAssertEqual(AnalyticsReportsDownloadsService.firstTimeDownloads(in: untyped), 7)
    }

    // MARK: - TestFlight

    func testTestFlightShowsTheLatestBuildOfEachApp() async {
        let service = MockTestFlightSummaryFetcher()
        let build = BuildModel(id: "b", version: "270", marketingVersion: "2.7", processingState: "PROCESSING", uploadedDate: Date())
        service.summaries["1"] = TestFlightSummary(latestBuild: build, groupCount: 3, externalGroupCount: 1, testerCount: 42)
        let widget = TestFlightWidget(configuration: .init(kind: .testFlight), storage: storage, scope: scope, service: service)

        await widget.load()

        XCTAssertEqual(service.calls, ["1"])
        XCTAssertEqual(widget.rows.first?.state.value?.latestBuild?.displayVersion, "2.7(270)")
        XCTAssertEqual(widget.rows.first?.state.value?.latestBuild?.spacedDisplayVersion, "2.7 (270)",
                       "Regression: the status line wraps the version in parentheses, so it must not read 2.7(270)")
        XCTAssertEqual(widget.rows.first?.state.value?.testerCount, 42)
        XCTAssertEqual(build.processingStateLabel, String(localized: "Processing"))
        XCTAssertEqual(build.processingStateColor, .orange)
    }

    func testTheSpacedVersionFallsBackToWhicheverNumberIsKnown() {
        XCTAssertEqual(BuildModel(id: "b", version: nil, marketingVersion: "2.7").spacedDisplayVersion, "2.7")
        XCTAssertEqual(BuildModel(id: "b", version: "270", marketingVersion: nil).spacedDisplayVersion, "270")
    }

    func testTestFlightWithoutCredentialsSaysSo() async {
        let service = MockTestFlightSummaryFetcher()
        service.error = ProjectWidgetServiceError.noCredentials
        let widget = TestFlightWidget(configuration: .init(kind: .testFlight), storage: storage, scope: scope, service: service)

        await widget.load()

        XCTAssertEqual(widget.rows.first?.state, .failed(.noCredentials))
    }

    // MARK: - Remote Config

    func testRemoteConfigShowsEachFirebaseProjectOfTheProject() async {
        let service = MockRemoteConfigSummaryFetcher()
        let published = Date(timeIntervalSince1970: 1_799_000_000)
        service.summaries["linked-prod"] = RemoteConfigSummary(versionNumber: "12", updateTime: published, updatedBy: "dev@acme.com",
                                                               parameterCount: 34, conditionCount: 5)
        refresher.snapshot = FirebaseAnalyticsWidgetSnapshot(generatedAt: Date(), firebaseAccountCount: 1, projects: [
            FirebaseAnalyticsWidgetProject(accountId: "fb", projectId: "linked-prod", displayName: "Linked Prod")
        ])
        let widget = RemoteConfigWidget(configuration: .init(kind: .remoteConfig), storage: storage, scope: scope,
                                        refresher: refresher, service: service)

        await widget.load()

        XCTAssertEqual(service.calls, ["linked-prod"], "Only the project's Firebase project")
        XCTAssertEqual(widget.rows.map(\.target.displayName), ["Linked Prod"])
        XCTAssertEqual(widget.rows.first?.state.value?.parameterCount, 34)
        XCTAssertEqual(widget.rows.first?.state.value?.updateTime, published)
    }

    func testRemoteConfigAsksForGoogleAccessInsteadOfFailing() async {
        let service = MockRemoteConfigSummaryFetcher()
        service.error = ProjectWidgetServiceError.needsGoogleAccess
        let widget = RemoteConfigWidget(configuration: .init(kind: .remoteConfig), storage: storage, scope: scope,
                                        refresher: refresher, service: service)

        await widget.load()

        XCTAssertEqual(widget.rows.first?.state, .failed(.needsGoogleAccess))
    }

    func testRemoteConfigSummaryCountsGroupedParameters() {
        let template = RemoteConfigTemplate(
            conditions: [RemoteConfigCondition(name: "ios", expression: "device.os == 'ios'")],
            parameters: ["a": RemoteConfigParameter(), "b": RemoteConfigParameter()],
            parameterGroups: ["g": RemoteConfigParameterGroup(parameters: ["c": RemoteConfigParameter()])]
        )

        let summary = RemoteConfigSummary(template: template)

        XCTAssertEqual(summary.parameterCount, 3)
        XCTAssertEqual(summary.conditionCount, 1)
    }

    // MARK: - Cascade

    func testDeletingAnAccountRemovesItsWidgetCaches() async throws {
        let cache = ProjectWidgetCache<TestFlightSummary>(storage: storage)
        let summary = TestFlightSummary(latestBuild: nil, groupCount: 1, externalGroupCount: 0, testerCount: 2)
        await cache.save(summary, key: "testflight.asc.1", accountId: "asc")
        await cache.save(summary, key: "testflight.kept.1", accountId: "kept")

        try await AccountCascadeDeleter.delete(apple, storage: storage, keychain: MockKeyStorable())

        let gone = await cache.load(key: "testflight.asc.1")
        let kept = await cache.load(key: "testflight.kept.1")
        XCTAssertNil(gone)
        XCTAssertEqual(kept?.value, summary)
    }
}
