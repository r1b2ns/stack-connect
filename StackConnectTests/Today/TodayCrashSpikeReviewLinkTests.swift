import XCTest
import StackCore
@testable import StackConnect

/// A low review linked to a crash spike (plan `today.md` phase 5): which
/// store apps a Firebase project reaches, and which review cards get the
/// "May be related to the 2.5.9 crash spike" hint (no new card).
@MainActor
final class TodayCrashSpikeReviewLinkTests: XCTestCase {

    private let now = TodayFixtures.now

    // MARK: Fixtures

    private func app(_ id: String, bundleId: String) -> AppModel {
        AppModel(id: id, name: "App \(id)", bundleId: bundleId, platform: "IOS", accountId: "asc", iconUrl: nil, appStoreState: nil,
                 versionString: nil, lastModifiedDate: nil, isArchived: false, isFavorite: false)
    }

    private func reviewRow(appId: String, rating: Int, daysAgo: Double, provider: ProviderType = .apple) -> DashboardReview {
        let review = CustomerReviewModel(id: "r.\(appId).\(rating).\(daysAgo)", rating: rating, title: "Crashes", body: "It crashes",
                                         createdDate: now.addingTimeInterval(-daysAgo * 86_400), appId: appId)
        return DashboardReview(review: review, provider: provider, accountId: "asc", appId: appId, appName: "Trailhead",
                               iconUrl: nil, platform: nil, target: .appStore(app(appId, bundleId: "com.x")), account: nil)
    }

    private func reviewCards(_ row: DashboardReview) -> [TodayCard] {
        StoreReviewsTodayProvider.cards(for: row, now: now)
    }

    private func spikeCard(version: String = "2.5.9", users: Int = 400, platform: String = "iOS", linked: Set<String>) -> TodayCard {
        let spike = CrashSpike(appVersion: version, platform: platform, users: users, crashFreeRate: 0.97,
                               baselineCrashFreeRate: 0.99, baselineVersion: "2.5.8")
        var item = TodayCrashSpike(projectName: "Trailhead", spike: spike, windowStart: now.addingTimeInterval(-7 * 86_400))
        item.linkedAppIds = linked
        return TodayCard(id: "today.crashspike.\(platform).\(version)", section: .attention, priority: 87, date: now,
                         source: TodaySource(provider: .firebase, accountId: "fb"), dedupeKey: "crashspike.\(version)",
                         content: .crashSpike(item), destination: .none)
    }

