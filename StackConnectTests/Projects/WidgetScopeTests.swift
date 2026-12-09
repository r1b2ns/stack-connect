import XCTest
import StackCore
@testable import StackConnect

/// `WidgetScope` (plan `projects.md` §5, §10): on a project dashboard each
/// existing widget shows only the project's items; `.everything` (the global
/// Home) is unchanged.
@MainActor
final class WidgetScopeTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var refresher: MockFirebaseAnalyticsWidgetRefresher!

    private let apple = AccountModel(id: "asc", name: "ASC", providerType: .apple)
    private let play = AccountModel(id: "play", name: "Play", providerType: .googlePlay)
    private let firebase = AccountModel(id: "fb", name: "Northwind", providerType: .firebase)

    private let linkedIOS = LinkedItemRef.appStoreApp(accountId: "asc", appId: "1")
    private let linkedPlay = LinkedItemRef.googlePlayApp(accountId: "play", packageName: "com.linked")

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        refresher = MockFirebaseAnalyticsWidgetRefresher()
        for account in [apple, play, firebase] {
            try await storage.save(account, id: account.id)
        }

        // App Store: app 1 (linked) and app 2 (not linked), both in review
        // and both awaiting release on another version.
        for (id, name) in [("1", "Linked iOS"), ("2", "Other iOS")] {
            var app = AppModel(id: id, name: name, bundleId: "com.\(id)", platform: "IOS", accountId: apple.id,
                               appStoreState: .waitingForReview, versionString: "1.0", lastModifiedDate: Date())
            app.awaitingVersions = [AppPlatformVersion(platform: "IOS", appStoreState: .pendingDeveloperRelease, versionString: "0.9")]
            try await storage.save(app, id: "\(apple.id).\(id)")
        }

        // Google Play: com.linked (linked) and com.other (not linked), each
        // with a release in review and an approved one.
        let items = ["com.linked", "com.other"].map {
            GooglePlayAppItem(id: $0, packageName: $0, title: $0 == "com.linked" ? "Linked Android" : "Other Android", isManuallyAdded: false)
        }
        try await storage.save(items, id: GooglePlayAppItem.cacheKey(accountId: play.id))
        for item in items {
            let summaries = GooglePlayReleaseSummariesCache(accountId: play.id, packageName: item.packageName, summaries: [
                GooglePlayReleaseSummaryModel(track: "beta", name: "2.0 (20)", lifecycleState: .inReview, versionCodes: ["20"]),
                GooglePlayReleaseSummaryModel(track: "production", name: "1.9 (19)", lifecycleState: .approvedNotPublished, versionCodes: ["19"])
            ], fetchedAt: Date())
            try await storage.save(summaries, id: summaries.cacheKey)
        }

        // One review per app.
        for (index, appId) in ["1", "2", "com.linked", "com.other"].enumerated() {
            var review = CustomerReviewModel(id: "r-\(appId)", rating: 4, title: "Nice", createdDate: Date().addingTimeInterval(-Double(index) * 60))
            review.appId = appId
            try await storage.save(review, id: CustomerReviewModel.storageId(appId: appId, reviewId: review.id))
        }
    }

    override func tearDown() async throws {
        storage = nil
        refresher = nil
        try await super.tearDown()
    }

    private func projectScope(_ items: [LinkedItemRef]) -> WidgetScope {
        .project(ProjectScope(projectId: UUID(), items: Set(items)))
    }

    // MARK: - In Review

    func testInReviewOnAProjectShowsOnlyItsLinkedApps() async {
        let widget = InReviewWidget(configuration: .init(kind: .inReview), storage: storage, scope: projectScope([linkedIOS, linkedPlay]))
        await widget.load()

        XCTAssertEqual(widget.entries.map(\.name), ["Linked iOS", "Linked Android"])
    }

    func testInReviewEverythingIsUnchanged() async {
        let widget = InReviewWidget(configuration: .init(kind: .inReview), storage: storage)
        await widget.load()

        XCTAssertEqual(widget.scope, .everything)
        XCTAssertEqual(Set(widget.entries.map(\.name)), ["Linked iOS", "Other iOS", "Linked Android", "Other Android"])
    }

    func testInReviewOnAProjectWithoutStoreAppsIsEmpty() async {
        let widget = InReviewWidget(configuration: .init(kind: .inReview), storage: storage,
                                    scope: projectScope([.firebaseProject(accountId: "fb", projectId: "p")]))
        await widget.load()

        XCTAssertTrue(widget.entries.isEmpty)
    }

    /// The same app id in another account is another item.
    func testInReviewMatchesTheAccountToo() async {
        let widget = InReviewWidget(configuration: .init(kind: .inReview), storage: storage,
                                    scope: projectScope([.appStoreApp(accountId: "other-account", appId: "1")]))
        await widget.load()

        XCTAssertTrue(widget.entries.isEmpty)
    }

    // MARK: - Awaiting Release

    func testAwaitingReleaseOnAProjectShowsOnlyItsLinkedApps() async {
        let widget = AwaitingReleaseWidget(configuration: .init(kind: .awaitingRelease), storage: storage, scope: projectScope([linkedIOS, linkedPlay]))
        await widget.load()

        XCTAssertEqual(widget.entries.map(\.name), ["Linked iOS", "Linked Android"])
    }

    func testAwaitingReleaseEverythingIsUnchanged() async {
        let widget = AwaitingReleaseWidget(configuration: .init(kind: .awaitingRelease), storage: storage)
        await widget.load()

        XCTAssertEqual(Set(widget.entries.map(\.name)), ["Linked iOS", "Other iOS", "Linked Android", "Other Android"])
    }

    // MARK: - Recent Reviews

    func testRecentReviewsOnAProjectShowsOnlyItsAppsReviewsWithoutSeeMore() async {
        let widget = RecentReviewsWidget(configuration: .init(kind: .recentReviews), storage: storage, scope: projectScope([linkedIOS, linkedPlay]))
        await widget.load()

        XCTAssertEqual(widget.reviews.map(\.review.id), ["r-1", "r-com.linked"])
        XCTAssertFalse(widget.showsSeeMore, "All Reviews lists every account")
    }

    func testRecentReviewsEverythingIsUnchanged() async {
        let widget = RecentReviewsWidget(configuration: .init(kind: .recentReviews), storage: storage)
        await widget.load()

        XCTAssertEqual(widget.reviews.map(\.review.id), ["r-1", "r-2", "r-com.linked", "r-com.other"])
        XCTAssertTrue(widget.showsSeeMore)
    }

    // MARK: - Registry

    func testRegistryPassesTheScopeToEveryKind() {
        let scope = projectScope([linkedIOS])
        for kind in HomeWidgetKind.allCases {
            let widget = HomeWidgetRegistry.make(for: .init(kind: kind), storage: storage, scope: scope, firebaseWidgets: refresher)
            switch widget {
            case let widget as InReviewWidget:                XCTAssertEqual(widget.scope, scope)
            case let widget as AwaitingReleaseWidget:         XCTAssertEqual(widget.scope, scope)
            case let widget as RecentReviewsWidget:           XCTAssertEqual(widget.scope, scope)
            case let widget as FirebaseRealtimeHomeWidget:    XCTAssertEqual(widget.scope, scope)
            case let widget as FirebaseActiveUsersHomeWidget: XCTAssertEqual(widget.scope, scope)
            case let widget as FirebaseStabilityHomeWidget:   XCTAssertEqual(widget.scope, scope)
            case let widget as CurrentReleaseWidget:          XCTAssertEqual(widget.scope, scope)
            case let widget as RatingAllStoresWidget:         XCTAssertEqual(widget.scope, scope)
            case let widget as CrashesByReleaseWidget:        XCTAssertEqual(widget.scope, scope)
            case let widget as DownloadsWidget:               XCTAssertEqual(widget.scope, scope)
            case let widget as PlayTracksWidget:              XCTAssertEqual(widget.scope, scope)
            case let widget as RemoteConfigWidget:            XCTAssertEqual(widget.scope, scope)
            case let widget as TestFlightWidget:              XCTAssertEqual(widget.scope, scope)
            case let widget as ProjectAppsWidget:             XCTAssertEqual(widget.scope, scope)
            case let widget as CodeCIWidget:                  XCTAssertEqual(widget.scope, scope)
            case let widget as RunningPipelinesWidget:        XCTAssertEqual(widget.scope, scope)
            default: XCTFail("Unexpected widget for \(kind)")
            }
        }
    }

    func testRegistryDefaultsToEverything() {
        let widget = HomeWidgetRegistry.make(for: .init(kind: .inReview), storage: storage)
        XCTAssertEqual((widget as? InReviewWidget)?.scope, .everything)
    }

    // MARK: - Firebase

    private func snapshot(_ projects: [(String, String, Double)]) -> FirebaseAnalyticsWidgetSnapshot {
        FirebaseAnalyticsWidgetSnapshot(generatedAt: Date(), firebaseAccountCount: 1, projects: projects.map { id, name, rate in
            FirebaseAnalyticsWidgetProject(
                accountId: "fb", projectId: id, displayName: name, accountName: "Northwind",
                metrics: FirebaseAnalyticsWidgetMetrics(updatedAt: Date(), realtimeTotal: 3, realtimePerMinute: [1],
                                                        dau: 1, wau: 2, mau: 3, dauSeries: [1], crashFreeRate: rate)
            )
        })
    }

    private func state(of widget: any HomeWidget) -> FirebaseAnalyticsHomeWidgetState? {
        switch widget {
        case let widget as FirebaseRealtimeHomeWidget: return widget.state
        case let widget as FirebaseActiveUsersHomeWidget: return widget.state
        case let widget as FirebaseStabilityHomeWidget: return widget.state
        default: return nil
        }
    }

    func testFirebaseWidgetsWithoutAPinDefaultToTheProjectsFirebaseProject() async {
        refresher.snapshot = snapshot([("alpha", "Alpha", 0.99), ("trailhead", "Trailhead", 0.995)])
        let scope = projectScope([.firebaseProject(accountId: "fb", projectId: "trailhead")])

        for kind in [HomeWidgetKind.firebaseRealtime, .firebaseActiveUsers, .firebaseStability] {
            let widget = HomeWidgetRegistry.make(for: .init(kind: kind), storage: storage, scope: scope, firebaseWidgets: refresher)
            await widget.load()

            guard case .ready(let project, _) = state(of: widget) else {
                return XCTFail("\(kind) should be ready, got \(String(describing: state(of: widget)))")
            }
            XCTAssertEqual(project.projectId, "trailhead", "\(kind)")
            XCTAssertEqual(project.displayName, "Trailhead")
        }
    }

    func testAFirebaseAppLinkFeedsItsProject() {
        let scope = projectScope([.firebaseApp(accountId: "fb", projectId: "trailhead", appId: "1:ios")])

        let target = scope.firebaseTarget(for: .init(kind: .firebaseStability))

        XCTAssertEqual(target?.projectId, "trailhead")
        XCTAssertTrue(scope.canFeed(.firebaseStability))
    }

    func testAPinnedFirebaseProjectOfTheProjectWins() {
        let scope = projectScope([
            .firebaseProject(accountId: "fb", projectId: "alpha"),
            .firebaseProject(accountId: "fb", projectId: "trailhead")
        ])
        let pinned = HomeWidgetFirebaseTarget(accountId: "fb", projectId: "trailhead", displayName: "Trailhead")

        XCTAssertEqual(scope.firebaseTarget(for: .init(kind: .firebaseStability, firebaseProject: pinned)), pinned)
        XCTAssertEqual(scope.firebaseTarget(for: .init(kind: .firebaseStability))?.projectId, "alpha", "First by account, then id")
    }

    func testAPinnedProjectTheProjectNoLongerLinksFallsBackToItsFirst() {
        let scope = projectScope([.firebaseProject(accountId: "fb", projectId: "alpha")])
        let unlinked = HomeWidgetFirebaseTarget(accountId: "fb", projectId: "gone", displayName: "Gone")

        XCTAssertEqual(scope.firebaseTarget(for: .init(kind: .firebaseStability, firebaseProject: unlinked))?.projectId, "alpha")
    }

    func testAProjectWithoutFirebaseShowsTheWidgetAsUnavailable() async {
        refresher.snapshot = snapshot([("trailhead", "Trailhead", 0.99)])
        let widget = HomeWidgetRegistry.make(for: .init(kind: .firebaseStability), storage: storage,
                                             scope: projectScope([linkedIOS]), firebaseWidgets: refresher)
        await widget.load()

        XCTAssertEqual(state(of: widget), .unavailable)
    }

    func testFirebaseWidgetsOnEverythingStillNeedAPin() async {
        refresher.snapshot = snapshot([("trailhead", "Trailhead", 0.99)])
        let unpinned = HomeWidgetRegistry.make(for: .init(kind: .firebaseStability), storage: storage, firebaseWidgets: refresher)
        await unpinned.load()
        XCTAssertEqual(state(of: unpinned), .unavailable)

        let pinned = HomeWidgetRegistry.make(
            for: .init(kind: .firebaseStability, firebaseProject: HomeWidgetFirebaseTarget(accountId: "fb", projectId: "trailhead", displayName: "T")),
            storage: storage, firebaseWidgets: refresher
        )
        await pinned.load()
        guard case .ready(let project, _) = state(of: pinned) else { return XCTFail("Pinned widget should be ready") }
        XCTAssertEqual(project.projectId, "trailhead")
    }

    // MARK: - Gallery

    func testTheGalleryOffersOnlyKindsTheProjectCanFeed() {
        let storesOnly = projectScope([linkedIOS])
        XCTAssertEqual(HomeWidgetKind.allCases.filter(storesOnly.canFeed),
                       [.inReview, .awaitingRelease, .recentReviews, .currentRelease, .ratingAllStores, .downloads, .testFlight, .projectApps])

        let playOnly = projectScope([linkedPlay])
        XCTAssertEqual(HomeWidgetKind.allCases.filter(playOnly.canFeed),
                       [.inReview, .awaitingRelease, .recentReviews, .currentRelease, .ratingAllStores, .playTracks, .projectApps])

        let firebaseOnly = projectScope([.firebaseProject(accountId: "fb", projectId: "p")])
        XCTAssertEqual(HomeWidgetKind.allCases.filter(firebaseOnly.canFeed),
                       [.firebaseRealtime, .firebaseActiveUsers, .firebaseStability, .remoteConfig])

        let repositoryOnly = projectScope([.repository(accountId: "gh", host: .github, path: "o/r")])
        XCTAssertEqual(HomeWidgetKind.allCases.filter(repositoryOnly.canFeed), [.codeCI, .runningPipelines])

        XCTAssertEqual(HomeWidgetKind.allCases.filter(WidgetScope.everything.canFeed),
                       [.inReview, .awaitingRelease, .recentReviews, .firebaseRealtime, .firebaseActiveUsers, .firebaseStability,
                        .runningPipelines],
                       "The global Home never offers the project-only kinds")
    }
}
