import XCTest
import UIKit
import StackProtocols
@testable import StackConnect

/// A background (silent push) run bounded by a deadline: past it the run
/// stops waiting for the slow legs, keeps what the finished ones brought and
/// always schedules their notifications.
@MainActor
final class SyncServiceDeadlineTests: XCTestCase {

    private var sut: StackConnect.SyncService!
    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var connections: [String: MockAppleAccountSyncing] = [:]
    private var notifications: RecordingSyncNotificationScheduler!
    private var snapshotWrites = 0
    private var snapshotFinishes = 0

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        connections = [:]
        notifications = RecordingSyncNotificationScheduler()
        snapshotWrites = 0
        snapshotFinishes = 0
        sut = StackConnect.SyncService(
            storage: storage,
            keychain: keychain,
            appleConnectionFactory: { [weak self] credentials in
                self?.connections[credentials.issuerID] ?? MockAppleAccountSyncing()
            },
            widgetSnapshotWriter: { [weak self] _ in self?.snapshotWrites += 1 },
            analytics: MockAnalyticsTracker(),
            notificationScheduler: notifications,
            featureFlags: .googlePlayOn
        )
    }

    override func tearDown() async throws {
        // Let any leg left running finish before the mocks go away.
        for connection in connections.values {
            await connection.validateGate?.open()
        }
        sut = nil
        storage = nil
        keychain = nil
        notifications = nil
        try await super.tearDown()
    }

    // MARK: - Regression: one slow leg lost every notification

    /// Regression (device log, 7 Apple accounts): one leg still running when
    /// the silent push's time ran out cancelled the whole run, and the
    /// notifications of the 6 finished legs, scheduled only at the very end,
    /// were never posted.
    func testASlowLegPastTheDeadlineStillNotifiesTheFinishedLegs() async throws {
        let fast = try await makeFastAccountWithAStatusChangeAndANewReview()
        let (slow, slowConnection) = try await makeSlowAccount()

        let deadline = ContinuousClock.now.advanced(by: .milliseconds(400))
        let result = await SyncServiceBackgroundRunner(service: sut).runBackgroundSync(deadline: deadline)

        XCTAssertEqual(notifications.statusChanges.map(\.appId), ["app-1"])
        XCTAssertEqual(notifications.statusChanges.first?.accountId, fast.id)
        XCTAssertEqual(notifications.newReviews.map(\.reviewId), ["r1"])
        XCTAssertEqual(result, .newData, "A partial run with a finished leg brought new data")
        XCTAssertFalse(sut.state.isSyncing)
        XCTAssertTrue(sut.state.accountsInProgress.isEmpty, "The unfinished leg isn't left in progress")
        XCTAssertTrue(sut.state.lastRunTimedOut)
        XCTAssertEqual(sut.state.lastRunUnfinishedAccountCount, 1)
        XCTAssertEqual(sut.state.lastRunSyncedAccountCount, 1)
        XCTAssertFalse(sut.state.lastRunSucceeded)
        XCTAssertEqual(snapshotWrites, 0, "Past the deadline even the local widget snapshot is skipped")

        // The cancelled leg, once its (uncancellable) call returns, writes
        // nothing and never marks its account in progress again.
        await slowConnection.validateGate?.open()
        try await waitUntil { slowConnection.fetchedAppListCount == 1 }
        try await Task.sleep(for: .milliseconds(200))
        let slowApp: AppModel? = try await storage.fetch(AppModel.self, id: "\(slow.id).slow-app")
        XCTAssertNil(slowApp, "A cancelled leg saves no apps: the next run still sees their status changes")
        let slowMetadata: SyncMetadata? = try await storage.fetch(SyncMetadata.self, id: "sync.account.\(slow.id)")
        XCTAssertNil(slowMetadata, "Cancellation isn't recorded as an account error")
        XCTAssertTrue(sut.state.accountsInProgress.isEmpty)
        XCTAssertEqual(notifications.statusChangeCalls, 1, "Nothing more is scheduled later")
    }

    func testAllLegsPastTheDeadlineFailTheRun() async throws {
        _ = try await makeSlowAccount()

        let deadline = ContinuousClock.now.advanced(by: .milliseconds(200))
        let result = await SyncServiceBackgroundRunner(service: sut).runBackgroundSync(deadline: deadline)

        XCTAssertEqual(result, .failed)
        XCTAssertTrue(sut.state.lastRunTimedOut)
        XCTAssertFalse(sut.state.isSyncing)
        XCTAssertTrue(notifications.statusChanges.isEmpty)
    }

    /// Every leg in time: the notifications and every post-step run.
    func testADeadlineThatIsntReachedKeepsTheWholeRun() async throws {
        _ = try await makeFastAccountWithAStatusChangeAndANewReview()

        let deadline = ContinuousClock.now.advanced(by: .seconds(30))
        let result = await SyncServiceBackgroundRunner(service: sut).runBackgroundSync(deadline: deadline)

        XCTAssertEqual(result, .newData)
        XCTAssertFalse(sut.state.lastRunTimedOut)
        XCTAssertTrue(sut.state.lastRunSucceeded)
        XCTAssertEqual(notifications.statusChanges.map(\.appId), ["app-1"])
        XCTAssertEqual(notifications.newReviews.map(\.reviewId), ["r1"])
        XCTAssertEqual(snapshotWrites, 1)
    }

    // MARK: - Without a deadline: as before

    func testWithoutADeadlineTheRunWaitsForEveryLeg() async throws {
        _ = try await makeFastAccountWithAStatusChangeAndANewReview()
        let (slow, slowConnection) = try await makeSlowAccount()

        let task = sut.syncAll(mode: .lightweight)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(sut.state.isSyncing, "No deadline: still waiting for the slow leg")
        XCTAssertTrue(notifications.statusChanges.isEmpty, "Notifications come at the end of the run")

        await slowConnection.validateGate?.open()
        await task.value

        XCTAssertFalse(sut.state.isSyncing)
        XCTAssertFalse(sut.state.lastRunTimedOut)
        XCTAssertTrue(sut.state.lastRunSucceeded)
        XCTAssertEqual(notifications.statusChanges.map(\.appId), ["app-1"])
        XCTAssertEqual(notifications.newReviews.map(\.reviewId), ["r1"])
        let slowApp: AppModel? = try await storage.fetch(AppModel.self, id: "\(slow.id).slow-app")
        XCTAssertNotNil(slowApp)
    }

    func testAForegroundRunSchedulesNoNotifications() async throws {
        _ = try await makeFastAccountWithAStatusChangeAndANewReview()

        await sut.syncAll(mode: .full).value

        XCTAssertEqual(notifications.statusChangeCalls, 0)
        XCTAssertEqual(notifications.newReviewCalls, 0)
    }

    // MARK: - Regression: a silent push joining a foreground run

    /// Regression (device log of a silent push cold launch): the push's
    /// bounded run coalesced into a foreground run without a deadline,
    /// waited for all of it and iOS expired the background time first. It
    /// now waits only until its own deadline and reports no data yet.
    func testADeadlineCallJoiningARunWithoutOneReturnsByItsDeadline() async throws {
        _ = try await makeFastAccountWithAStatusChangeAndANewReview()
        let (_, slowConnection) = try await makeSlowAccount()
        let foreground = sut.syncAll(mode: .full, trigger: .foreground, screen: .home)
        try await waitUntil { self.sut.state.isSyncing }

        let start = ContinuousClock.now
        let deadline = start.advanced(by: .milliseconds(300))
        let result = await SyncServiceBackgroundRunner(service: sut).runBackgroundSync(deadline: deadline)
        let elapsed = ContinuousClock.now - start

        XCTAssertLessThan(elapsed, .seconds(2), "Returned by its deadline, not when the joined run ended")
        XCTAssertGreaterThanOrEqual(elapsed, .milliseconds(250), "Waited for the joined run until its deadline")
        XCTAssertEqual(result, .noData, "The joined run is still going: nothing failed, nothing new yet")
        XCTAssertTrue(sut.state.isSyncing, "The foreground run goes on, uncancelled")
        XCTAssertTrue(notifications.statusChanges.isEmpty)

        // The foreground run, once over, schedules the notifications the
        // (lightweight) silent push asked for.
        await slowConnection.validateGate?.open()
        await foreground.value
        XCTAssertFalse(sut.state.lastRunTimedOut, "The foreground run kept no deadline")
        XCTAssertTrue(sut.state.lastRunSucceeded)
        XCTAssertEqual(notifications.statusChanges.map(\.appId), ["app-1"])
        XCTAssertEqual(notifications.newReviews.map(\.reviewId), ["r1"])
    }

    func testADeadlineCallJoiningARunThatEndsInTimeReportsItsResult() async throws {
        _ = try await makeFastAccountWithAStatusChangeAndANewReview()
        let foreground = sut.syncAll(mode: .full, trigger: .foreground, screen: .home)

        let deadline = ContinuousClock.now.advanced(by: .seconds(30))
        let result = await SyncServiceBackgroundRunner(service: sut).runBackgroundSync(deadline: deadline)
        await foreground.value

        XCTAssertEqual(result, .newData)
        XCTAssertFalse(sut.state.isSyncing)
        XCTAssertEqual(notifications.statusChanges.map(\.appId), ["app-1"])
        XCTAssertEqual(notifications.statusChangeCalls, 1)
    }

    /// The notifications a joined silent push asked for are that run's
    /// only: the next foreground run schedules none.
    func testTheNextForegroundRunSchedulesNoNotifications() async throws {
        _ = try await makeFastAccountWithAStatusChangeAndANewReview()
        let foreground = sut.syncAll(mode: .full, trigger: .foreground, screen: .home)
        _ = await SyncServiceBackgroundRunner(service: sut).runBackgroundSync(deadline: .now.advanced(by: .seconds(30)))
        await foreground.value
        XCTAssertEqual(notifications.statusChangeCalls, 1)

        await sut.syncAll(mode: .full).value

        XCTAssertEqual(notifications.statusChangeCalls, 1)
    }

    // MARK: - Regression: a post-step ran past the deadline

    /// Regression (device log, silent push cold launch): every leg finished
    /// and the notifications were scheduled, but the App Store push post-step
    /// (D12: deliveries read hook by hook) only checked the deadline before
    /// it started, ran 8 s past it and iOS expired the wake: `.failed`. Each
    /// network post-step now stops at the deadline and the run ends normally.
    func testAHangingAppStorePushPostStepIsCancelledAtTheDeadline() async throws {
        let push = HangingAppStorePushSync(mode: .sleeps)
        sut = makeSUT(appStorePush: push)
        _ = try await makeFastAccountWithAStatusChangeAndANewReview()

        let start = ContinuousClock.now
        let deadline = start.advanced(by: .milliseconds(600))
        let result = await SyncServiceBackgroundRunner(service: sut).runBackgroundSync(deadline: deadline)
        let elapsed = ContinuousClock.now - start

        XCTAssertEqual(push.started, 1, "The post-step started while there was time")
        XCTAssertLessThan(elapsed, .milliseconds(600) + .seconds(1), "Returned by the deadline, not when the post-step ended")
        XCTAssertEqual(result, .newData, "Every leg finished: a post-step stopped at the deadline fails nothing")
        XCTAssertFalse(sut.state.lastRunTimedOut, "No leg was left unfinished")
        XCTAssertTrue(sut.state.lastRunSucceeded)
        XCTAssertEqual(notifications.statusChanges.map(\.appId), ["app-1"], "Scheduled before the post-steps")
        XCTAssertEqual(notifications.newReviews.map(\.reviewId), ["r1"])
        try await waitUntil { push.cancelled == 1 }
        XCTAssertEqual(push.finished, 0, "Cancelled, never finished")
    }

    /// Regression (device log, silent push cold launch): one leg ran into the
    /// deadline, the notifications were scheduled, then the widget snapshot
    /// (unbounded) took 2.6 s more and iOS expired the wake: `.failed`. Past
    /// the deadline the snapshot is now skipped and the run returns at once.
    func testAWidgetSnapshotIsSkippedWhenTheLegsEndPastTheDeadline() async throws {
        sut = makeSUT(widgetSnapshotWriter: { [weak self] _ in
            self?.snapshotWrites += 1
            try? await Task.sleep(for: .seconds(5))
        })
        _ = try await makeFastAccountWithAStatusChangeAndANewReview()
        _ = try await makeSlowAccount()

        let start = ContinuousClock.now
        let deadline = start.advanced(by: .milliseconds(400))
        let result = await SyncServiceBackgroundRunner(service: sut).runBackgroundSync(deadline: deadline)
        let elapsed = ContinuousClock.now - start

        XCTAssertEqual(snapshotWrites, 0, "No time left: the snapshot never starts")
        XCTAssertLessThan(elapsed, .milliseconds(400) + .seconds(1), "Returned right after the deadline")
        XCTAssertEqual(result, .newData)
        XCTAssertTrue(sut.state.lastRunTimedOut)
        XCTAssertEqual(notifications.statusChanges.map(\.appId), ["app-1"], "The notifications still go first")
    }

    /// With time left the snapshot starts, but a slow one is no longer waited
    /// for past the deadline (its files are written atomically, so the
    /// abandoned write can't leave a torn file behind).
    func testASlowWidgetSnapshotStopsAtTheDeadline() async throws {
        let gate = AsyncGate()
        sut = makeSUT(widgetSnapshotWriter: { [weak self] _ in
            self?.snapshotWrites += 1
            await gate.wait()
            self?.snapshotFinishes += 1
        })
        _ = try await makeFastAccountWithAStatusChangeAndANewReview()

        let start = ContinuousClock.now
        let deadline = start.advanced(by: .milliseconds(600))
        let result = await SyncServiceBackgroundRunner(service: sut).runBackgroundSync(deadline: deadline)
        let elapsed = ContinuousClock.now - start

        XCTAssertEqual(snapshotWrites, 1, "There was time: the snapshot started")
        XCTAssertEqual(snapshotFinishes, 0, "Not waited for")
        XCTAssertGreaterThanOrEqual(elapsed, .milliseconds(500), "Waited for it up to the deadline")
        XCTAssertLessThan(elapsed, .milliseconds(600) + .seconds(1), "Returned by the deadline")
        XCTAssertEqual(result, .newData, "Every leg finished: a post-step stopped at the deadline fails nothing")
        XCTAssertFalse(sut.state.lastRunTimedOut)
        XCTAssertEqual(notifications.statusChanges.map(\.appId), ["app-1"], "Scheduled before the post-steps")
        await gate.open()
        try await waitUntil { snapshotFinishes == 1 }
    }

    /// A post-step that ignores cancellation is still not waited for.
    func testAPostStepThatIgnoresCancellationIsNotWaitedForPastTheDeadline() async throws {
        let push = HangingAppStorePushSync(mode: .gate(AsyncGate()))
        sut = makeSUT(appStorePush: push)
        _ = try await makeFastAccountWithAStatusChangeAndANewReview()

        let start = ContinuousClock.now
        let result = await SyncServiceBackgroundRunner(service: sut)
            .runBackgroundSync(deadline: start.advanced(by: .milliseconds(500)))
        let elapsed = ContinuousClock.now - start

        XCTAssertLessThan(elapsed, .milliseconds(500) + .seconds(1))
        XCTAssertEqual(result, .newData)
        XCTAssertEqual(push.started, 1)
        XCTAssertEqual(push.finished, 0)
        await push.gate?.open()
        try await waitUntil { push.finished == 1 }
    }

    /// The silent push handler, end to end: the wake of the device log now
    /// answers `.newData` before its own timeout instead of `.failed`.
    func testTheSilentPushHandlerReportsNewDataWhenOnlyAPostStepRunsLong() async throws {
        let push = HangingAppStorePushSync(mode: .sleeps)
        sut = makeSUT(appStorePush: push)
        _ = try await makeFastAccountWithAStatusChangeAndANewReview()
        let handler = SilentPushSyncHandler(runner: SyncServiceBackgroundRunner(service: sut),
                                            backgroundExecution: ForegroundExecution(),
                                            featureFlags: .testing([.ciLiveActivity: true]),
                                            timeout: .milliseconds(1500), syncDeadlineMargin: .milliseconds(700))

        let result = await handler.handle(userInfo: ["aps": ["content-available": 1], "sc": ["v": 1, "kind": "sync"]])

        XCTAssertEqual(result, .newData, "Before the fix the handler's timeout answered .failed")
        XCTAssertEqual(notifications.statusChanges.map(\.appId), ["app-1"])
    }

    /// Without a deadline (a foreground run) the post-step is awaited.
    func testWithoutADeadlineTheRunAwaitsTheAppStorePushPostStep() async throws {
        let push = HangingAppStorePushSync(mode: .gate(AsyncGate()))
        sut = makeSUT(appStorePush: push)
        _ = try await makeFastAccountWithAStatusChangeAndANewReview()

        let task = sut.syncAll(mode: .lightweight)
        try await waitUntil { push.started == 1 }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(push.finished, 0)
        XCTAssertTrue(notifications.statusChanges.isEmpty, "Unbounded: the notifications come after the post-step")

        await push.gate?.open()
        await task.value

        XCTAssertEqual(push.finished, 1)
        XCTAssertEqual(push.cancelled, 0)
        XCTAssertEqual(notifications.statusChanges.map(\.appId), ["app-1"])
    }

    // MARK: - Lightweight per-platform icons

    /// The Rust core's builds call pages through every build of an app (282
    /// in the device log): a lightweight run reuses the cached per-platform
    /// icons when they cover every platform.
    func testLightweightRunReusesCachedPerPlatformIcons() async throws {
        let (account, connection) = try await makeMultiPlatformAccount(cachedIcons: [.ios: "https://cdn/ios-cached.png",
                                                                                     .tvOs: "https://cdn/tv-cached.png"])

        await sut.syncAll(mode: .lightweight).value

        XCTAssertTrue(connection.fetchedBuildsForAppIds.isEmpty, "Every platform's icon is cached: no builds read")
        let saved: AppModel? = try await storage.fetch(AppModel.self, id: "\(account.id).app-1")
        let icons = Dictionary(uniqueKeysWithValues: (saved?.platformVersions ?? []).map { ($0.platform, $0.iconUrl) })
        XCTAssertEqual(icons[AppPlatform.ios.rawValue] ?? nil, "https://cdn/ios-cached.png")
        XCTAssertEqual(icons[AppPlatform.tvOs.rawValue] ?? nil, "https://cdn/tv-cached.png")
    }

    func testLightweightRunReadsTheBuildsWhenAPlatformIconIsMissing() async throws {
        let (_, connection) = try await makeMultiPlatformAccount(cachedIcons: [.ios: "https://cdn/ios-cached.png"])

        await sut.syncAll(mode: .lightweight).value

        XCTAssertEqual(connection.fetchedBuildsForAppIds, ["app-1"])
    }

    func testFullRunAlwaysReadsTheBuilds() async throws {
        let (_, connection) = try await makeMultiPlatformAccount(cachedIcons: [.ios: "https://cdn/ios-cached.png",
                                                                              .tvOs: "https://cdn/tv-cached.png"])

        await sut.syncAll(mode: .full).value

        XCTAssertEqual(connection.fetchedBuildsForAppIds, ["app-1"])
    }

    // MARK: - Helpers

    /// A service whose widget snapshot is `widgetSnapshotWriter`.
    private func makeSUT(widgetSnapshotWriter: @escaping StackConnect.SyncService.WidgetSnapshotWriting) -> StackConnect.SyncService {
        StackConnect.SyncService(
            storage: storage,
            keychain: keychain,
            appleConnectionFactory: { [weak self] credentials in
                self?.connections[credentials.issuerID] ?? MockAppleAccountSyncing()
            },
            widgetSnapshotWriter: widgetSnapshotWriter,
            analytics: MockAnalyticsTracker(),
            notificationScheduler: notifications,
            featureFlags: .googlePlayOn
        )
    }

    /// A service with `ciLiveActivity` ON and `appStorePush` as its App Store
    /// Connect alerts.
    private func makeSUT(appStorePush: any AppStorePushSyncing) -> StackConnect.SyncService {
        StackConnect.SyncService(
            storage: storage,
            keychain: keychain,
            appleConnectionFactory: { [weak self] credentials in
                self?.connections[credentials.issuerID] ?? MockAppleAccountSyncing()
            },
            widgetSnapshotWriter: { [weak self] _ in self?.snapshotWrites += 1 },
            analytics: MockAnalyticsTracker(),
            appStorePush: appStorePush,
            notificationScheduler: notifications,
            featureFlags: .testing([.googlePlayAccounts: true, .ciLiveActivity: true])
        )
    }

    /// An Apple account whose app goes from "Prepare for Submission" to
    /// "Ready for Sale", with one review never seen before.
    private func makeFastAccountWithAStatusChangeAndANewReview() async throws -> AccountModel {
        let account = AccountModel(name: "Fast", providerType: .apple)
        try await storage.save(account, id: account.id)
        setCredentials(issuerID: "fast", for: account)
        let cached = AppModel(id: "app-1", name: "App One", bundleId: "com.one", accountId: account.id,
                              appStoreState: .prepareForSubmission)
        try await storage.save(cached, id: "\(account.id).app-1")

        let connection = MockAppleAccountSyncing()
        connection.apps = [StackProtocols.AppInfo(id: "app-1", name: "App One", bundleId: "com.one", platform: nil)]
        connection.versions = ["app-1": [AppStoreVersionModel(id: "v1", platform: nil, appStoreState: .readyForSale,
                                                              versionString: "1.0", appId: "app-1")]]
        connection.reviews = ["app-1": [CustomerReviewModel(id: "r1", rating: 5, title: "Great", body: nil,
                                                            reviewerNickname: nil, createdDate: .now, territory: nil,
                                                            responseId: nil, responseBody: nil, responseState: nil,
                                                            responseDate: nil, appId: nil)]]
        connections["fast"] = connection
        return account
    }

    /// An Apple account whose first call hangs until its gate opens.
    private func makeSlowAccount() async throws -> (AccountModel, MockAppleAccountSyncing) {
        let account = AccountModel(name: "Slow", providerType: .apple)
        try await storage.save(account, id: account.id)
        setCredentials(issuerID: "slow", for: account)
        let connection = MockAppleAccountSyncing()
        connection.validateGate = AsyncGate()
        connection.apps = [StackProtocols.AppInfo(id: "slow-app", name: "Slow App", bundleId: "com.slow", platform: nil)]
        connections["slow"] = connection
        return (account, connection)
    }

    /// An Apple account with an iOS + tvOS app whose cached row has `cachedIcons`.
    private func makeMultiPlatformAccount(cachedIcons: [AppPlatform: String]) async throws -> (AccountModel, MockAppleAccountSyncing) {
        let account = AccountModel(name: "Multi", providerType: .apple)
        try await storage.save(account, id: account.id)
        setCredentials(issuerID: "multi", for: account)
        let platformVersions = cachedIcons.map { platform, icon in
            AppPlatformVersion(platform: platform.rawValue, appStoreState: .readyForSale, versionString: "1.0",
                               id: "cached-\(platform.rawValue)", iconUrl: icon)
        }
        let cached = AppModel(id: "app-1", name: "Multi", bundleId: "com.multi", accountId: account.id,
                              iconUrl: "https://cdn/app.png", appStoreState: .readyForSale,
                              platformVersions: platformVersions)
        try await storage.save(cached, id: "\(account.id).app-1")

        let connection = MockAppleAccountSyncing()
        connection.apps = [StackProtocols.AppInfo(id: "app-1", name: "Multi", bundleId: "com.multi", platform: nil)]
        connection.versions = ["app-1": [
            AppStoreVersionModel(id: "v-ios", platform: .ios, appStoreState: .readyForSale, versionString: "1.0",
                                 createdDate: Date(timeIntervalSinceReferenceDate: 1_000_000), appId: "app-1"),
            AppStoreVersionModel(id: "v-tv", platform: .tvOs, appStoreState: .readyForSale, versionString: "1.0",
                                 createdDate: Date(timeIntervalSinceReferenceDate: 999_000), appId: "app-1")
        ]]
        connection.builds = ["app-1": [
            BuildModel(id: "b-ios", iconUrl: "https://cdn/ios.png", platform: AppPlatform.ios.rawValue),
            BuildModel(id: "b-tv", iconUrl: "https://cdn/tv.png", platform: AppPlatform.tvOs.rawValue)
        ]]
        connections["multi"] = connection
        return (account, connection)
    }

    private func setCredentials(issuerID: String, for account: AccountModel) {
        keychain.setObject(AppleCredentials(issuerID: issuerID, privateKeyID: "key-\(issuerID)", privateKey: "pk"),
                           forKey: "credentials.\(account.id)")
    }

    private func waitUntil(timeout: Duration = .seconds(5), _ condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let end = clock.now.advanced(by: timeout)
        while !condition(), clock.now < end {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(condition(), "Timed out waiting")
    }
}

