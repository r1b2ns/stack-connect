import XCTest
@testable import StackConnect

/// Settings › Push › "Background checks" (`PushSettingsHubViewModel`,
/// category `background_sync`): shown once the device is on the relay,
/// saved with `PUT /v1/alert-prefs`.
@MainActor
final class PushSettingsHubBackgroundSyncTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var relay: MockPushRelayClient!
    private var preferences: InMemoryPushAlertPreferencesStore!
    private var analytics: MockAnalyticsTracker!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        relay = MockPushRelayClient()
        preferences = InMemoryPushAlertPreferencesStore()
        analytics = MockAnalyticsTracker()
    }

    private func makeViewModel() -> PushSettingsHubViewModel {
        PushSettingsHubViewModel(storage: storage, service: MockCIPushSubscriptionService(), appStorePush: MockAppStorePushService(),
                                 revenueHooks: InMemoryAppStoreRevenueHookStore(), relay: relay, preferences: preferences, analytics: analytics)
    }

    func testHiddenBeforeTheDeviceIsOnTheRelay() async {
        let sut = makeViewModel()

        await sut.load()

        XCTAssertNil(sut.uiState.backgroundSync)
        XCTAssertFalse(sut.uiState.showsBackgroundSync)
    }

    func testReadsTheRelayAndStoresIt() async {
        relay.identity = .fixture
        relay.preferences = .all(true, except: [.backgroundSync: false])
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.backgroundSync, false)
        XCTAssertEqual(preferences.stored?.isOn(.backgroundSync), false)
    }

    func testTheStoredValueShowsWhenTheRelayCannotBeRead() async {
        relay.identity = .fixture
        relay.preferencesError = .offline
        preferences.stored = .all(true, except: [.backgroundSync: false])
        let sut = makeViewModel()

        await sut.load()

        XCTAssertEqual(sut.uiState.backgroundSync, false)
        XCTAssertEqual(sut.uiState.backgroundSyncError, CIWebhookError.relay(.offline).message)
    }

    func testTurningItOffSavesOnlyThatCategoryAndTracks() async throws {
        relay.identity = .fixture
        let sut = makeViewModel()
        await sut.load()

        await sut.setBackgroundSync(false)

        XCTAssertEqual(relay.preferenceChanges, [[.backgroundSync: false]])
        XCTAssertEqual(sut.uiState.backgroundSync, false)
        XCTAssertFalse(sut.uiState.isUpdatingBackgroundSync)
        XCTAssertEqual(preferences.stored?.isOn(.backgroundSync), false)
        let event = try XCTUnwrap(analytics.actions(of: .toggleAlertCategory).first)
        XCTAssertEqual(event.parameters["kind"], .string("background_sync"))
        XCTAssertEqual(event.parameters["result"], .string("success"))
    }

    func testAFailureRevertsAndSaysWhy() async throws {
        relay.identity = .fixture
        relay.updatePreferencesError = .offline
        let sut = makeViewModel()
        await sut.load()

        await sut.setBackgroundSync(false)

        XCTAssertEqual(sut.uiState.backgroundSync, true)
        XCTAssertEqual(sut.uiState.backgroundSyncError, CIWebhookError.relay(.offline).message)
        XCTAssertEqual(analytics.actions(of: .toggleAlertCategory).first?.parameters["result"], .string("failure"))
    }

    func testTheSameValueSendsNothing() async {
        relay.identity = .fixture
        let sut = makeViewModel()
        await sut.load()

        await sut.setBackgroundSync(true)

        XCTAssertTrue(relay.preferenceChanges.isEmpty)
    }
}
