import XCTest
@testable import StackConnect

/// Release radar (plan `now-tab.md` §6.2, D1): its rows from stored data,
/// their order, and where each one opens (§4.2).
@MainActor
final class NowReleaseRadarReaderTests: XCTestCase {

    private typealias F = TodayFixtures

    private var storage: MockPersistentStorable!
    private let asc = TodayFixtures.account("asc", provider: .apple)
    private let play = TodayFixtures.account("play", provider: .googlePlay)
    private let packageName = "com.northwind.trailhead"

    override func setUp() async throws {
        storage = MockPersistentStorable()
    }

    private var accounts: [String: AccountModel] { [asc.id: asc, play.id: play] }

    private func context() -> TodayContext { TodayContext(now: F.now, accounts: accounts) }

    // MARK: Fixtures

    private func app(
        _ id: String,
        name: String = "Orbit",
        state: AppStoreState,
        version: String = "2.6.1",
        versionId: String? = "v1",
        minutesAgo: Double = 10
    ) -> AppModel {
        AppModel(id: id, name: name, bundleId: "com.northwind.\(id)", platform: "IOS", accountId: asc.id,
                 appStoreState: state, versionString: version,
                 lastModifiedDate: F.now.addingTimeInterval(-minutesAgo * 60),
                 platformVersions: [AppPlatformVersion(platform: "IOS", appStoreState: state, versionString: version, id: versionId)])
    }

    private func playSource(summaries: [GooglePlayReleaseSummaryModel], tracks: [GooglePlayTrackModel]?) -> GooglePlayDashboardSource {
        GooglePlayDashboardSource(
            account: play,
            app: GooglePlayAppItem(id: packageName, packageName: packageName, title: "Trailhead", isManuallyAdded: false),
            summaries: GooglePlayReleaseSummariesCache(accountId: play.id, packageName: packageName, summaries: summaries, fetchedAt: F.now),
            tracks: tracks.map { GooglePlayTracksCache(accountId: play.id, packageName: packageName, tracks: $0, fetchedAt: F.now) }
        )
    }

    private func summary(_ track: String, _ name: String, _ state: GooglePlayReleaseLifecycleState, _ code: String) -> GooglePlayReleaseSummaryModel {
        GooglePlayReleaseSummaryModel(track: track, name: name, lifecycleState: state, versionCodes: [code])
    }

    private func release(_ name: String, _ status: GooglePlayReleaseStatus, _ code: String, fraction: Double? = nil) -> GooglePlayReleaseModel {
        GooglePlayReleaseModel(name: name, status: status, versionCodes: [code], userFraction: fraction, releaseNotes: [], inAppUpdatePriority: nil)
    }

    private func rows(apps: [AppModel] = [], storedVersions: [String: AppStoreVersionModel] = [:],
                      googlePlay: [GooglePlayDashboardSource] = []) -> [NowWidgetRow] {
        NowReleaseRadarReader.rows(apps: apps, phased: [:], storedVersions: storedVersions, accounts: accounts, googlePlay: googlePlay)
    }

    private func stage(_ row: NowWidgetRow) -> NowReleaseRadarItem.Stage? {
        guard case .release(let item) = row.content else { return nil }
        return item.stage
    }

    // MARK: App Store

    func testAppStoreVersionsShowTheirStageAndOpenTheirVersion() throws {
        let rows = rows(apps: [
            app("1", name: "Orbit", state: .inReview, versionId: "v-review"),
            app("2", name: "Kids", state: .waitingForReview, versionId: "v-wait", minutesAgo: 20),
            app("3", name: "Pro", state: .pendingDeveloperRelease, versionId: "v-ready")
        ])

        XCTAssertEqual(rows.compactMap(stage), [.inReview, .waitingForReview, .awaitingRelease])
        guard case .appStoreVersion(let version, let accountId) = rows[0].destination else {
            return XCTFail("Expected the version detail, got \(rows[0].destination)")
        }
        XCTAssertEqual(version.id, "v-review")
        XCTAssertEqual(version.appId, "1")
        XCTAssertEqual(version.versionString, "2.6.1")
        XCTAssertEqual(version.platform, .ios)
        XCTAssertEqual(accountId, "asc")
        XCTAssertEqual(rows.map(\.accountId), ["asc", "asc", "asc"], "The row's account (grouping by account)")
    }

    func testAStoredVersionIsOpenedAsStored() {
        let stored = AppStoreVersionModel(id: "v1", platform: .ios, appStoreState: .inReview, versionString: "2.6.1",
                                          copyright: "2026 Northwind", appId: "1")

        let rows = rows(apps: [app("1", state: .inReview)], storedVersions: ["v1": stored])

        XCTAssertEqual(rows.first?.destination, .appStoreVersion(stored, accountId: "asc"))
    }

