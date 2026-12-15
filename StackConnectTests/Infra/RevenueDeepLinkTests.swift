import XCTest
import UserNotifications
@testable import StackConnect

/// Records what a revenue link asked the root on screen to do.
@MainActor
private final class RevenueRecordingNavigator: HomeRootNavigating {
    enum Call: Equatable {
        case home, allReviews, networkAudit, route(HomeRoute)
        case account(String, RootAccountSection, [HomeRoute])
    }

    private(set) var calls: [Call] = []

    func showHome() { calls.append(.home) }
    func showAllReviews() { calls.append(.allReviews) }
    func showNetworkAudit() { calls.append(.networkAudit) }
    func show(_ route: HomeRoute) { calls.append(.route(route)) }
    func showAccount(_ account: AccountModel, section: RootAccountSection, routes: [HomeRoute]) {
        calls.append(.account(account.id, section, routes))
    }
}

/// `stackconnect://revenue/{accountId}/{appId}`: the revenue alerts open
/// the app's Revenue screen over its detail; the detail alone while the
/// screen's flag (`ciLiveActivity`) is OFF; the Home when the app is gone.
/// And where the Revenue rows show.
@MainActor
final class RevenueDeepLinkTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private let apple = AccountModel(id: "asc", name: "ASC", providerType: .apple)
    private let play = AccountModel(id: "play", name: "Play", providerType: .googlePlay)
    private let app = AppModel(id: "1", name: "Pulse", bundleId: "com.pulse", accountId: "asc")
    private let item = GooglePlayAppItem(id: "com.t", packageName: "com.t", title: "Trailhead", isManuallyAdded: false)
    private var navigator: RevenueRecordingNavigator!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        try await storage.save(apple, id: apple.id)
        try await storage.save(play, id: play.id)
        try await storage.save(app, id: "\(apple.id).1")
        try await storage.save([item], id: GooglePlayAppItem.cacheKey(accountId: play.id))
        navigator = RevenueRecordingNavigator()
    }

    private func handler(ciLiveActivity: Bool = true) -> HomeDeepLinkHandler {
        HomeDeepLinkHandler(navigator: navigator, storage: storage, featureFlags: .testing([.ciLiveActivity: ciLiveActivity]))
    }

    // MARK: - URL

    func testTheRevenueLinkRoundTrips() {
        let links: [DeepLink] = [
            .revenue(accountId: "acc-1", appId: "6761390987"),
            .revenue(accountId: "fake.play.northwind", appId: "com.northwind.trailhead")
        ]
        for link in links {
            XCTAssertEqual(DeepLink(url: link.url), link, "\(link.url)")
        }
    }

    func testTheRevenueURLIsStable() {
        XCTAssertEqual(DeepLink.revenue(accountId: "acc", appId: "123").url.absoluteString, "stackconnect://revenue/acc/123")
        XCTAssertEqual(DeepLink(url: URL(string: "stackconnect://revenue/acc/com.acme.trail")!),
                       .revenue(accountId: "acc", appId: "com.acme.trail"))
        XCTAssertNil(DeepLink(url: URL(string: "stackconnect://revenue/acc")!), "A revenue link names its app")
    }

    func testOpeningsFromARevenueLinkAreTrackedByKind() {
        XCTAssertEqual(AnalyticsDeepLinkDestination(url: DeepLink.revenue(accountId: "a", appId: "b").url), .revenue)
        XCTAssertEqual(AnalyticsDeepLinkDestination.revenue.rawValue, "revenue")
    }

    // MARK: - Alerts

    func testAnAppStoreRevenueAlertOpensTheRevenueScreen() {
        let entry = AppStoreRevenueHookEntry(hookId: "rev-1", accountId: "acc-1", appId: "6761390987", appName: "Trailhead",
                                             url: "https://relay.test/revenue/rev-1", enabledAt: Date())
        let payload = AppStoreRevenueAlertPayload(hookId: "rev-1", event: "SUBSCRIBED")

        let text = AppStoreRevenueAlertContent.resolve(payload, entry: entry, fallbackBody: "")

        XCTAssertEqual(text?.deepLink, DeepLink.revenue(accountId: "acc-1", appId: "6761390987").url)
    }

    func testAGooglePlayRevenueAlertOpensTheRevenueScreen() {
        let entry = GooglePlayRevenueHookEntry(hookId: "play-1", accountId: "play", projectId: "p", subscriptionId: "s", apps: [],
                                               categories: [:], enabledAt: Date(), testReceived: false, lastTestAt: nil)
        let payload = GooglePlayRevenueAlertPayload(hookId: "play-1", event: "SUBSCRIPTION_PURCHASED", appId: "com.t")

        let text = GooglePlayRevenueAlertContent.resolve(payload, entry: entry, fallbackBody: "")

        XCTAssertEqual(text?.deepLink, DeepLink.revenue(accountId: "play", appId: "com.t").url)
    }

    // MARK: - Resolver

    func testTheResolverFindsTheAppOfARevenueLink() async {
        let resolver = DeepLinkResolver(storage: storage)

        let appStore = await resolver.resolve(.revenue(accountId: apple.id, appId: "1"))
        let googlePlay = await resolver.resolve(.revenue(accountId: play.id, appId: "com.t"))
        let gone = await resolver.resolve(.revenue(accountId: play.id, appId: "com.gone"))
        let landing = await resolver.landing(for: .revenue(accountId: apple.id, appId: "1"))

        XCTAssertEqual(appStore, .appStoreApp(app, account: apple))
        XCTAssertEqual(googlePlay, .googlePlayApp(item, account: play))
        XCTAssertNil(gone)
        XCTAssertNil(landing)
    }

    // MARK: - Handling

    func testAnAppStoreRevenueLinkOpensRevenueOverTheAppDetail() async {
        await handler().openRevenue(.revenue(accountId: apple.id, appId: "1"))

        XCTAssertEqual(navigator.calls, [.account(apple.id, .apps, [
            .appDetail(app: app, account: apple),
            .revenue(.appStore(app, account: apple))
        ])])
    }

    func testAGooglePlayRevenueLinkOpensRevenueOverThePlayAppDetail() async {
        await handler().openRevenue(.revenue(accountId: play.id, appId: "com.t"))

        XCTAssertEqual(navigator.calls, [.account(play.id, .apps, [
            .googlePlayAppDetail(app: item, account: play),
            .revenue(.googlePlay(item, account: play))
        ])])
    }

    func testWithTheFlagOffTheRevenueLinkOpensTheAppDetail() async {
        await handler(ciLiveActivity: false).openRevenue(.revenue(accountId: apple.id, appId: "1"))

        XCTAssertEqual(navigator.calls, [.account(apple.id, .apps, [.appDetail(app: app, account: apple)])])
    }

    func testARevenueLinkToAGoneAppOrAccountOpensTheHome() async {
        await handler().openRevenue(.revenue(accountId: play.id, appId: "com.gone"))
        await handler().openRevenue(.revenue(accountId: "gone", appId: "1"))

        XCTAssertEqual(navigator.calls, [.home, .home])
    }

    func testARevenuePushTheExtensionDidNotRewriteOpensTheRevenueScreen() {
        // The live hook lookup builds the same link the extension writes.
        let url = DeepLink.revenue(accountId: "acc-1", appId: "6761390987").url
        let userInfo: [AnyHashable: Any] = ["sc": ["v": 1, "kind": "revenue", "host": "appStoreConnect", "hookId": "rev-1",
                                                   "event": "SUBSCRIBED"]]

        let outcome = NotificationResponseRouter.outcome(userInfo: userInfo, actionIdentifier: UNNotificationDefaultActionIdentifier,
                                                         appStoreHookLink: { _ in nil },
                                                         revenueHookLink: { $0 == "rev-1" ? url : nil })

        XCTAssertEqual(outcome, .open(url))
    }

    // MARK: - Rows

    func testTheRevenueRowFollowsThePushFlag() {
        XCTAssertTrue(RevenueAvailability.isAvailable(for: apple, featureFlags: .testing([.ciLiveActivity: true])))
        XCTAssertTrue(RevenueAvailability.isAvailable(for: play, featureFlags: .testing([.ciLiveActivity: true])))
        XCTAssertFalse(RevenueAvailability.isAvailable(for: apple, featureFlags: .testing([.ciLiveActivity: false])))
        XCTAssertFalse(RevenueAvailability.isAvailable(for: play, featureFlags: .testing([.ciLiveActivity: false])))
    }

    func testAnAppleIdAccountGetsTheRowOnlyWhileAppleIdSignInIsOn() {
        let appleId = AccountModel(id: "me", name: "Me", providerType: .apple, authMethod: .appleIdSignIn)

        XCTAssertTrue(RevenueAvailability.isAvailable(for: appleId, featureFlags: .testing([.ciLiveActivity: true, .appleIdSignIn: true])))
        XCTAssertFalse(RevenueAvailability.isAvailable(for: appleId, featureFlags: .testing([.ciLiveActivity: true, .appleIdSignIn: false])),
                       "No Apple ID entry point while the flag is OFF")
    }

    func testTheAppDetailsShowTheRowFromTheirViewModels() {
        let on = FeatureFlags.testing([.ciLiveActivity: true])
        let off = FeatureFlags.testing([.ciLiveActivity: false])

        XCTAssertTrue(AppDetailViewModel(app: app, account: apple, storage: storage, featureFlags: on).uiState.showsRevenue)
        XCTAssertFalse(AppDetailViewModel(app: app, account: apple, storage: storage, featureFlags: off).uiState.showsRevenue)
        XCTAssertTrue(GooglePlayAppDetailViewModel(app: item, account: play, storage: storage, featureFlags: on).uiState.showsRevenue)
        XCTAssertFalse(GooglePlayAppDetailViewModel(app: item, account: play, storage: storage, featureFlags: off).uiState.showsRevenue)
    }
}
