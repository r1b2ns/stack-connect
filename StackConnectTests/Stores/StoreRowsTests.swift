import XCTest
import SwiftUI
import StackProtocols
@testable import StackConnect

/// The Stores rows and headers match the per-store screens: the app icon,
/// one status line per platform / track, the phased-release line, the Play
/// release naming, localized track names and one color per state.
@MainActor
final class StoreRowsTests: XCTestCase {

    private typealias F = StoresFixtures

    private var storage: MockPersistentStorable!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
    }

    override func tearDown() async throws {
        storage = nil
        try await super.tearDown()
    }

    private func makeList(account: AccountModel) -> StoreAppListViewModel {
        StoreAppListViewModel(
            account: account,
            storage: storage,
            keychain: MockKeyStorable(),
            analytics: MockAnalyticsTracker(),
            syncFactory: MockStoresSyncFactory(sync: MockStoresSync()),
            statusProvider: MockAccountStatusProvider(),
            reloadWidgets: {}
        )
    }

    private func playRelease(_ externalId: String, app: String, track: String, level: TestingLevel? = nil, status: ReleaseStatus = .live, name: String?, codes: [String]) -> StoreRelease {
        var release = F.release(externalId, app: app, status: status, channel: level.map { .testing(level: $0, name: track) } ?? .production, provider: .googlePlay)
        release.versionName = name
        release.buildNumbers = codes
        release.platform = .android
        return release
    }

    // MARK: - B1 Detail header icon

    func testDetailHeaderUsesTheAppIcon() async throws {
        let app = F.app("1")
        try await storage.save(AppModel(id: "1", name: "A", bundleId: app.identifier, accountId: F.accountId, iconUrl: "https://example.com/icon.png"), id: app.id)
        let sut = StoreAppDetailViewModel(app: app, account: F.account(), storage: storage, analytics: MockAnalyticsTracker(), reloadWidgets: {})

        await sut.load()

        XCTAssertEqual(sut.uiState.iconURL, URL(string: "https://example.com/icon.png"))
    }

    func testPlayDetailHeaderUsesTheCachedStoreIcon() async throws {
        let app = F.app("com.acme", identifier: "com.acme", provider: .googlePlay)
        var item = GooglePlayAppItem(id: "com.acme", packageName: "com.acme", title: "Acme", isManuallyAdded: false)
        item.iconUrl = "https://example.com/play.png"
        try await storage.save([item], id: GooglePlayAppItem.cacheKey(accountId: F.accountId))
        let sut = StoreAppDetailViewModel(app: app, account: F.account(provider: .googlePlay), storage: storage, analytics: MockAnalyticsTracker(), reloadWidgets: {})

        await sut.load()

        XCTAssertEqual(sut.uiState.iconURL, URL(string: "https://example.com/play.png"))
    }

    // MARK: - B2 / B3 Google Play rows

    func testPlayRowWithoutCachedStatusShowsTheIdentifier() async throws {
        let account = F.account(provider: .googlePlay)
        let app = F.app("com.acme", identifier: "com.acme", provider: .googlePlay)
        try await NormalizedStore(storage: storage).replace([app], for: account.id)
        let sut = makeList(account: account)

        await sut.loadCache()

        XCTAssertEqual(sut.uiState.summaries[app.id]?.lines, [], "No status: the row shows the identifier")
    }

    func testPlayRowShowsTheListsCachedStatusBeforeTheReleasesScreenOpens() async throws {
        let account = F.account(provider: .googlePlay)
        let app = F.app("com.acme", identifier: "com.acme", provider: .googlePlay)
        try await NormalizedStore(storage: storage).replace([app], for: account.id)
        let cache = GooglePlayReleaseSummariesCache(accountId: account.id, packageName: "com.acme", summaries: [
            GooglePlayReleaseSummaryModel(track: "production", name: "4.2.0 (4210)", lifecycleState: .inReview, versionCodes: ["4210"])
        ], fetchedAt: nil)
        await GooglePlayAppCacheStore<GooglePlayReleaseSummariesCache>(storage: storage, accountId: account.id, packageName: "com.acme").save(cache)
        let sut = makeList(account: account)

        await sut.loadCache()

        let line = try XCTUnwrap(sut.uiState.summaries[app.id]?.lines.first)
        XCTAssertEqual(line.text, GooglePlayTrackStatusLine(track: "production", lifecycleState: .inReview, versionName: nil).text)
        XCTAssertEqual(line.detail, "4.2.0")
        XCTAssertEqual(line.platform, .android)
        XCTAssertEqual(line.tone, .googlePlay(.inReview))
    }

    func testPlayRowFormatsTheVersionLikeThePlayList() async throws {
        let account = F.account(provider: .googlePlay)
        let app = F.app("com.acme", identifier: "com.acme", provider: .googlePlay)
        try await NormalizedStore(storage: storage).replace([app], for: account.id)
        try await NormalizedStore(storage: storage).replace([
            playRelease("p", app: "com.acme", track: "production", name: "1.9.0 (190)", codes: ["190"]),
            playRelease("i", app: "com.acme", track: "internal", level: .internal, status: .inReview, name: "2.0.0 (200)", codes: ["200"])
        ], for: account.id)
        let sut = makeList(account: account)

        await sut.loadCache()

        let lines = try XCTUnwrap(sut.uiState.summaries[app.id]?.lines)
        XCTAssertEqual(lines.map(\.detail), ["1.9.0", "2.0.0"], "Never \"1.9.0 (190)\" nested in parentheses")
        XCTAssertEqual(lines.first?.text, StoreAppRowLines.trackText(channel: String(localized: "Production"), status: ReleaseStatus.live.displayName))
        XCTAssertEqual(lines.last?.text, StoreAppRowLines.trackText(channel: String(localized: "Internal testing"), status: ReleaseStatus.inReview.displayName))
        XCTAssertEqual(sut.uiState.summaries[app.id]?.version, "1.9.0")
    }

    // MARK: - B4 Track names

    func testPlayTracksUseTheLocalizedTrackNames() {
        XCTAssertEqual(ReleaseChannel.testing(level: .internal, name: "internal").displayName, String(localized: "Internal testing"))
        XCTAssertEqual(ReleaseChannel.testing(level: .open, name: "beta").displayName, String(localized: "Open testing"))
        XCTAssertEqual(ReleaseChannel.testing(level: .closed, name: "alpha").displayName, String(localized: "Closed testing"))
        XCTAssertEqual(ReleaseChannel.testing(level: .closed, name: "city-partners").displayName, "city-partners", "A custom closed track keeps its name")
        XCTAssertEqual(ReleaseChannel.production.displayName, String(localized: "Production"))
    }

    // MARK: - B5 Colors

    func testEachStateHasTheColorItHasEverywhereElse() {
        XCTAssertEqual(ReleaseStatus.inReview.color, AppStoreState.inReview.color.swiftUIColor)
        XCTAssertEqual(ReleaseStatus.inReview.color, GooglePlayReleaseLifecycleState.inReview.color)
        XCTAssertEqual(ReleaseStatus.inReview.color, Color.orange)
        XCTAssertEqual(ReleaseStatus.live.color, AppStoreState.readyForSale.color.swiftUIColor)
        XCTAssertEqual(ReleaseStatus.approvedNotLive.color, GooglePlayReleaseLifecycleState.approvedNotPublished.color)
        XCTAssertEqual(ReleaseStatus.rejected.color, AppStoreState.rejected.color.swiftUIColor)
    }

    // MARK: - B6 App Store rows

    func testAppStoreRowHasOneLinePerPlatformAndThePhasedLine() async throws {
        let app = F.app("1")
        try await NormalizedStore(storage: storage).replace([app], for: F.accountId)
        let model = AppModel(
            id: "1", name: "Ledger Pocket", bundleId: app.identifier, accountId: F.accountId,
            platformVersions: [
                AppPlatformVersion(platform: "MAC_OS", appStoreState: .readyForSale, versionString: "3.1", id: "v-mac"),
                AppPlatformVersion(platform: "IOS", appStoreState: .inReview, versionString: "3.2", id: "v-ios")
            ]
        )
        try await storage.save(model, id: app.id)
        try await storage.save(PhasedReleaseModel(id: "p", state: .active, currentDayNumber: 3), id: "phased.v-mac")
        let sut = makeList(account: F.account())

        await sut.loadCache()

        let lines = try XCTUnwrap(sut.uiState.summaries[app.id]?.lines)
        XCTAssertEqual(lines.map(\.platform), [.ios, .macOS], "iOS first, as the App Store list")
        XCTAssertEqual(lines[0].text, AppStoreState.inReview.displayName)
        XCTAssertEqual(lines[0].detail, "3.2")
        XCTAssertEqual(lines[1].text, String(localized: "Phased release: 3 of 7 days"))
        XCTAssertEqual(lines[1].tone, .phased(isPaused: false))
    }

    func testAppStoreRowFromRecordsHasOneLinePerPlatform() {
        var ios = F.release("v-ios", app: "1", status: .inReview)
        ios.versionName = "3.2"
        var mac = F.release("v-mac", app: "1", status: .rollingOut)
        mac.platform = .macOS
        mac.rollout = Rollout(fraction: 0.1, isPaused: true, phase: 4)

        let lines = StoreAppRowLines.appStore(releases: [mac, ios])

        XCTAssertEqual(lines.map(\.platform), [.ios, .macOS])
        XCTAssertEqual(lines[0].tone, .release(.inReview))
        XCTAssertEqual(lines[1].text, String(localized: "Phased release: 4 of 7 days"))
        XCTAssertEqual(lines[1].tone, .phased(isPaused: true))
    }

    func testFavoriteStarTogglesFromTheRow() async throws {
        let app = F.app("1")
        try await NormalizedStore(storage: storage).replace([app], for: F.accountId)
        let sut = makeList(account: F.account())
        await sut.loadCache()

        await sut.toggleFavorite(app)

        XCTAssertTrue(sut.uiState.isFavorite(app))
    }
}
