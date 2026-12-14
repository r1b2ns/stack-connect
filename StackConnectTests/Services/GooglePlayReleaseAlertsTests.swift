import XCTest
import StackProtocols
@testable import StackConnect

// MARK: - Release summaries diffs

/// New releases and lifecycle changes between two release-summary reads
/// (`GooglePlayReleaseAlertDiff`), and their notification lines.
final class GooglePlayReleaseAlertDiffTests: XCTestCase {

    private let app = GooglePlayAppItem(id: "com.a", packageName: "com.a", title: "Alpha", isManuallyAdded: false)

    func testNewReleasesSkipTheAppsFirstSync() {
        let current = [summary("production", "4.2.0 (420)", .inReview, ["420"])]

        XCTAssertTrue(GooglePlayReleaseAlertDiff.newReleases(from: nil, to: current, app: app, accountId: "acc").isEmpty)
    }

    func testAReleaseNewOnItsTrackIsANewRelease() {
        let previous = [summary("production", "4.1.0 (410)", .published, ["410"])]
        let current = previous + [summary("production", "4.2.0 (420)", .draft, ["420"]),
                                  summary("beta", "4.1.0 (410)", .published, ["410"])]

        let alerts = GooglePlayReleaseAlertDiff.newReleases(from: previous, to: current, app: app, accountId: "acc")

        XCTAssertEqual(alerts.map(\.track), ["production", "beta"], "A promotion to another track is new on that track")
        XCTAssertEqual(alerts.first?.kind, .newRelease)
        XCTAssertEqual(alerts.first?.releaseName, "4.2.0")
        XCTAssertEqual(alerts.first?.appName, "Alpha")
        XCTAssertEqual(alerts.first?.packageName, "com.a")
        XCTAssertEqual(alerts.first?.text, "New release on Production: 4.2.0")
        XCTAssertEqual(alerts.last?.text, "New release on Open testing: 4.1.0")
    }

    func testAKnownReleaseIsNotNewEvenWithItsVersionCodesReordered() {
        let previous = [summary("production", "5.0", .inReview, ["501", "500"])]
        let current = [summary("production", "5.0", .published, ["500", "501"])]

        XCTAssertTrue(GooglePlayReleaseAlertDiff.newReleases(from: previous, to: current, app: app, accountId: "acc").isEmpty)
    }

    func testLifecycleChangesNameTheTrackAndTheRelease() {
        let states: [(GooglePlayReleaseLifecycleState, String)] = [
            (.inReview, "Production: 4.2.0 in review"),
            (.approvedNotPublished, "Production: 4.2.0 approved"),
            (.notApproved, "Production: 4.2.0 not approved"),
            (.published, "Production: 4.2.0 published")
        ]
        for (state, text) in states {
            let previous = [summary("production", "4.2.0 (420)", .notSentForReview, ["420"])]
            let current = [summary("production", "4.2.0 (420)", state, ["420"])]

            let alerts = GooglePlayReleaseAlertDiff.lifecycleChanges(from: previous, to: current, app: app, accountId: "acc")

            XCTAssertEqual(alerts.map(\.kind), [.lifecycle(state)])
            XCTAssertEqual(alerts.first?.text, text)
        }
    }

    func testLifecycleChangesSkipTheFirstSyncNewReleasesAndUnchangedOnes() {
        let previous = [summary("internal", "1.0", .published, ["1"])]
        let current = previous + [summary("internal", "1.1", .inReview, ["2"])]

        XCTAssertTrue(GooglePlayReleaseAlertDiff.lifecycleChanges(from: nil, to: current, app: app, accountId: "acc").isEmpty)
        XCTAssertTrue(GooglePlayReleaseAlertDiff.lifecycleChanges(from: previous, to: current, app: app, accountId: "acc").isEmpty)
    }

    func testTheModeFollowsTheFlagThenTheToggle() {
        XCTAssertEqual(GooglePlayReleaseAlertsMode.resolve(isGated: false, isToggleOn: false), .legacy)
        XCTAssertEqual(GooglePlayReleaseAlertsMode.resolve(isGated: true, isToggleOn: true), .on)
        XCTAssertEqual(GooglePlayReleaseAlertsMode.resolve(isGated: true, isToggleOn: false), .off)
    }
}

// MARK: - Rollout rules

