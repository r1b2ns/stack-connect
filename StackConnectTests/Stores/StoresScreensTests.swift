import XCTest
import StackProtocols
@testable import StackConnect

/// The `accountCategories` gate, the app detail menu built from capabilities
/// and rules, the hand-over to the store's own screens, and the fake data
/// normalization.
@MainActor
final class StoresScreensTests: XCTestCase {

    private typealias F = StoresFixtures

    // MARK: - Flag gate

    func testStoresScreensOnlyWhileTheFlagIsOn() {
        XCTAssertEqual(StoresScreens.variant(.testing(accountCategories: true)), .stores)
        XCTAssertEqual(StoresScreens.variant(.testing(accountCategories: false)), .perStore)
    }

    // MARK: - App detail menu

    func testMenuFollowsTheServiceCapabilities() {
        XCTAssertEqual(StoreMenuSection.sections(for: F.account(provider: .apple)), [.releases, .builds, .testers, .listings, .reviews, .team])
        XCTAssertEqual(StoreMenuSection.sections(for: F.account(provider: .googlePlay)), [.releases, .builds, .testers, .listings, .reviews, .team])
    }

    func testMenuFollowsTheAccountRules() {
        var rules = AccountRules.allPermissions
        rules.testFlight = []
        rules.users = []
        let account = F.account(provider: .apple, rules: rules)

        XCTAssertEqual(StoreMenuSection.sections(for: account), [.releases, .listings, .reviews])
    }

    func testStoreLinksPerStore() {
        let apple = StoreLink.links(for: F.account(provider: .apple))
        XCTAssertTrue(apple.contains(.appStoreConnectPage))
        XCTAssertTrue(apple.contains(.testFlight))
        XCTAssertTrue(apple.contains(.certificates), "Signing is App Store Connect only")
        XCTAssertFalse(apple.contains(.googlePlayPage))

        let play = StoreLink.links(for: F.account(provider: .googlePlay))
        XCTAssertEqual(play, [.googlePlayPage, .tracks, .appDetails])
    }

    func testEveryMenuRowAndLinkHasItsOwnTap() {
        let menu = StoreMenuSection.allCases.map(\.analyticsButton)
        XCTAssertEqual(Set(menu).count, menu.count)
        let links = StoreLink.allCases.filter { $0 != .googlePlayPage }.map(\.analyticsButton)
        XCTAssertEqual(Set(links).count, links.count, "Only the two store pages share `store_page`")
    }

    // MARK: - Detail ViewModel

    func testDetailRoutesToTheUnifiedSectionsAndTheStoreScreens() async throws {
        let storage = MockPersistentStorable()
        let app = F.app("123", identifier: "com.acme.app")
        try await storage.save(AppModel(id: "123", name: "Legacy", bundleId: "com.acme.app", accountId: F.accountId, iconUrl: "https://icon"), id: app.id)
        let account = F.account()
        let sut = StoreAppDetailViewModel(app: app, account: account, storage: storage, analytics: MockAnalyticsTracker(), reloadWidgets: {})

        XCTAssertEqual(sut.route(for: .releases), .storeReleases(app: app, account: account))
        XCTAssertEqual(sut.route(for: .reviews), .ratingsReviews(appId: "123", bundleId: "com.acme.app", appName: app.name, account: account))
        XCTAssertEqual(sut.route(for: .team), .teamMembers(account: account, app: app))

        guard case .appDetail(let model, _) = await sut.route(for: .appStoreConnectPage) else { return XCTFail() }
        XCTAssertEqual(model.iconUrl, "https://icon", "The stored AppModel, with its enrichment")
        let submissions = await sut.route(for: .submissions)
        XCTAssertEqual(submissions, .submissions(appId: "123", appName: app.name, account: account))
    }

    func testPlayDetailBuildsTheLegacyItemWhenNotCached() async {
        let app = F.app("com.acme.app", identifier: "com.acme.app", provider: .googlePlay)
        let account = F.account(provider: .googlePlay)
        let sut = StoreAppDetailViewModel(app: app, account: account, storage: MockPersistentStorable(), analytics: MockAnalyticsTracker(), reloadWidgets: {})

        guard case .googlePlayAppDetail(let item, _) = await sut.route(for: .googlePlayPage) else { return XCTFail() }
        XCTAssertEqual(item.packageName, "com.acme.app")
    }