    func testARejectedVersionComesFirstAndOpensTheAppsSubmissions() {
        let rows = rows(apps: [app("1", state: .inReview, minutesAgo: 1), app("2", name: "Pro", state: .rejected, minutesAgo: 90)])

        XCTAssertEqual(rows.compactMap(stage), [.rejected, .inReview])
        XCTAssertEqual(rows.first?.destination, .submissions(appId: "2", appName: "Pro", accountId: "asc"),
                       "No review submission is stored: the list it is in")
    }

    func testAVersionWithoutAnIdOpensTheAppDetail() {
        let rows = rows(apps: [app("1", state: .inReview, versionId: nil)])

        guard case .app(.appStore(let opened), let accountId, _)? = rows.first?.destination else {
            return XCTFail("Expected the app detail, got \(String(describing: rows.first?.destination))")
        }
        XCTAssertEqual(opened.id, "1")
        XCTAssertEqual(accountId, "asc")
    }

    func testAVersionOnSaleOrBeingPreparedIsNotOnTheRadar() {
        XCTAssertTrue(rows(apps: [app("1", state: .readyForSale), app("2", state: .prepareForSubmission)]).isEmpty)
    }

    // MARK: Google Play

    func testGooglePlayReleasesShowTheirStageAndTheVersionLiveOnEachTrack() {
        let source = playSource(
            summaries: [
                summary("production", "2.6.1", .published, "261"),
                summary("production", "2.6.0", .published, "260"),
                summary("beta", "2.7.0", .inReview, "270"),
                summary("alpha", "2.7.1", .notApproved, "271"),
                summary("internal", "2.8.0", .published, "280")
            ],
            tracks: [GooglePlayTrackModel(track: "production", releases: [release("2.6.1", .inProgress, "261", fraction: 0.2)])]
        )

        let rows = rows(googlePlay: [source])

        XCTAssertEqual(rows.compactMap(stage), [.rejected, .inReview, .rollout, .published],
                       "The production rollout is not repeated as live; one live version per track")
        guard case .release(let live) = rows.last?.content else { return XCTFail("Expected a release row") }
        XCTAssertEqual(live.entry.versionText, "2.8.0")
    }

    func testAGooglePlayReleaseOpensItsDetailWhenTheTracksCacheHoldsIt() {
        let rollout = release("2.6.1", .inProgress, "261", fraction: 0.2)
        let source = playSource(
            summaries: [summary("production", "2.6.1", .published, "261"), summary("beta", "2.7.0", .inReview, "270")],
            tracks: [GooglePlayTrackModel(track: "production", releases: [rollout])]
        )

        let rows = rows(googlePlay: [source])

        let rolloutRow = rows.first { stage($0) == .rollout }
        XCTAssertEqual(rolloutRow?.destination,
                       .googlePlayRelease(app: source.app, track: "production", release: rollout, accountId: "play"))
        let inReview = rows.first { stage($0) == .inReview }
        XCTAssertEqual(inReview?.destination, .googlePlayTracks(app: source.app, accountId: "play"),
                       "Not in the tracks cache: the app's tracks")
        XCTAssertEqual(rolloutRow?.accountId, "play", "The row's account (grouping by account)")
    }

    // MARK: Every row opens a screen

    func testEveryRowOpensAScreenAndIdsAreUnique() {
        let rows = rows(
            apps: [app("1", state: .inReview), app("2", name: "Pro", state: .rejected), app("3", state: .accepted, versionId: nil)],
            googlePlay: [playSource(summaries: [summary("production", "2.6.1", .published, "261"),
                                                summary("beta", "2.7.0", .approvedNotPublished, "270")], tracks: nil)]
        )

        XCTAssertEqual(rows.count, 5)
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
        for row in rows {
            XCTAssertNotEqual(row.destination, .none, row.id)
        }
    }

    // MARK: Storage

    func testTheReaderReadsStoredAppsAndGooglePlayCaches() async throws {
        try await storage.save(app("1", state: .inReview), id: "1")
        try await storage.save([GooglePlayAppItem(id: packageName, packageName: packageName, title: "Trailhead", isManuallyAdded: false)],
                               id: GooglePlayAppItem.cacheKey(accountId: play.id))
        let cache = GooglePlayReleaseSummariesCache(accountId: play.id, packageName: packageName,
                                                    summaries: [summary("production", "2.6.1", .inReview, "261")], fetchedAt: F.now)
        try await storage.save(cache, id: cache.cacheKey)

        let rows = await NowReleaseRadarReader(storage: storage).rows(context: context())

        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.compactMap(stage), [.inReview, .inReview])
    }

    func testWithoutStoreAccountsTheReaderReadsNothing() async throws {
        try await storage.save(app("1", state: .inReview), id: "1")

        let rows = await NowReleaseRadarReader(storage: storage).rows(context: TodayContext(now: F.now, accounts: [:]))

        XCTAssertTrue(rows.isEmpty)
    }
}