/// Staged rollout changes between two track reads and when a read is worth
/// its Play edit (`GooglePlayRolloutRules`).
final class GooglePlayRolloutRulesTests: XCTestCase {

    private let app = GooglePlayAppItem(id: "com.a", packageName: "com.a", title: "Alpha", isManuallyAdded: false)
    private let now = Date(timeIntervalSince1970: 1_790_000_000)

    private func alerts(from old: GooglePlayRolloutRelease, to new: GooglePlayRolloutRelease) -> [GooglePlayReleaseAlert] {
        GooglePlayRolloutRules.alerts(from: snapshot([old]), to: [new], app: app, accountId: "acc")
    }

    func testAPercentageChangeIsNotified() {
        let found = alerts(from: rollout(.inProgress, 0.1), to: rollout(.inProgress, 0.5))

        XCTAssertEqual(found.map(\.kind), [.rolloutChanged(from: 0.1, to: 0.5)])
        XCTAssertEqual(found.first?.text, "Production rollout 10% → 50%: 4.2.0")
    }

    func testAHaltIsNotifiedWithItsPercentage() {
        let found = alerts(from: rollout(.inProgress, 0.2), to: rollout(.halted, 0.2))

        XCTAssertEqual(found.map(\.kind), [.rolloutHalted(fraction: 0.2)])
        XCTAssertEqual(found.first?.text, "Production rollout halted at 20%: 4.2.0")
    }

    func testAResumeIsNotified() {
        let found = alerts(from: rollout(.halted, 0.2), to: rollout(.inProgress, 0.2))

        XCTAssertEqual(found.map(\.kind), [.rolloutResumed(fraction: 0.2)])
        XCTAssertEqual(found.first?.text, "Production rollout resumed at 20%: 4.2.0")
    }

    func testACompletedRolloutIsNotifiedFromInProgressOrHalted() {
        XCTAssertEqual(alerts(from: rollout(.inProgress, 0.5), to: rollout(.completed, nil)).map(\.kind), [.rolloutCompleted])
        XCTAssertEqual(alerts(from: rollout(.halted, 0.5), to: rollout(.completed, nil)).map(\.kind), [.rolloutCompleted])
        XCTAssertEqual(alerts(from: rollout(.inProgress, 0.5), to: rollout(.completed, nil)).first?.text,
                       "Production rollout completed: 4.2.0")
    }

    func testNothingChangedIsNotNotified() {
        XCTAssertTrue(alerts(from: rollout(.inProgress, 0.5), to: rollout(.inProgress, 0.5)).isEmpty)
        XCTAssertTrue(alerts(from: rollout(.completed, nil), to: rollout(.completed, nil)).isEmpty)
        XCTAssertTrue(alerts(from: rollout(.halted, 0.2), to: rollout(.halted, 0.3)).isEmpty, "A halted rollout's percentage is not news")
        XCTAssertTrue(alerts(from: rollout(.draft, nil), to: rollout(.inProgress, 0.1)).isEmpty,
                      "A rollout that starts is the release's 'published' alert")
    }

    func testTheFirstSnapshotIsABaseline() {
        XCTAssertTrue(GooglePlayRolloutRules.alerts(from: nil, to: [rollout(.inProgress, 0.1)], app: app, accountId: "acc").isEmpty)
    }

    func testAReleaseNewToTheReadIsLeftToTheNewReleaseAlert() {
        let other = GooglePlayRolloutRelease(track: "production", versionCodes: ["430"], name: "4.3.0", status: .inProgress, userFraction: 0.1)

        XCTAssertTrue(GooglePlayRolloutRules.alerts(from: snapshot([rollout(.inProgress, 0.1)]), to: [other], app: app, accountId: "acc").isEmpty)
    }