    func testDetailHeadlineIsTheMostUrgentProductionRelease() async throws {
        let storage = MockPersistentStorable()
        try await NormalizedStore(storage: storage).replace([
            F.release("v1", app: "1", status: .live),
            F.release("v2", app: "1", status: .rejected),
            F.release("t1", app: "1", status: .halted, channel: .testing(level: .open, name: "beta"))
        ], for: F.accountId)
        let sut = StoreAppDetailViewModel(app: F.app("1"), account: F.account(), storage: storage, analytics: MockAnalyticsTracker(), reloadWidgets: {})

        await sut.load()

        XCTAssertEqual(sut.uiState.headline?.status, .rejected)
        XCTAssertEqual(sut.uiState.platformsText, "iOS")
        // No legacy model and no annotation yet: nothing is written on show.
        XCTAssertFalse(sut.uiState.isFavorite)
        XCTAssertFalse(sut.uiState.isArchived)
    }

    // MARK: - Hand-over models

    func testAppStoreMemberOpensItsUserScreen() throws {
        let member = TeamMember(
            id: "a.u-1", origin: RecordOrigin(accountId: "a", provider: .apple, externalId: "u-1"),
            email: "ana@acme.com", name: "Ana Maria Souza", roles: [.admin], appAccess: .apps(["1"]), state: .invited,
            expiresAt: "2026-12-10T00:00:00Z",
            details: .appStore(TeamMemberAppStoreDetails(rawRoles: ["ADMIN", "CREATE_APPS"], provisioningAllowed: true, isPending: true))
        )

        let user = UserModel(store: member)

        XCTAssertEqual(user.id, "u-1")
        XCTAssertEqual(user.firstName, "Ana")
        XCTAssertEqual(user.lastName, "Maria Souza")
        XCTAssertEqual(user.roles, ["ADMIN", "CREATE_APPS"], "Raw roles, nothing lost")
        XCTAssertFalse(user.allAppsVisible)
        XCTAssertTrue(user.isPending)
        XCTAssertTrue(user.provisioningAllowed)
    }

    func testPlayMemberOpensItsUserScreen() throws {
        let member = try JSONDecoder().decode(TeamMember.self, from: Data(StoresGoldenBlobs.playMember.utf8))

        let user = GooglePlayUserModel(store: member)

        XCTAssertEqual(user.email, "dev@acme.com")
        XCTAssertEqual(user.accessState, .accessGranted)
        XCTAssertEqual(user.grants.first?.appLevelPermissions, ["CAN_MANAGE_TRACK_APKS", "CAN_REPLY_TO_REVIEWS"])
    }

    func testReleaseOpensTheCachedVersionElseTheVersionList() async throws {
        let storage = MockPersistentStorable()
        let account = F.account()
        let resolver = StoresLinkResolver(storage: storage)
        let app = F.app("1")
        let release = F.release("v1", app: "1")

        let fallback = await resolver.route(for: release, app: app, account: account)
        XCTAssertEqual(fallback, .versionList(appId: "1", platform: .ios, account: account))

        let version = AppStoreVersionModel(id: "v1", platform: .ios, appStoreState: .readyForSale, versionString: "1.0", appId: "1")
        try await storage.save(version, id: "version.v1")
        guard case .versionDetail(let cached, _) = await resolver.route(for: release, app: app, account: account) else { return XCTFail() }
        XCTAssertEqual(cached.id, "v1")
    }

    func testPlayReleaseOpensTheTracksWithoutACachedTrack() async {
        let resolver = StoresLinkResolver(storage: MockPersistentStorable())
        let app = F.app("com.acme.app", provider: .googlePlay)
        var release = F.release("com.acme.app/production/1", app: "com.acme.app", provider: .googlePlay)
        release.details = .googlePlay(StoreReleaseGooglePlayDetails(track: "production"))

        guard case .googlePlayTracks = await resolver.route(for: release, app: app, account: F.account(provider: .googlePlay)) else { return XCTFail() }
    }

    // MARK: - Release detail

    /// Regression: an App Store release opened the version screen ("Manage in
    /// App Store Connect"); it now opens the app's App Store Connect page, like
    /// `StoreLink.appStoreConnectPage` in the app detail.
    func testAppStoreReleaseOpensTheAppStoreConnectPage() async throws {
        let storage = MockPersistentStorable()
        let app = F.app("123", identifier: "com.acme.app")
        try await storage.save(AppModel(id: "123", name: "Legacy", bundleId: "com.acme.app", accountId: F.accountId, iconUrl: "https://icon"), id: app.id)
        // A cached version must not win over the app page.
        try await storage.save(AppStoreVersionModel(id: "v1", platform: .ios, appStoreState: .readyForSale, versionString: "1.0", appId: "123"), id: "version.v1")
        var rules = AccountRules.allPermissions
        rules.version = []
        let account = F.account(rules: rules)
        let sut = StoreReleaseDetailViewModel(release: F.release("v1", app: "123"), app: app, account: account, storage: storage)

        XCTAssertEqual(sut.uiState.manageTitle, StoreLink.appStoreConnectPage.title)
        XCTAssertEqual(sut.uiState.manageTitle, "App Store Connect Page")
        XCTAssertEqual(sut.uiState.manageIcon, StoreLink.appStoreConnectPage.icon)
        XCTAssertEqual(sut.uiState.manageButton, .storePage)
        XCTAssertTrue(sut.uiState.canManage, "The app page is offered to every App Store account, like the app detail")

        guard case .appDetail(let model, let routed) = await sut.manageRoute() else { return XCTFail("Expected the App Store Connect page") }
        XCTAssertEqual(model.id, "123")
        XCTAssertEqual(model.iconUrl, "https://icon", "The stored AppModel, with its enrichment")
        XCTAssertEqual(routed, account)
    }