    private func hints(_ cards: [TodayCard]) -> [String: TodayCardHint] {
        Dictionary(cards.compactMap { card in card.hint.map { (card.id, $0) } }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: Which apps a Firebase project reaches

    func testAProjectLinkingTheFirebaseProjectReachesItsStoreApps() {
        let project = ProjectModel(name: "Trailhead", colorKey: .green, links: [
            .firebaseProject(accountId: "fb", projectId: "trailhead"),
            .appStoreApp(accountId: "asc", appId: "6479201101"),
            .googlePlayApp(accountId: "play", packageName: "com.northwind.trailhead")
        ].map { ProjectLink(item: $0) })
        let viaApp = ProjectModel(name: "Mosaic", colorKey: .blue, links: [
            .firebaseApp(accountId: "fb", projectId: "mosaic", appId: "1:2:ios:3"),
            .appStoreApp(accountId: "asc", appId: "6479201103")
        ].map { ProjectLink(item: $0) })
        let unrelated = ProjectModel(name: "Ledger", colorKey: .red, links: [.appStoreApp(accountId: "asc", appId: "999")].map { ProjectLink(item: $0) })

        let links = FirebaseTodayProvider.storeAppLinks(projects: [project, viaApp, unrelated], growthProjects: [], appStoreApps: [])

        let trailhead = links[FirebaseAnalyticsWidgetProject.id(accountId: "fb", projectId: "trailhead")]
        XCTAssertEqual(trailhead?.appStore, ["6479201101"])
        XCTAssertEqual(trailhead?.googlePlay, ["com.northwind.trailhead"])
        XCTAssertEqual(trailhead?.appIds(forPlatform: "iOS"), ["6479201101"])
        XCTAssertEqual(trailhead?.appIds(forPlatform: "Android"), ["com.northwind.trailhead"])
        XCTAssertEqual(trailhead?.appIds(forPlatform: "web"), [])
        XCTAssertEqual(links[FirebaseAnalyticsWidgetProject.id(accountId: "fb", projectId: "mosaic")]?.appStore, ["6479201103"])
        XCTAssertEqual(links.count, 2, "A project without Firebase links nothing")
    }

    func testFirebaseAppsReachTheStoreAppsWithTheirBundleIdOrPackageName() {
        let growth = GrowthProject(
            origin: RecordOrigin(accountId: "fb", provider: .firebase, externalId: "trailhead"), name: "Trailhead",
            apps: [GrowthApp(externalId: "1:1:ios:1", name: "Trailhead iOS", platform: .ios, identifier: "com.Northwind.Trailhead"),
                   GrowthApp(externalId: "1:1:android:1", name: "Trailhead Android", platform: .android, identifier: "com.northwind.trailhead"),
                   GrowthApp(externalId: "1:1:web:1", name: "Web", platform: .web, identifier: "https://example.com")],
            region: nil, details: nil
        )

        let links = FirebaseTodayProvider.storeAppLinks(
            projects: [], growthProjects: [growth],
            appStoreApps: [app("6479201101", bundleId: "com.northwind.trailhead"), app("777", bundleId: "com.northwind.ledger")]
        )

        let trailhead = links[FirebaseAnalyticsWidgetProject.id(accountId: "fb", projectId: "trailhead")]
        XCTAssertEqual(trailhead?.appStore, ["6479201101"])
        XCTAssertEqual(trailhead?.googlePlay, ["com.northwind.trailhead"])
    }

    // MARK: Linking

    func testALowReviewOfALinkedAppDuringTheSpikeGetsTheHintOnBothItsCards() throws {
        let cards = reviewCards(reviewRow(appId: "app1", rating: 1, daysAgo: 2)) + [spikeCard(linked: ["app1"])]

        let linked = TodayCrashSpikeReviewLinker.link(cards)

        let reviews = linked.filter { if case .review = $0.content { return true }; return false }
        XCTAssertEqual(reviews.count, 2, "Needs attention and New reviews")
        for card in reviews {
            XCTAssertEqual(card.hint, .relatedCrashSpike(appVersion: "2.5.9"), card.id)
            guard case .review(_, let version) = card.destination else { return XCTFail("A review destination") }
            XCTAssertEqual(version, "2.5.9", "Review Detail shows the banner too")
        }
        XCTAssertEqual(linked.count, cards.count, "No new card")
        XCTAssertNil(linked.first { if case .crashSpike = $0.content { return true }; return false }?.hint)
        let presentation = TodayCardPresentation(card: try XCTUnwrap(reviews.first))
        XCTAssertEqual(presentation.hint, "May be related to the 2.5.9 crash spike")
    }

    func testOnlyLowRatingsOfALinkedAppWrittenDuringTheWindowAreLinked() {
        let cards = reviewCards(reviewRow(appId: "app1", rating: 3, daysAgo: 1))
            + reviewCards(reviewRow(appId: "app1", rating: 2, daysAgo: 8))
            + reviewCards(reviewRow(appId: "other", rating: 1, daysAgo: 1))
            + [spikeCard(linked: ["app1"])]

        XCTAssertTrue(hints(TodayCrashSpikeReviewLinker.link(cards)).isEmpty,
                      "3 stars, written before the window, another app: no hint")
    }

    func testASpikeWithoutLinkedAppsLinksNothing() {
        let cards = reviewCards(reviewRow(appId: "app1", rating: 1, daysAgo: 1)) + [spikeCard(linked: [])]
        XCTAssertTrue(hints(TodayCrashSpikeReviewLinker.link(cards)).isEmpty)
    }

    func testTheMostAffectedSpikeWins() {
        let cards = reviewCards(reviewRow(appId: "app1", rating: 1, daysAgo: 1))
            + [spikeCard(version: "2.5.8", users: 100, linked: ["app1"]), spikeCard(version: "2.5.9", users: 900, linked: ["app1"])]

        let linked = TodayCrashSpikeReviewLinker.link(cards)

        XCTAssertEqual(Set(hints(linked).values), [.relatedCrashSpike(appVersion: "2.5.9")])
    }

    func testTodaysProvidersLinkTheirCards() async {
        let reviews = StubTodayProvider()
        reviews.cards = reviewCards(reviewRow(appId: "app1", rating: 1, daysAgo: 1))
        let firebase = StubTodayProvider()
        firebase.cards = [spikeCard(linked: ["app1"])]

        let cards = await TodayProviders.cards(from: [reviews, firebase], context: TodayContext(now: now, accounts: [:]))

        XCTAssertEqual(hints(cards).count, 2)
    }

    // MARK: The Firebase provider fills the links

    func testTheFirebaseProviderFillsTheSpikesLinkedAppsFromProjects() async throws {
        let storage = MockPersistentStorable()
        let projects = ProjectStore(storage: storage, notificationCenter: NotificationCenter())
        try await projects.create(name: "Trailhead", color: .green, items: [
            .firebaseProject(accountId: "fb", projectId: "trailhead"),
            .appStoreApp(accountId: "asc", appId: "6479201101")
        ], dashboard: [])
        let stability = FirebaseVersionStability(fetchedAt: now, current: [
            FirebaseVersionStabilityRow(appVersion: "2.5.9", platform: "iOS", activeUsers: 400, crashFreeRate: 0.97),
            FirebaseVersionStabilityRow(appVersion: "2.5.8", platform: "iOS", activeUsers: 900, crashFreeRate: 0.99)
        ], previous: [])
        let snapshot = FirebaseAnalyticsWidgetSnapshot(generatedAt: now, firebaseAccountCount: 1, projects: [
            FirebaseAnalyticsWidgetProject(accountId: "fb", projectId: "trailhead", displayName: "Trailhead", versionStability: stability)
        ])
        let firebase = AccountModel(id: "fb", name: "Northwind", providerType: .firebase)
        let provider = FirebaseTodayProvider(storage: storage, snapshot: { snapshot }, projects: projects)

        let cards = await provider.cards(context: TodayContext(now: now, accounts: [firebase.id: firebase]))

        let spike = cards.compactMap { card -> TodayCrashSpike? in
            guard case .crashSpike(let item) = card.content else { return nil }
            return item
        }.first
        XCTAssertEqual(spike?.linkedAppIds, ["6479201101"])
    }
}
