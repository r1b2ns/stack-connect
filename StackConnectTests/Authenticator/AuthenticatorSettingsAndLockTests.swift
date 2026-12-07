import UIKit
import XCTest
@testable import StackConnect

@MainActor
final class AuthenticatorSettingsViewModelTests: XCTestCase {

    private var preferences: AuthenticatorPreferences!
    private var lock: MockAuthenticatorLock!
    private var biometrics: MockAuthenticatorOwnerAuthenticator!
    private var center: NotificationCenter!

    override func setUp() async throws {
        try await super.setUp()
        preferences = AuthenticatorFixtures.preferences()
        lock = MockAuthenticatorLock()
        biometrics = MockAuthenticatorOwnerAuthenticator()
        center = NotificationCenter()
    }

    private func makeSUT() -> AuthenticatorSettingsViewModel {
        AuthenticatorSettingsViewModel(
            preferences: preferences,
            lock: lock,
            authenticator: biometrics,
            notificationCenter: center
        )
    }

    func testDefaults() {
        let sut = makeSUT()

        XCTAssertFalse(sut.uiState.requireFaceID)
        XCTAssertEqual(sut.uiState.lockInterval, .immediately)
        XCTAssertFalse(sut.uiState.hideCodes)
        XCTAssertTrue(sut.uiState.groupByLinkedAccount)
    }

    func testRequireFaceIDAuthenticatesFirst() async {
        let sut = makeSUT()

        await sut.setRequireFaceID(true)

        XCTAssertEqual(biometrics.reasons.count, 1)
        XCTAssertTrue(sut.uiState.requireFaceID)
        XCTAssertTrue(preferences.requireFaceID)
        XCTAssertEqual(lock.requireFaceIDChangeCount, 1)
    }

    func testRequireFaceIDStaysOffWhenAuthenticationFails() async {
        biometrics.succeeds = false
        let sut = makeSUT()

        await sut.setRequireFaceID(true)

        XCTAssertFalse(sut.uiState.requireFaceID)
        XCTAssertFalse(preferences.requireFaceID)
        XCTAssertEqual(lock.requireFaceIDChangeCount, 0)
    }

    func testTurningFaceIDOffAlsoNeedsAuthentication() async {
        preferences.requireFaceID = true
        biometrics.succeeds = false
        let sut = makeSUT()

        await sut.setRequireFaceID(false)

        XCTAssertTrue(sut.uiState.requireFaceID)
        XCTAssertTrue(preferences.requireFaceID)
    }

    func testTogglesPersistAndNotify() {
        let sut = makeSUT()
        var notifications = 0
        let observer = center.addObserver(forName: .authenticatorPreferencesDidChange, object: nil, queue: nil) { _ in
            notifications += 1
        }
        defer { center.removeObserver(observer) }

        sut.setLockInterval(.fiveMinutes)
        sut.setHideCodes(true)
        sut.setGroupByLinkedAccount(false)

        XCTAssertEqual(preferences.lockInterval, .fiveMinutes)
        XCTAssertTrue(preferences.hideCodes)
        XCTAssertFalse(preferences.groupByLinkedAccount)
        XCTAssertEqual(sut.uiState.lockInterval, .fiveMinutes)
        XCTAssertTrue(sut.uiState.hideCodes)
        XCTAssertFalse(sut.uiState.groupByLinkedAccount)
        XCTAssertEqual(notifications, 3)
    }
}

@MainActor
final class AuthenticatorLockControllerTests: XCTestCase {

    private var preferences: AuthenticatorPreferences!
    private var biometrics: MockAuthenticatorOwnerAuthenticator!
    private var center: NotificationCenter!
    private var now = Date(timeIntervalSince1970: 1_000)

    override func setUp() async throws {
        try await super.setUp()
        preferences = AuthenticatorFixtures.preferences()
        biometrics = MockAuthenticatorOwnerAuthenticator()
        center = NotificationCenter()
    }

    private func makeSUT() -> AuthenticatorLockController {
        AuthenticatorLockController(
            preferences: preferences,
            authenticator: biometrics,
            notificationCenter: center,
            now: { [unowned self] in self.now }
        )
    }

    func testNeverLockedWithoutFaceID() {
        let sut = makeSUT()
        XCTAssertFalse(sut.isLocked)

        sut.appDidEnterBackground()
        now += 3_600
        sut.appWillEnterForeground()

        XCTAssertFalse(sut.isLocked)
    }

    func testLockedAtLaunchWithFaceID() async {
        preferences.requireFaceID = true
        let sut = makeSUT()
        XCTAssertTrue(sut.isLocked)

        let unlocked = await sut.unlock()

        XCTAssertTrue(unlocked)
        XCTAssertFalse(sut.isLocked)
        XCTAssertEqual(biometrics.reasons.count, 1)
    }

    func testFailedAuthenticationStaysLocked() async {
        preferences.requireFaceID = true
        biometrics.succeeds = false
        let sut = makeSUT()

        let unlocked = await sut.unlock()

        XCTAssertFalse(unlocked)
        XCTAssertTrue(sut.isLocked)
    }

    func testImmediatelyLocksOnBackground() async {
        preferences.requireFaceID = true
        let sut = makeSUT()
        await sut.unlock()

        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)

        XCTAssertTrue(sut.isLocked)
    }

    func testOneMinuteLocksOnlyAfterTheInterval() async {
        preferences.requireFaceID = true
        preferences.lockInterval = .oneMinute
        let sut = makeSUT()
        await sut.unlock()

        sut.appDidEnterBackground()
        XCTAssertFalse(sut.isLocked, "Not yet: the interval hasn't passed")
        now += 59
        sut.appWillEnterForeground()
        XCTAssertFalse(sut.isLocked, "Back within a minute")

        sut.appDidEnterBackground()
        now += 60
        sut.appWillEnterForeground()
        XCTAssertTrue(sut.isLocked, "Back after a minute")
    }

    func testFiveMinutesInterval() async {
        preferences.requireFaceID = true
        preferences.lockInterval = .fiveMinutes
        let sut = makeSUT()
        await sut.unlock()

        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        now += 200
        center.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        XCTAssertFalse(sut.isLocked)

        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        now += 300
        center.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        XCTAssertTrue(sut.isLocked)
    }

    func testTurningFaceIDOffUnlocks() {
        preferences.requireFaceID = true
        let sut = makeSUT()
        XCTAssertTrue(sut.isLocked)

        preferences.requireFaceID = false
        sut.requireFaceIDDidChange()

        XCTAssertFalse(sut.isLocked)
    }
}