    func testPlayReleaseStillOpensTheGooglePlayReleaseScreen() async {
        let app = F.app("com.acme.app", provider: .googlePlay)
        var release = F.release("com.acme.app/production/1", app: "com.acme.app", provider: .googlePlay)
        release.details = .googlePlay(StoreReleaseGooglePlayDetails(track: "production"))
        let account = F.account(provider: .googlePlay)
        let sut = StoreReleaseDetailViewModel(release: release, app: app, account: account, storage: MockPersistentStorable())

        XCTAssertEqual(sut.uiState.manageTitle, "Manage in Google Play")
        XCTAssertEqual(sut.uiState.manageIcon, "arrow.up.forward.app")
        XCTAssertEqual(sut.uiState.manageButton, .manageRelease)
        XCTAssertTrue(sut.uiState.canManage)
        guard case .googlePlayTracks(let item, _) = await sut.manageRoute() else { return XCTFail("Expected the Google Play screens") }
        XCTAssertEqual(item.packageName, "com.acme.app")

        var rules = AccountRules.allPermissions
        rules.version = []
        let restricted = StoreReleaseDetailViewModel(release: release, app: app, account: F.account(provider: .googlePlay, rules: rules), storage: MockPersistentStorable())
        XCTAssertFalse(restricted.uiState.canManage, "Google Play's release screen still needs the version rule")
    }

    // MARK: - Fake data normalization (contract mapping)

    func testFakeStatusMappingFollowsTheContract() {
        XCTAssertEqual(FakeStoresSync.appStoreStatus("PREPARE_FOR_SUBMISSION", phasedState: nil), .draft)
        XCTAssertEqual(FakeStoresSync.appStoreStatus("WAITING_FOR_REVIEW", phasedState: nil), .inReview)
        XCTAssertEqual(FakeStoresSync.appStoreStatus("READY_FOR_SALE", phasedState: "ACTIVE"), .rollingOut)
        XCTAssertEqual(FakeStoresSync.appStoreStatus("READY_FOR_SALE", phasedState: "PAUSED"), .halted)
        XCTAssertEqual(FakeStoresSync.appStoreStatus("READY_FOR_SALE", phasedState: "COMPLETE"), .live)
        XCTAssertEqual(FakeStoresSync.appStoreStatus("SOMETHING_NEW", phasedState: nil), .unknown)
        XCTAssertEqual(FakeStoresSync.playStatus(lifecycle: "RELEASE_LIFECYCLE_STATE_PUBLISHED", status: "inProgress"), .rollingOut)
        XCTAssertEqual(FakeStoresSync.playStatus(lifecycle: nil, status: "draft"), .draft)
        XCTAssertEqual(FakeStoresSync.playStatus(lifecycle: "RELEASE_LIFECYCLE_STATE_IN_REVIEW", status: "completed"), .inReview)
        XCTAssertEqual(FakeStoresSync.playChannel("beta"), .testing(level: .open, name: "beta"))
        XCTAssertEqual(FakeStoresSync.playChannel("wear:production"), .production)
        XCTAssertEqual(FakeStoresSync.playChannel("qa-team"), .testing(level: .closed, name: "qa-team"))
        XCTAssertEqual(FakeStoresSync.playPlatform("wear:beta"), .wearOS)
        XCTAssertEqual(FakeStoresSync.playPlatform("tv:internal"), .androidTv)
    }

    // MARK: - Presentation

    func testStatusUrgencyOrder() {
        let sorted = ReleaseStatus.allCases.sorted { $0.urgency < $1.urgency }
        XCTAssertEqual(sorted.first, .rejected)
        XCTAssertEqual(Set(ReleaseStatus.allCases.map(\.urgency)).count, ReleaseStatus.allCases.count)
    }

    func testLegacyAppStoreStateMapsToTheNormalizedStatus() {
        XCTAssertEqual(ReleaseStatus(appStoreState: .readyForSale), .live)
        XCTAssertEqual(ReleaseStatus(appStoreState: .inReview), .inReview)
        XCTAssertEqual(ReleaseStatus(appStoreState: .rejected), .rejected)
    }
}