/// Records what a run scheduled.
@MainActor
final class RecordingSyncNotificationScheduler: SyncNotificationScheduling {
    private(set) var statusChanges: [SyncChange.StatusChange] = []
    private(set) var newReviews: [SyncChange.NewReview] = []
    private(set) var statusChangeCalls = 0
    private(set) var newReviewCalls = 0

    func scheduleStatusChanges(_ changes: [SyncChange.StatusChange]) async {
        statusChangeCalls += 1
        statusChanges += changes
    }

    func scheduleNewReviews(_ reviews: [SyncChange.NewReview]) async {
        newReviewCalls += 1
        newReviews += reviews
    }

    private(set) var releaseAlerts: [GooglePlayReleaseAlert] = []
    private(set) var releaseAlertCalls = 0

    func scheduleReleaseAlerts(_ alerts: [GooglePlayReleaseAlert]) async {
        releaseAlertCalls += 1
        releaseAlerts += alerts
    }
}

/// An App Store push sync whose `syncDidFinish` runs long: a cancellable
/// sleep, or a gate that ignores cancellation.
@MainActor
private final class HangingAppStorePushSync: AppStorePushSyncing {
    enum Mode {
        case sleeps
        case gate(AsyncGate)
    }

    private let mode: Mode
    private(set) var started = 0
    private(set) var finished = 0
    private(set) var cancelled = 0

    init(mode: Mode) {
        self.mode = mode
    }

    var gate: AsyncGate? {
        if case let .gate(gate) = mode { return gate }
        return nil
    }

    func hookedAppKeys() async -> Set<String> { [] }

    func syncDidFinish() async {
        started += 1
        switch mode {
        case .sleeps:
            do {
                try await Task.sleep(for: .seconds(30))
                finished += 1
            } catch {
                cancelled += 1
            }
        case let .gate(gate):
            await gate.wait()
            finished += 1
        }
    }
}

/// The app in the foreground: no background time limit, no expiration.
@MainActor
private final class ForegroundExecution: BackgroundExecutionProviding {
    var backgroundTimeRemaining: TimeInterval { .greatestFiniteMagnitude }

    func beginBackgroundTask(withName name: String,
                             expirationHandler: @escaping @MainActor () -> Void) -> UIBackgroundTaskIdentifier {
        UIBackgroundTaskIdentifier(rawValue: 1)
    }

    func endBackgroundTask(_ identifier: UIBackgroundTaskIdentifier) {}
}
