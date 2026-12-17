import UIKit
import XCTest
@testable import StackConnect

/// Regression (device log of a silent push cold launch): iOS builds the
/// SwiftUI scene in the background, Home's `.task` started a full foreground
/// sync and the push's bounded lightweight run coalesced into it, losing its
/// deadline and its notifications. The screen-start sync now waits for the
/// app to become active.
@MainActor
final class HomeViewModelForegroundSyncTests: XCTestCase {

    private var center: NotificationCenter!
    private var syncAnalytics: MockAnalyticsTracker!
    private var syncService: StackConnect.SyncService!
    private var isInBackground = false

    override func setUp() async throws {
        try await super.setUp()
        center = NotificationCenter()
        syncAnalytics = MockAnalyticsTracker()
        isInBackground = false
        syncService = StackConnect.SyncService(
            storage: MockPersistentStorable(),
            keychain: MockKeyStorable(),
            widgetSnapshotWriter: { _ in },
            analytics: syncAnalytics,
            notificationScheduler: RecordingSyncNotificationScheduler(),
            featureFlags: .googlePlayOn
        )
    }

    override func tearDown() async throws {
        syncService = nil
        syncAnalytics = nil
        center = nil
        try await super.tearDown()
    }

    private func makeSUT() -> HomeViewModel {
        HomeViewModel(
            storage: MockPersistentStorable(),
            keychain: MockKeyStorable(),
            preferences: MockKeyStorable(),
            syncService: syncService,
            teamUsersFetcherFactory: { _ in nil },
            analytics: MockAnalyticsTracker(),
            notificationCenter: center,
            foregroundGate: ForegroundWorkGate(isInBackground: { [unowned self] in self.isInBackground },
                                               notificationCenter: center)
        )
    }

    /// Sync runs started (one `sync` action per run, not per coalesced call).
    private var syncRuns: Int { syncAnalytics.actions(of: .sync).count }

    func testInTheForegroundTriggerSyncSyncsNow() async throws {
        let sut = makeSUT()

        sut.triggerSync()

        try await waitUntil { self.syncRuns == 1 }
        XCTAssertEqual(syncService.state.lastRunMode, .full)
    }

    func testInTheBackgroundTriggerSyncWaitsForTheAppToBecomeActive() async throws {
        isInBackground = true
        let sut = makeSUT()

        sut.triggerSync()
        try await Task.sleep(for: .milliseconds(200))

        XCTAssertEqual(syncRuns, 0, "No foreground sync while the app is in the background")
        XCTAssertFalse(syncService.state.isSyncing)
        XCTAssertNil(syncService.state.lastRunMode)

        isInBackground = false
        center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        try await waitUntil { self.syncRuns == 1 }
        XCTAssertEqual(syncService.state.lastRunMode, .full)

        center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(syncRuns, 1, "It runs once")
    }

    func testSeveralScreensAskingInTheBackgroundSyncOnce() async throws {
        isInBackground = true
        let sut = makeSUT()

        // Home's `.task` and Today's `onAppear` both ask.
        sut.triggerSync()
        sut.triggerSync()
        isInBackground = false
        center.post(name: UIApplication.didBecomeActiveNotification, object: nil)

        try await waitUntil { self.syncRuns == 1 }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(syncRuns, 1)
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
