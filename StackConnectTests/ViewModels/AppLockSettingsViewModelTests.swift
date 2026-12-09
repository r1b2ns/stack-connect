import XCTest
@testable import StackConnect

/// Settings › Security: the app lock's toggle and "Lock After".
@MainActor
final class AppLockSettingsViewModelTests: XCTestCase {

    private var preferences: AppLockPreferences!
    private var lock: MockAppLock!
    private var biometrics: MockDeviceOwnerAuthenticator!
    private var tracker: MockAnalyticsTracker!

    override func setUp() async throws {
        try await super.setUp()
        preferences = AppLockPreferences(storage: MockKeyStorable())
        lock = MockAppLock()
        biometrics = MockDeviceOwnerAuthenticator()
        tracker = MockAnalyticsTracker()
    }

    private func makeSUT() -> AppLockSettingsViewModel {
        AppLockSettingsViewModel(
            preferences: preferences,
            lock: lock,
            authenticator: biometrics,
            analytics: tracker
        )
    }

    func testDefaultsOff() {
        let sut = makeSUT()

        XCTAssertFalse(sut.uiState.isEnabled)
        XCTAssertEqual(sut.uiState.interval, .immediately)
    }

    func testToggleTitleFollowsTheBiometry() {
        let expected: [(AppLockBiometry, String)] = [
            (.faceID, "Require Face ID"), (.touchID, "Require Touch ID"),
            (.opticID, "Require Optic ID"), (.passcode, "Require Passcode")
        ]
        for (biometry, title) in expected {
            biometrics.biometry = biometry
            let sut = makeSUT()
            XCTAssertEqual(sut.uiState.biometry, biometry)
            XCTAssertEqual(sut.uiState.toggleTitle, title)
        }
    }

    func testTurningOnAuthenticatesFirst() async {
        let sut = makeSUT()

        await sut.setEnabled(true)

        XCTAssertEqual(biometrics.reasons.count, 1)
        XCTAssertTrue(sut.uiState.isEnabled)
        XCTAssertTrue(preferences.isEnabled)
        XCTAssertEqual(lock.settingChangeCount, 1)
        XCTAssertEqual(tracker.trackedEvents, [
            .action(.toggleAppLock, on: .settings, result: .success, parameters: [AnalyticsParameterKey.enabled: .bool(true)])
        ])
    }

    func testStaysOffWhenAuthenticationFails() async {
        biometrics.succeeds = false
        let sut = makeSUT()

        await sut.setEnabled(true)

        XCTAssertFalse(sut.uiState.isEnabled)
        XCTAssertFalse(preferences.isEnabled)
        XCTAssertEqual(lock.settingChangeCount, 0)
        XCTAssertEqual(tracker.trackedEvents, [
            .action(.toggleAppLock, on: .settings, result: .cancelled, parameters: [AnalyticsParameterKey.enabled: .bool(true)])
        ])
    }

    func testTurningOffAlsoNeedsAuthentication() async {
        preferences.isEnabled = true
        biometrics.succeeds = false
        let sut = makeSUT()

        await sut.setEnabled(false)

        XCTAssertTrue(sut.uiState.isEnabled)
        XCTAssertTrue(preferences.isEnabled)

        biometrics.succeeds = true
        await sut.setEnabled(false)

        XCTAssertFalse(sut.uiState.isEnabled)
        XCTAssertFalse(preferences.isEnabled)
        XCTAssertEqual(lock.settingChangeCount, 1)
    }

    func testSameValueDoesNothing() async {
        let sut = makeSUT()

        await sut.setEnabled(false)

        XCTAssertTrue(biometrics.reasons.isEmpty)
        XCTAssertTrue(tracker.trackedEvents.isEmpty)
    }

    func testIntervalPersistsAndIsTracked() {
        let sut = makeSUT()

        sut.setInterval(.fifteenMinutes)
        sut.setInterval(.fifteenMinutes)

        XCTAssertEqual(preferences.interval, .fifteenMinutes)
        XCTAssertEqual(sut.uiState.interval, .fifteenMinutes)
        XCTAssertEqual(tracker.trackedEvents, [
            .action(.setAppLockInterval, on: .settings, parameters: [AnalyticsParameterKey.kind: .string("fifteen_minutes")])
        ], "Once: the same value again is not a change")
    }
}