    func testReadsOnlyAppsWithAPublishedReleaseAndARolloutToFollow() {
        let published = [summary("production", "4.2.0 (420)", .published, ["420"])]
        let unpublished = [summary("production", "4.2.0 (420)", .inReview, ["420"])]
        let old = now.addingTimeInterval(-GooglePlayRolloutRules.minimumReadInterval - 60)
        let recent = now.addingTimeInterval(-60)
        let ids = GooglePlayRolloutRules.publishedReleaseIds(of: published)

        XCTAssertFalse(GooglePlayRolloutRules.shouldRead(snapshot: nil, summaries: unpublished, at: now), "No published release: no rollout")
        XCTAssertTrue(GooglePlayRolloutRules.shouldRead(snapshot: nil, summaries: published, at: now), "First read: the baseline")
        XCTAssertFalse(GooglePlayRolloutRules.shouldRead(snapshot: snapshot([rollout(.inProgress, 0.1)], at: recent, published: ids),
                                                         summaries: published, at: now), "Read recently")
        XCTAssertTrue(GooglePlayRolloutRules.shouldRead(snapshot: snapshot([rollout(.inProgress, 0.1)], at: old, published: ids),
                                                        summaries: published, at: now), "A rollout in progress")
        XCTAssertTrue(GooglePlayRolloutRules.shouldRead(snapshot: snapshot([rollout(.halted, 0.1)], at: old, published: ids),
                                                        summaries: published, at: now), "A halted rollout")
        XCTAssertFalse(GooglePlayRolloutRules.shouldRead(snapshot: snapshot([rollout(.completed, nil)], at: old, published: ids),
                                                         summaries: published, at: now), "Completed, same published releases")
        XCTAssertTrue(GooglePlayRolloutRules.shouldRead(snapshot: snapshot([rollout(.completed, nil)], at: old, published: []),
                                                        summaries: published, at: now), "A newly published release may be staged")
    }

    // MARK: - Helpers

    private func rollout(_ status: GooglePlayReleaseStatus, _ fraction: Double?) -> GooglePlayRolloutRelease {
        GooglePlayRolloutRelease(track: "production", versionCodes: ["420"], name: "4.2.0 (420)", status: status, userFraction: fraction)
    }

    private func snapshot(_ releases: [GooglePlayRolloutRelease], at date: Date? = nil, published: [String] = []) -> GooglePlayRolloutSnapshot {
        GooglePlayRolloutSnapshot(accountId: "acc", packageName: "com.a", checkedAt: date ?? now, publishedReleaseIds: published,
                                  releases: releases)
    }
}

// MARK: - Notification content

/// One grouped notification per sync (`LocalNotificationService.releaseAlertsContent`).
final class GooglePlayReleaseAlertNotificationTests: XCTestCase {

    func testNoAlertNoNotification() {
        XCTAssertNil(LocalNotificationService.releaseAlertsContent([]))
    }

    func testOneAppIsTitledWithItsNameAndOpensIt() throws {
        let alerts = [alert("com.a", "Alpha", .newRelease), alert("com.a", "Alpha", .rolloutCompleted)]

        let content = try XCTUnwrap(LocalNotificationService.releaseAlertsContent(alerts))

        XCTAssertEqual(content.title, "Alpha")
        XCTAssertEqual(content.body, "New release on Production: 4.2.0\nProduction rollout completed: 4.2.0")
        XCTAssertEqual(content.deepLink, .app(accountId: "acc", appId: "com.a"))
    }

    func testSeveralAppsAreGroupedWithTheAppNamePerLine() throws {
        let alerts = [alert("com.a", "Alpha", .lifecycle(.inReview)),
                      alert("com.b", "Beta", .rolloutChanged(from: 0.1, to: 0.5)),
                      alert("com.c", "Gamma", .rolloutHalted(fraction: nil))]

        let content = try XCTUnwrap(LocalNotificationService.releaseAlertsContent(alerts))

        XCTAssertEqual(content.title, "3 Google Play release updates")
        XCTAssertEqual(content.body, """
            Alpha — Production: 4.2.0 in review
            Beta — Production rollout 10% → 50%: 4.2.0
            Gamma — Production rollout halted: 4.2.0
            """)
        XCTAssertEqual(content.deepLink, .home)
    }

    func testALongListIsCollapsed() throws {
        let alerts = (0..<7).map { alert("com.app\($0)", "App \($0)", .newRelease) }

        let content = try XCTUnwrap(LocalNotificationService.releaseAlertsContent(alerts))

        XCTAssertEqual(content.body.components(separatedBy: "\n").count, 6)
        XCTAssertTrue(content.body.hasSuffix("and 2 more"))
    }

    private func alert(_ package: String, _ name: String, _ kind: GooglePlayReleaseAlert.Kind) -> GooglePlayReleaseAlert {
        GooglePlayReleaseAlert(accountId: "acc", packageName: package, appName: name, track: "production", releaseName: "4.2.0", kind: kind)
    }
}

