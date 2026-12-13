import XCTest
import StackProtocols
@testable import StackConnect

/// The Google Play leg of the background sync (plan section 6, S1): edit-free
/// only (H2), scope filter, icons, release summaries, reviews saved next to the
/// App Store ones (H4) and the lightweight review rotation (H5).
final class GooglePlayAccountSyncTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var connection: MockGooglePlayAccountConnection!
    private var clock: LockedValue<Date>!
    private let account = AccountModel(name: "Play Team", providerType: .googlePlay)

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        connection = MockGooglePlayAccountConnection()
        clock = LockedValue(Date(timeIntervalSince1970: 1_790_000_000))
    }

    override func tearDown() async throws {
        storage = nil
        connection = nil
        clock = nil
        try await super.tearDown()
    }

    private func sync(_ account: AccountModel? = nil, mode: SyncMode = .full) async -> SyncChange {
        let clock = self.clock!
        return await GooglePlayAccountSync(
            account: account ?? self.account, connection: connection, storage: storage, mode: mode, now: { clock.value }
        ).run()
    }

    private func cachedList(_ accountId: String? = nil) async throws -> [GooglePlayAppItem]? {
        try await storage.fetch([GooglePlayAppItem].self, id: GooglePlayAppItem.cacheKey(accountId: accountId ?? account.id))
    }

    // MARK: - No edit (H2)

    func testSyncNeverMakesAnEditBasedCall() async {
        connection.fetchAppsHandler = { [playApp("com.a"), playApp("com.b")] }
        connection.fetchReleaseSummariesHandler = { _, track in
            track == "production" ? [GooglePlayReleaseSummaryModel(track: track, name: "1.0", lifecycleState: .inReview, versionCodes: ["1"])] : []
        }

        _ = await sync(mode: .full)
        _ = await sync(mode: .lightweight)

        XCTAssertEqual(connection.editBasedReadCount, 0)
        XCTAssertTrue(connection.bundlesRequests.isEmpty)
        XCTAssertTrue(connection.releaseChanges.isEmpty)
        XCTAssertEqual(connection.fetchAppsCallCount, 2)
    }

    // MARK: - Apps

    func testSyncMergesAppsKeepsManualOnesAndFillsMissingIcons() async throws {
        let manual = GooglePlayAppItem(id: "com.manual", packageName: "com.manual", title: nil, isManuallyAdded: true)
        try await storage.save([manual], id: GooglePlayAppItem.cacheKey(accountId: account.id))
        connection.fetchAppsHandler = { [playApp("com.a", name: "Alpha")] }
        connection.fetchIconUrlHandler = { "https://play-lh.example/\($0)=s512" }

        _ = await sync()

        let list = try await cachedList()
        XCTAssertEqual(list?.map(\.packageName), ["com.a", "com.manual"])
        XCTAssertEqual(list?.first?.iconUrl, "https://play-lh.example/com.a=s512")
        let metadata = try await storage.fetch(SyncMetadata.self, id: "sync.account.\(account.id)")
        XCTAssertEqual(metadata?.appsSynced, 2)
        XCTAssertNil(metadata?.lastError)
    }

    func testSyncKeepsOnlyAppsInScope() async throws {
        let scoped = AccountModel(name: "Imported", providerType: .googlePlay, rules: .allPermissions,
                                  origin: .imported, appsBundles: ["com.shared"])
        connection.fetchAppsHandler = { [playApp("com.shared"), playApp("com.private")] }

        _ = await sync(scoped)

        let list = try await cachedList(scoped.id)
        XCTAssertEqual(list?.map(\.packageName), ["com.shared"])
        XCTAssertFalse(connection.releaseSummaryRequests.contains { $0.packageName == "com.private" })
        XCTAssertFalse(connection.reviewsPageRequests.contains { $0.packageName == "com.private" })
    }

    func testFailedListingRecordsErrorAndKeepsTheCachedList() async throws {
        let cached = [GooglePlayAppItem(id: "com.a", packageName: "com.a", title: "A", isManuallyAdded: false)]
        try await storage.save(cached, id: GooglePlayAppItem.cacheKey(accountId: account.id))
        connection.fetchAppsHandler = { throw URLError(.timedOut) }

        _ = await sync()

        let list = try await cachedList()
        XCTAssertEqual(list, cached)
        let metadata = try await storage.fetch(SyncMetadata.self, id: "sync.account.\(account.id)")
        XCTAssertNotNil(metadata?.lastError)
        XCTAssertTrue(connection.reviewsPageRequests.isEmpty)
    }

    // MARK: - Release summaries

    func testSyncCachesReleaseSummariesOfEveryStandardTrack() async throws {
        connection.fetchAppsHandler = { [playApp("com.a")] }
        connection.fetchReleaseSummariesHandler = { _, track in
            track == "production" ? [GooglePlayReleaseSummaryModel(track: track, name: "2.0", lifecycleState: .approvedNotPublished, versionCodes: ["20"])] : []
        }

        _ = await sync()

        XCTAssertEqual(Set(connection.releaseSummaryRequests.map(\.track)), Set(GooglePlayAppListSync.standardTracks))
        XCTAssertLessThanOrEqual(connection.maxSummaryFetchesInFlight, GooglePlayAccountSync.maxConcurrentSummaryFetches)
        let cache = try await storage.fetch(
            GooglePlayReleaseSummariesCache.self,
            id: GooglePlayReleaseSummariesCache.cacheKey(accountId: account.id, packageName: "com.a")
        )
        XCTAssertEqual(cache?.summaries.map(\.lifecycleState), [.approvedNotPublished])
    }

    func testSummariesAreSkippedWithoutTheVersionRule() async {
        let noVersion = AccountModel(name: "Imported", providerType: .googlePlay,
                                     rules: AccountRules(apps: AccountPermission.allCases, review: [.view]), origin: .imported)
        connection.fetchAppsHandler = { [playApp("com.a")] }

        _ = await sync(noVersion)

        XCTAssertTrue(connection.releaseSummaryRequests.isEmpty)
        XCTAssertEqual(connection.reviewsPageRequests.count, 1)
    }

    // MARK: - Status changes (H8)

    func testLifecycleChangesBecomeNeutralStatusChangesAfterTheFirstSync() async {
        connection.fetchAppsHandler = { [playApp("com.a", name: "Alpha")] }
        let state = LockedValue<GooglePlayReleaseLifecycleState>(.inReview)
        connection.fetchReleaseSummariesHandler = { _, track in
            track == "production" ? [GooglePlayReleaseSummaryModel(track: track, name: "2.8.1 (2811)", lifecycleState: state.value, versionCodes: ["2811"])] : []
        }

        let first = await sync()
        XCTAssertTrue(first.statusChanges.isEmpty, "The first sync has nothing to compare with")

        // Each run past the automatic refresh interval.
        clock.value += GooglePlayReleaseSummariesRefresher.minimumAutomaticInterval + 60
        let unchanged = await sync()
        XCTAssertTrue(unchanged.statusChanges.isEmpty)

        state.value = .approvedNotPublished
        clock.value += GooglePlayReleaseSummariesRefresher.minimumAutomaticInterval + 60
        let changed = await sync()
        XCTAssertEqual(changed.statusChanges.count, 1)
        XCTAssertEqual(changed.statusChanges.first?.appId, "com.a")
        XCTAssertEqual(changed.statusChanges.first?.appName, "Alpha")
        // Same localized status line as `SyncChange.StatusLabel(googlePlay:)`, so it holds in any locale.
        let line = String(localized: "\(GooglePlayTrackKind(track: "production").displayName) · \(GooglePlayReleaseLifecycleState.approvedNotPublished.displayName)")
        XCTAssertEqual(changed.statusChanges.first?.status.text, "\(line) (2.8.1)")
        XCTAssertEqual(changed.statusChanges.first?.status.color, .yellow)
    }

    // MARK: - First-seen versionCodes (Today deliveries)

    func testSyncRecordsWhenEachVersionCodeFirstAppearedOnItsTrack() async throws {
        connection.fetchAppsHandler = { [playApp("com.a")] }
        let codes = LockedValue<[String]>(["2040"])
        connection.fetchReleaseSummariesHandler = { _, track in
            track == "internal" ? [GooglePlayReleaseSummaryModel(track: track, name: "3.6.0 (\(codes.value[0]))", lifecycleState: .published,
                                                                 versionCodes: codes.value)] : []
        }
        let firstCheck = clock.value

        _ = await sync()
        let id = GooglePlayVersionCodesSeenCache.cacheKey(accountId: account.id, packageName: "com.a")
        let baseline = try await storage.fetch(GooglePlayVersionCodesSeenCache.self, id: id)
        XCTAssertEqual(baseline?.tracks["internal"]?.map(\.versionCode), ["2040"])
        XCTAssertEqual(baseline?.tracks["internal"]?.first?.isBaseline, true, "already there at the first record: not news")
        XCTAssertTrue(baseline?.newSightings.isEmpty ?? false)

        codes.value = ["2041"]
        clock.value += GooglePlayReleaseSummariesRefresher.minimumAutomaticInterval + 60
        let secondCheck = clock.value
        _ = await sync()

        let record = try await storage.fetch(GooglePlayVersionCodesSeenCache.self, id: id)
        let new = try XCTUnwrap(record?.newSightings.first)
        XCTAssertEqual(new.track, "internal")
        XCTAssertEqual(new.sighting.versionCode, "2041")
        XCTAssertEqual(new.sighting.firstSeenAt, secondCheck)
        XCTAssertEqual(new.sighting.notSeenAt, firstCheck, "absent at the previous check")
        XCTAssertEqual(new.sighting.versionName, "3.6.0")
        XCTAssertEqual(record?.lastCheckedAt, secondCheck)
    }

    // MARK: - Google Play quota

    func testSyncStopsAtTheFirstQuotaHitAndStartsTheCooldown() async throws {
        connection.fetchAppsHandler = { (0..<5).map { playApp("com.app\($0)") } }
        connection.fetchReleaseSummariesHandler = { packageName, track in
            throw FakeCoreError.playQuotaExceeded(request: "GET applications/\(packageName)/tracks/\(track)/releases")
        }

        let change = await sync()

        XCTAssertLessThanOrEqual(connection.releaseSummaryRequests.count, GooglePlayAccountSync.maxConcurrentSummaryFetches,
                                 "Nothing is started after the first hit")
        XCTAssertTrue(change.statusChanges.isEmpty)
        let cooldown = try await storage.fetch(GooglePlayQuotaCooldown.self, id: GooglePlayQuotaCooldown.storageId(accountId: account.id))
        XCTAssertEqual(cooldown?.until, clock.value.addingTimeInterval(GooglePlayReleaseSummariesRefresher.minimumCooldown))
        let metadata = try await storage.fetch(SyncMetadata.self, id: "sync.account.\(account.id)")
        XCTAssertNil(metadata?.lastError, "A quota on the release status doesn't fail the account")
        XCTAssertEqual(connection.reviewsPageRequests.count, 5, "Reviews still sync")
    }

    func testSyncAsksNoReleaseSummaryDuringACooldownButStillSyncsTheRest() async throws {
        let cooldown = GooglePlayQuotaCooldown(accountId: account.id, until: clock.value.addingTimeInterval(300), recordedAt: clock.value)
        try await storage.save(cooldown, id: GooglePlayQuotaCooldown.storageId(accountId: account.id))
        connection.fetchAppsHandler = { [playApp("com.a")] }

        _ = await sync()

        XCTAssertTrue(connection.releaseSummaryRequests.isEmpty)
        XCTAssertEqual(connection.fetchAppsCallCount, 1)
        XCTAssertEqual(connection.reviewsPageRequests.count, 1)

        clock.value += 301
        _ = await sync(mode: .lightweight)
        XCTAssertEqual(connection.releaseSummaryRequests.count, GooglePlayAppListSync.standardTracks.count, "Asked again once it ended")
        let remaining = try await storage.fetch(GooglePlayQuotaCooldown.self, id: GooglePlayQuotaCooldown.storageId(accountId: account.id))
        XCTAssertNil(remaining, "An ended cooldown is removed")
    }

    func testSyncSkipsAppsRefreshedLessThanTheMinimumIntervalAgo() async {
        connection.fetchAppsHandler = { [playApp("com.a")] }

        _ = await sync()
        let firstRun = connection.releaseSummaryRequests.count
        clock.value += GooglePlayReleaseSummariesRefresher.minimumAutomaticInterval - 60
        _ = await sync()

        XCTAssertEqual(firstRun, GooglePlayAppListSync.standardTracks.count)
        XCTAssertEqual(connection.releaseSummaryRequests.count, firstRun, "Refreshed too recently: not asked again")
    }

    func testAppStoreStatusLabelUsesTheStateName() {
        let label = SyncChange.StatusLabel(appStore: .readyForSale)
        XCTAssertEqual(label.text, AppStoreState.readyForSale.displayName)
        XCTAssertEqual(label.color, .green)
    }

    // MARK: - Reviews (H4)

    func testReviewsAreSavedAsCustomerReviewsKeyedByPackage() async throws {
        connection.fetchAppsHandler = { [playApp("com.a", name: "Alpha")] }
        connection.fetchReviewsPageHandler = { request in
            CustomerReviewsPageModel(reviews: [
                CustomerReviewModel(id: "\(request.packageName)/r1", rating: 4, body: "Nice", createdDate: Date())
            ], nextPageToken: nil)
        }

        let change = await sync()

        let stored = try await storage.fetch(CustomerReviewModel.self, id: "review.com.a.com.a/r1")
        XCTAssertEqual(stored?.appId, "com.a")
        XCTAssertEqual(change.newReviews.map(\.reviewId), ["com.a/r1"])
        XCTAssertEqual(change.newReviews.first?.appName, "Alpha")
        XCTAssertEqual(connection.reviewsPageRequests.first?.limit, 10)

        // Already stored: not new on the next run.
        let second = await sync()
        XCTAssertTrue(second.newReviews.isEmpty)
    }

    // MARK: - Quota rotation (H5)

    func testLightweightSyncReadsAtMostTwentyAppsPerRunAndRotates() async {
        let packages = (0..<25).map { String(format: "com.app%02d", $0) }
        connection.fetchAppsHandler = { packages.map { playApp($0) } }

        _ = await sync(mode: .lightweight)
        let firstRun = connection.reviewsPageRequests.map(\.packageName)
        XCTAssertEqual(Set(firstRun), Set(packages.prefix(20)))
        XCTAssertEqual(connection.reviewsPageRequests.first?.limit, 10, "The newest page of 10, as in a full run")

        _ = await sync(mode: .lightweight)
        let secondRun = connection.reviewsPageRequests.dropFirst(20).map(\.packageName)
        XCTAssertEqual(Set(secondRun), Set(packages.suffix(5) + packages.prefix(15)))
    }

    func testFullSyncReadsEveryApp() async {
        let packages = (0..<25).map { "com.app\($0)" }
        connection.fetchAppsHandler = { packages.map { playApp($0) } }

        _ = await sync(mode: .full)

        XCTAssertEqual(Set(connection.reviewsPageRequests.map(\.packageName)), Set(packages))
    }

    func testRotationBatchWrapsAround() {
        let packages = ["a", "b", "c", "d", "e"]
        XCTAssertEqual(GooglePlayReviewRotation.batch(packages, cursor: 0, limit: 3).batch, ["a", "b", "c"])
        XCTAssertEqual(GooglePlayReviewRotation.batch(packages, cursor: 3, limit: 3).batch, ["d", "e", "a"])
        XCTAssertEqual(GooglePlayReviewRotation.batch(packages, cursor: 3, limit: 3).nextCursor, 1)
        XCTAssertEqual(GooglePlayReviewRotation.batch(packages, cursor: 9, limit: 10).batch, packages)
        XCTAssertTrue(GooglePlayReviewRotation.batch([], cursor: 2, limit: 3).batch.isEmpty)
    }
}

private func playApp(_ packageName: String, name: String? = nil) -> StackProtocols.AppInfo {
    StackProtocols.AppInfo(id: packageName, name: name ?? packageName, bundleId: packageName, platform: "ANDROID")
}

/// A value shared with `@Sendable` mock handlers.
private final class LockedValue<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: Value
    init(_ value: Value) { _value = value }
    var value: Value {
        get { lock.withLock { _value } }
        set { lock.withLock { _value = newValue } }
    }
}