// MARK: - Sync leg

/// The release alerts of the Google Play sync leg (`GooglePlayAccountSync`):
/// what each mode notifies, and the bounded edit-based rollout read.
final class GooglePlayAccountSyncReleaseAlertsTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var connection: MockGooglePlayAccountConnection!
    private var clock: SharedValue<Date>!
    private let account = AccountModel(name: "Play Team", providerType: .googlePlay)

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        connection = MockGooglePlayAccountConnection()
        clock = SharedValue(Date(timeIntervalSince1970: 1_790_000_000))
        connection.fetchAppsHandler = { [StackProtocols.AppInfo(id: "com.a", name: "Alpha", bundleId: "com.a", platform: "ANDROID")] }
    }

    override func tearDown() async throws {
        storage = nil
        connection = nil
        clock = nil
        try await super.tearDown()
    }

    private func sync(_ releaseAlerts: GooglePlayReleaseAlertsMode, mode: SyncMode = .lightweight, readsRollouts: Bool = true) async -> SyncChange {
        let clock = self.clock!
        return await GooglePlayAccountSync(
            account: account, connection: connection, storage: storage, mode: mode,
            releaseAlerts: releaseAlerts, rolloutReader: readsRollouts ? connection : nil, now: { clock.value }
        ).run()
    }

    /// Past both the summaries' and the rollouts' minimum intervals.
    private func advance() {
        clock.value += max(GooglePlayReleaseSummariesRefresher.minimumAutomaticInterval, GooglePlayRolloutRules.minimumReadInterval) + 60
    }

    private func serveSummaries(_ summaries: SharedValue<[GooglePlayReleaseSummaryModel]>) {
        connection.fetchReleaseSummariesHandler = { _, track in summaries.value.filter { $0.track == track } }
    }

    func testOnNotifiesNewReleasesAndLifecycleChangesAsReleaseAlerts() async {
        let summaries = SharedValue([summary("production", "4.1.0 (410)", .inReview, ["410"])])
        serveSummaries(summaries)

        let first = await sync(.on, readsRollouts: false)
        XCTAssertTrue(first.releaseAlerts.isEmpty, "The first sync is a baseline")

        // On a track known to hold a release: between two full discoveries the
        // refresher asks only those (`GooglePlayReleaseSummariesRefresher`).
        summaries.value = [summary("production", "4.1.0 (410)", .published, ["410"]),
                           summary("production", "4.2.0 (420)", .draft, ["420"])]
        advance()
        let second = await sync(.on, readsRollouts: false)

        XCTAssertTrue(second.statusChanges.isEmpty, "With the flag ON, Play changes leave the status notification")
        XCTAssertEqual(Set(second.releaseAlerts.map(\.text)), ["New release on Production: 4.2.0", "Production: 4.1.0 published"])
    }

    func testLegacyKeepsTheLifecycleStatusChangesAndNothingElse() async {
        let summaries = SharedValue([summary("production", "4.1.0 (410)", .inReview, ["410"])])
        serveSummaries(summaries)
        _ = await sync(.legacy)

        summaries.value = [summary("production", "4.1.0 (410)", .published, ["410"]), summary("beta", "4.2.0", .draft, ["420"])]
        advance()
        let change = await sync(.legacy)

        XCTAssertEqual(change.statusChanges.count, 1)
        XCTAssertTrue(change.releaseAlerts.isEmpty)
        XCTAssertTrue(connection.tracksRequests.isEmpty, "No edit-based read without the alerts ON")
    }

    func testOffNotifiesNothingAndReadsNoTracks() async {
        let summaries = SharedValue([summary("production", "4.1.0 (410)", .inReview, ["410"])])
        serveSummaries(summaries)
        _ = await sync(.off)

        summaries.value = [summary("production", "4.1.0 (410)", .published, ["410"]), summary("beta", "4.2.0", .draft, ["420"])]
        advance()
        let change = await sync(.off)

        XCTAssertTrue(change.statusChanges.isEmpty)
        XCTAssertTrue(change.releaseAlerts.isEmpty)
        XCTAssertTrue(connection.tracksRequests.isEmpty)
    }

    func testRolloutChangesAreNotifiedAfterTheBaselineRead() async throws {
        serveSummaries(SharedValue([summary("production", "4.2.0 (420)", .published, ["420"])]))
        let fraction = SharedValue<Double>(0.1)
        connection.fetchTracksHandler = { _ in
            [GooglePlayTrackModel(track: "production", releases: [trackRelease(.inProgress, fraction.value)])]
        }

        let baseline = await sync(.on)
        XCTAssertEqual(connection.tracksRequests, ["com.a"])
        XCTAssertTrue(baseline.releaseAlerts.isEmpty, "The first snapshot is never notified")

        fraction.value = 0.5
        advance()
        let changed = await sync(.on)

        XCTAssertEqual(connection.tracksRequests.count, 2)
        XCTAssertEqual(changed.releaseAlerts.map(\.kind), [.rolloutChanged(from: 0.1, to: 0.5)])
        let snapshot = try await storage.fetch(GooglePlayRolloutSnapshot.self,
                                               id: GooglePlayRolloutSnapshot.cacheKey(accountId: account.id, packageName: "com.a"))
        XCTAssertEqual(snapshot?.releases.first?.userFraction, 0.5)
        let tracks = try await storage.fetch(GooglePlayTracksCache.self,
                                             id: GooglePlayTracksCache.cacheKey(accountId: account.id, packageName: "com.a"))
        XCTAssertEqual(tracks?.tracks.first?.releases.first?.userFraction, 0.5, "The Tracks screen's cache is refreshed too")
    }

    func testRolloutsAreReadOnlyInTheBackgroundAndOnlyWithAPublishedRelease() async {
        let summaries = SharedValue([summary("production", "4.2.0 (420)", .inReview, ["420"])])
        serveSummaries(summaries)

        _ = await sync(.on)
        XCTAssertTrue(connection.tracksRequests.isEmpty, "Nothing published: no rollout to follow")

        summaries.value = [summary("production", "4.2.0 (420)", .published, ["420"])]
        advance()
        _ = await sync(.on, mode: .full)
        XCTAssertTrue(connection.tracksRequests.isEmpty, "A foreground sync opens no edit")
    }

    func testACompletedRolloutIsNotReadAgainUntilANewReleaseIsPublished() async {
        let summaries = SharedValue([summary("production", "4.2.0 (420)", .published, ["420"])])
        serveSummaries(summaries)
        connection.fetchTracksHandler = { _ in [GooglePlayTrackModel(track: "production", releases: [trackRelease(.completed, nil)])] }

        _ = await sync(.on)
        advance()
        _ = await sync(.on)
        XCTAssertEqual(connection.tracksRequests.count, 1, "Nothing to follow")

        summaries.value.append(summary("production", "4.3.0 (430)", .published, ["430"]))
        advance()
        _ = await sync(.on)
        XCTAssertEqual(connection.tracksRequests.count, 2, "A new published release may be a staged rollout")
    }

    func testTurningTheAlertsOffForgetsTheSnapshot() async throws {
        serveSummaries(SharedValue([summary("production", "4.2.0 (420)", .published, ["420"])]))
        connection.fetchTracksHandler = { _ in [GooglePlayTrackModel(track: "production", releases: [trackRelease(.inProgress, 0.1)])] }
        _ = await sync(.on)
        let id = GooglePlayRolloutSnapshot.cacheKey(accountId: account.id, packageName: "com.a")
        let stored = try await storage.fetch(GooglePlayRolloutSnapshot.self, id: id)
        XCTAssertNotNil(stored)

        advance()
        _ = await sync(.off)

        let forgotten = try await storage.fetch(GooglePlayRolloutSnapshot.self, id: id)
        XCTAssertNil(forgotten, "Turned back on, the alerts start from a new baseline")
    }

    func testRolloutReadsStopAtAQuotaHit() async {
        let packages = (0..<6).map { "com.app\($0)" }
        connection.fetchAppsHandler = { packages.map { StackProtocols.AppInfo(id: $0, name: $0, bundleId: $0, platform: "ANDROID") } }
        serveSummaries(SharedValue([summary("production", "1.0", .published, ["1"])]))
        connection.fetchTracksHandler = { packageName in
            throw FakeCoreError.playQuotaExceeded(request: "POST applications/\(packageName)/edits")
        }

        _ = await sync(.on)

        XCTAssertLessThanOrEqual(connection.tracksRequests.count, GooglePlayRolloutRules.maxConcurrentReads,
                                 "Nothing is started after the first hit")
    }
}

// MARK: - SyncService gating

/// `SyncService` hands each Play account its mode: legacy with the flag OFF,
/// else its "Release and rollout alerts".
@MainActor
final class SyncServiceReleaseAlertsGatingTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var connection: MockGooglePlayAccountConnection!
    private var notifications: RecordingSyncNotificationScheduler!
    private let account = AccountModel(name: "Play", providerType: .googlePlay)

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        connection = MockGooglePlayAccountConnection()
        notifications = RecordingSyncNotificationScheduler()
        try await storage.save(account, id: account.id)
        keychain.setObject(GooglePlayCredentials(serviceAccountJSON: GooglePlayTestFixtures.serviceAccountJSON()),
                           forKey: "credentials.\(account.id)")
        connection.fetchAppsHandler = { [StackProtocols.AppInfo(id: "com.gate", name: "Gate", bundleId: "com.gate", platform: "ANDROID")] }
        // The previous sync saw the release in review an hour ago; it is published now.
        let previous = GooglePlayReleaseSummariesCache(
            accountId: account.id, packageName: "com.gate",
            summaries: [summary("production", "2.0", .inReview, ["20"])],
            fetchedAt: Date().addingTimeInterval(-3_600)
        )
        try await storage.save(previous, id: previous.cacheKey)
        connection.fetchReleaseSummariesHandler = { _, track in
            track == "production" ? [summary("production", "2.0", .published, ["20"])] : []
        }
    }

    private func makeSUT(ciLiveActivity: Bool) -> StackConnect.SyncService {
        StackConnect.SyncService(
            storage: storage,
            keychain: keychain,
            googlePlayConnectionFactory: connection.syncFactory,
            widgetSnapshotWriter: { _ in },
            analytics: MockAnalyticsTracker(),
            deliveryTargets: NoDeliveryTargets(),
            appStorePush: nil,
            notificationScheduler: notifications,
            featureFlags: .testing([.googlePlayAccounts: true, .ciLiveActivity: ciLiveActivity])
        )
    }

    func testFlagOffKeepsTheLegacyStatusNotification() async {
        // Held: the run's task keeps only a weak reference to the service.
        let sut = makeSUT(ciLiveActivity: false)
        await sut.syncAll(mode: .lightweight).value

        XCTAssertEqual(notifications.statusChanges.map(\.appId), ["com.gate"])
        XCTAssertTrue(notifications.releaseAlerts.isEmpty)
    }

    func testFlagOnWithTheAlertsOnNotifiesTheReleaseAlert() async {
        // Held: the run's task keeps only a weak reference to the service.
        let sut = makeSUT(ciLiveActivity: true)
        await sut.syncAll(mode: .lightweight).value

        XCTAssertTrue(notifications.statusChanges.isEmpty)
        XCTAssertEqual(notifications.releaseAlerts.map(\.text), ["Production: 2.0 published"])
    }

    func testFlagOnWithTheAlertsOffNotifiesNothing() async throws {
        try await GooglePlayReleaseAlertsSettingsStore(storage: storage).setOn(false, accountId: account.id)

        // Held: the run's task keeps only a weak reference to the service.
        let sut = makeSUT(ciLiveActivity: true)
        await sut.syncAll(mode: .lightweight).value

        XCTAssertTrue(notifications.statusChanges.isEmpty)
        XCTAssertTrue(notifications.releaseAlerts.isEmpty)
        XCTAssertTrue(connection.tracksRequests.isEmpty, "No rollout read for an account with its alerts OFF")
    }
}

// MARK: - Settings

/// "Release and rollout alerts" in Settings › Push › Google Play.
@MainActor
final class GooglePlayReleaseAlertsSettingsTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var relay: MockPushRelayClient!
    private var analytics: MockAnalyticsTracker!
    private let account = AccountModel(name: "Acme Play", providerType: .googlePlay)

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        relay = MockPushRelayClient(identity: .fixture)
        analytics = MockAnalyticsTracker()
        try await storage.save(account, id: account.id)
        let items = [GooglePlayAppItem(id: "1", packageName: "com.acme.trail", title: "Trailhead", isManuallyAdded: false)]
        try await storage.save(items, id: GooglePlayAppItem.cacheKey(accountId: account.id))
    }

    private func makeViewModel() -> GooglePlayPushSettingsViewModel {
        let service = GooglePlayRevenueAlertService(relay: relay, pubSub: StubPubSubSessionFactory(client: MockPubSubClient()),
                                                    store: InMemoryGooglePlayRevenueHookStore(), alerts: MockAlertTokenRefresher(),
                                                    keychain: MockKeyStorable(), sleep: { _ in }, pollInterval: .seconds(3),
                                                    pollTimeout: .seconds(6))
        return GooglePlayPushSettingsViewModel(storage: storage, service: service, relay: relay, keychain: MockKeyStorable(),
                                               analytics: analytics,
                                               notificationAuthorization: StubNotificationAuthorizationCenter(status: .authorized),
                                               showsOwnerId: false)
    }

    func testTheAlertsAreOnByDefault() async throws {
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.accounts.first?.releaseAlertsOn, true)
        let isOn = await GooglePlayReleaseAlertsSettingsStore(storage: storage).isOn(accountId: account.id)
        XCTAssertTrue(isOn)
    }

    func testTurningThemOffIsSavedAndReadBack() async throws {
        let sut = makeViewModel()
        await sut.load()

        await sut.setReleaseAlerts(false, accountId: account.id)

        XCTAssertEqual(sut.uiState.accounts.first?.releaseAlertsOn, false)
        XCTAssertEqual(sut.uiState.accounts.first?.isUpdatingReleaseAlerts, false)
        let off = await GooglePlayReleaseAlertsSettingsStore(storage: storage).offAccountIds()
        XCTAssertEqual(off, [account.id])
        let reloaded = makeViewModel()
        await reloaded.load()
        XCTAssertEqual(reloaded.uiState.accounts.first?.releaseAlertsOn, false)
        XCTAssertEqual(analytics.trackedEvents.count, 1)
    }

    func testAFailedSaveRestoresTheToggleAndSaysSo() async throws {
        await storage.failSave(GooglePlayReleaseAlertsSetting.self)
        let sut = makeViewModel()
        await sut.load()

        await sut.setReleaseAlerts(false, accountId: account.id)

        XCTAssertEqual(sut.uiState.accounts.first?.releaseAlertsOn, true)
        XCTAssertNotNil(sut.uiState.accounts.first?.releaseAlertsError)
    }

    func testTheHubCountsTheAppsOfAccountsWithTheAlertsOn() async throws {
        let hub = PushSettingsHubViewModel(storage: storage, service: MockCIPushSubscriptionService(),
                                           appStorePush: MockAppStorePushService(),
                                           revenueHooks: InMemoryAppStoreRevenueHookStore(),
                                           playRevenueHooks: InMemoryGooglePlayRevenueHookStore(), relay: relay)
        await hub.load()
        XCTAssertEqual(hub.uiState.googlePlay, .appsOn(1))

        try await GooglePlayReleaseAlertsSettingsStore(storage: storage).setOn(false, accountId: account.id)
        await hub.load()
        XCTAssertEqual(hub.uiState.googlePlay, .appsOn(0))
    }
}

// MARK: - Fixtures

private func summary(_ track: String, _ name: String?, _ state: GooglePlayReleaseLifecycleState,
                     _ codes: [String]) -> GooglePlayReleaseSummaryModel {
    GooglePlayReleaseSummaryModel(track: track, name: name, lifecycleState: state, versionCodes: codes)
}

private func trackRelease(_ status: GooglePlayReleaseStatus, _ fraction: Double?) -> GooglePlayReleaseModel {
    GooglePlayReleaseModel(name: "4.2.0 (420)", status: status, versionCodes: ["420"], userFraction: fraction, releaseNotes: [],
                           inAppUpdatePriority: nil)
}

/// A value shared with `@Sendable` mock handlers.
private final class SharedValue<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: Value
    init(_ value: Value) { _value = value }
    var value: Value {
        get { lock.withLock { _value } }
        set { lock.withLock { _value = newValue } }
    }
}

/// Today's delivery step, doing nothing.
private final class NoDeliveryTargets: DeliveryTargetsSyncing {
    func run(failedAccountIds: Set<String>, notifies: Bool) async {}
}
