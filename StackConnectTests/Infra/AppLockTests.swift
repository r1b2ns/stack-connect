import Combine
import UIKit
import XCTest
@testable import StackConnect

// MARK: - Controller

@MainActor
final class AppLockControllerTests: XCTestCase {

    private var storage: MockKeyStorable!
    private var preferences: AppLockPreferences!
    private var biometrics: MockDeviceOwnerAuthenticator!
    private var center: NotificationCenter!
    private var now = Date(timeIntervalSince1970: 1_000)

    override func setUp() async throws {
        try await super.setUp()
        storage = MockKeyStorable()
        preferences = AppLockPreferences(storage: storage)
        biometrics = MockDeviceOwnerAuthenticator()
        center = NotificationCenter()
    }

    private func makeSUT(promptsAutomatically: Bool = true) -> AppLockController {
        AppLockController(
            preferences: preferences,
            authenticator: biometrics,
            promptsAutomatically: promptsAutomatically,
            notificationCenter: center,
            now: { [unowned self] in self.now }
        )
    }

    func testNeverLockedWhileOff() async {
        let sut = makeSUT()
        XCTAssertFalse(sut.isLocked)

        sut.appDidEnterBackground()
        now += 3_600
        sut.appWillEnterForeground()
        await sut.unlockAutomaticallyIfNeeded()

        XCTAssertFalse(sut.isLocked)
        XCTAssertTrue(biometrics.reasons.isEmpty, "No prompt while the lock is off")
    }

    func testLockedAtLaunchWhenOn() async {
        preferences.isEnabled = true
        let sut = makeSUT()
        XCTAssertTrue(sut.isLocked)

        let unlocked = await sut.unlock()

        XCTAssertTrue(unlocked)
        XCTAssertFalse(sut.isLocked)
        XCTAssertEqual(biometrics.reasons.count, 1)
    }

    func testFailedAuthenticationStaysLocked() async {
        preferences.isEnabled = true
        biometrics.succeeds = false
        let sut = makeSUT()

        let unlocked = await sut.unlock()

        XCTAssertFalse(unlocked)
        XCTAssertTrue(sut.isLocked)
    }

    func testImmediatelyLocksOnBackground() async {
        preferences.isEnabled = true
        let sut = makeSUT()
        await sut.unlock()

        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)

        XCTAssertTrue(sut.isLocked)
    }

    func testOneMinuteLocksOnlyAfterTheInterval() async {
        preferences.isEnabled = true
        preferences.interval = .oneMinute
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

    func testLongerIntervalsThroughNotifications() async {
        for interval in [AppLockInterval.fiveMinutes, .fifteenMinutes, .oneHour] {
            preferences.isEnabled = true
            preferences.interval = interval
            let sut = makeSUT()
            await sut.unlock()

            center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
            now += interval.seconds - 1
            center.post(name: UIApplication.willEnterForegroundNotification, object: nil)
            XCTAssertFalse(sut.isLocked, "\(interval): back just before")

            center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
            now += interval.seconds
            center.post(name: UIApplication.willEnterForegroundNotification, object: nil)
            XCTAssertTrue(sut.isLocked, "\(interval): back after")
        }
    }

    func testTurningTheLockOffUnlocks() {
        preferences.isEnabled = true
        let sut = makeSUT()
        XCTAssertTrue(sut.isLocked)

        preferences.isEnabled = false
        sut.settingDidChange()

        XCTAssertFalse(sut.isLocked)
    }

    func testTurningTheLockOnStaysUnlockedUntilTheNextBackground() {
        let sut = makeSUT()

        preferences.isEnabled = true
        sut.settingDidChange()
        XCTAssertFalse(sut.isLocked, "Settings already authenticated")

        sut.appDidEnterBackground()
        XCTAssertTrue(sut.isLocked)
    }

    // MARK: Automatic prompt

    func testAutomaticPromptRunsOncePerLock() async {
        preferences.isEnabled = true
        biometrics.succeeds = false
        let sut = makeSUT()

        await sut.unlockAutomaticallyIfNeeded()
        await sut.unlockAutomaticallyIfNeeded()

        XCTAssertEqual(biometrics.reasons.count, 1, "A cancelled prompt never comes back on its own")
        XCTAssertTrue(sut.isLocked)

        // The Unlock button still asks.
        biometrics.succeeds = true
        await sut.unlock()
        XCTAssertFalse(sut.isLocked)
        XCTAssertEqual(biometrics.reasons.count, 2)

        // A new lock gets its own automatic prompt.
        sut.appDidEnterBackground()
        await sut.unlockAutomaticallyIfNeeded()
        XCTAssertEqual(biometrics.reasons.count, 3)
        XCTAssertFalse(sut.isLocked)
    }

    func testNoAutomaticPromptWhenDisabled() async {
        preferences.isEnabled = true
        let sut = makeSUT(promptsAutomatically: false)

        await sut.unlockAutomaticallyIfNeeded()

        XCTAssertTrue(biometrics.reasons.isEmpty)
        XCTAssertTrue(sut.isLocked)
    }

    func testNoSecondPromptWhileOneIsShowing() async {
        preferences.isEnabled = true
        let sut = makeSUT()
        var nestedResult: Bool?
        biometrics.onAuthenticate = { [weak sut] in
            // The Unlock button tapped while the automatic prompt is up.
            nestedResult = await sut?.unlock()
        }

        await sut.unlockAutomaticallyIfNeeded()

        XCTAssertEqual(biometrics.reasons.count, 1, "Only one prompt at a time")
        XCTAssertEqual(nestedResult, false)
        XCTAssertFalse(sut.isLocked)
    }

    func testUnlockWhileUnlockedDoesNotPrompt() async {
        let sut = makeSUT()

        let unlocked = await sut.unlock()

        XCTAssertTrue(unlocked)
        XCTAssertTrue(biometrics.reasons.isEmpty)
    }

    /// Regression: the lock screen stayed up after a successful unlock. Its
    /// cover read `isLocked` inside the lock state sink, which `@Published`
    /// fires before the value changes, so it still saw "locked".
    func testLockStateSubscribersSeeTheNewValue() async {
        preferences.isEnabled = true
        let sut = makeSUT()
        var seen: [(emitted: Bool, current: Bool)] = []
        let cancellable = sut.lockStatePublisher.sink { [unowned sut] value in
            seen.append((value, sut.isLocked))
        }
        defer { cancellable.cancel() }

        await sut.unlock()
        sut.appDidEnterBackground()

        XCTAssertEqual(seen.map(\.emitted), [true, false, true])
        XCTAssertEqual(seen.map(\.current), [true, false, true], "isLocked already holds the emitted value")
    }

    func testCoverModeAfterUnlockIsHiddenWhileActive() {
        XCTAssertEqual(AppLockCoverModel.mode(isLocked: true, isEnabled: true, isSceneActive: true), .locked)
        XCTAssertEqual(AppLockCoverModel.mode(isLocked: false, isEnabled: true, isSceneActive: true), .hidden)
        XCTAssertEqual(AppLockCoverModel.mode(isLocked: false, isEnabled: true, isSceneActive: false), .privacy)
        XCTAssertEqual(AppLockCoverModel.mode(isLocked: false, isEnabled: false, isSceneActive: false), .hidden)
    }

    func testBiometryComesFromTheAuthenticator() {
        biometrics.biometry = .touchID
        XCTAssertEqual(makeSUT().biometry, .touchID)
    }
}

// MARK: - Preferences and migration

final class AppLockPreferencesTests: XCTestCase {

    func testDefaultsOff() {
        let preferences = AppLockPreferences(storage: MockKeyStorable())

        XCTAssertFalse(preferences.isEnabled)
        XCTAssertEqual(preferences.interval, .immediately)
    }

    func testMigratesTheAuthenticatorLockOnce() {
        let storage = MockKeyStorable()
        storage.set(true, forKey: AppLockPreferences.LegacyAuthenticatorKey.requireFaceID)
        storage.set(AppLockInterval.fiveMinutes.rawValue, forKey: AppLockPreferences.LegacyAuthenticatorKey.lockInterval)
        let preferences = AppLockPreferences(storage: storage)

        preferences.migrateAuthenticatorLockIfNeeded()

        XCTAssertTrue(preferences.isEnabled, "Require Face ID carried over")
        XCTAssertEqual(preferences.interval, .fiveMinutes, "Same Lock After")
        XCTAssertNil(storage.bool(forKey: AppLockPreferences.LegacyAuthenticatorKey.requireFaceID), "Old key removed")
        XCTAssertNil(storage.int(forKey: AppLockPreferences.LegacyAuthenticatorKey.lockInterval))

        // Turned off afterwards: a later launch must not turn it on again.
        preferences.isEnabled = false
        storage.set(true, forKey: AppLockPreferences.LegacyAuthenticatorKey.requireFaceID)
        preferences.migrateAuthenticatorLockIfNeeded()
        XCTAssertFalse(preferences.isEnabled)
    }

    func testNothingToMigrateLeavesTheLockOff() {
        let storage = MockKeyStorable()
        storage.set(false, forKey: AppLockPreferences.LegacyAuthenticatorKey.requireFaceID)
        let preferences = AppLockPreferences(storage: storage)

        preferences.migrateAuthenticatorLockIfNeeded()

        XCTAssertFalse(preferences.isEnabled)
        XCTAssertEqual(storage.bool(forKey: AppLockPreferences.Key.didMigrateAuthenticatorLock), true)
    }

    func testMigrationKeepsAnAppLockAlreadyOn() {
        let storage = MockKeyStorable()
        storage.set(true, forKey: AppLockPreferences.LegacyAuthenticatorKey.requireFaceID)
        storage.set(AppLockInterval.fiveMinutes.rawValue, forKey: AppLockPreferences.LegacyAuthenticatorKey.lockInterval)
        let preferences = AppLockPreferences(storage: storage)
        preferences.isEnabled = true
        preferences.interval = .oneHour

        preferences.migrateAuthenticatorLockIfNeeded()

        XCTAssertEqual(preferences.interval, .oneHour)
    }

    @MainActor
    func testControllerStartsLockedAfterMigratingTheAuthenticatorLock() {
        let storage = MockKeyStorable()
        storage.set(true, forKey: AppLockPreferences.LegacyAuthenticatorKey.requireFaceID)

        let sut = AppLockController(
            preferences: AppLockPreferences(storage: storage),
            authenticator: MockDeviceOwnerAuthenticator(),
            notificationCenter: NotificationCenter()
        )

        XCTAssertTrue(sut.isEnabled)
        XCTAssertTrue(sut.isLocked)
    }

    func testIntervalAnalyticsValuesAreSnakeCase() {
        for interval in AppLockInterval.allCases {
            XCTAssertNotNil(interval.analyticsValue.range(of: "^[a-z][a-z_]*$", options: .regularExpression))
        }
        XCTAssertEqual(Set(AppLockInterval.allCases.map(\.analyticsValue)).count, AppLockInterval.allCases.count)
    }
}

// MARK: - Launch options

final class AppLockLaunchOptionsTests: XCTestCase {

    func testFakeLockOnlyWithTheFakeDataMode() {
        XCTAssertTrue(AppLockLaunchOptions(arguments: ["-StackFakeAppLock", "YES"], isFakeDataMode: true).usesFakeLock)
        XCTAssertFalse(AppLockLaunchOptions(arguments: ["-StackFakeAppLock", "YES"], isFakeDataMode: false).usesFakeLock)
        XCTAssertFalse(AppLockLaunchOptions(arguments: ["-StackFakeAppLock", "NO"], isFakeDataMode: true).usesFakeLock)
        XCTAssertFalse(AppLockLaunchOptions(arguments: [], isFakeDataMode: true).usesFakeLock)
    }

    func testFakeLockTurnsTheLockOnWithoutAutomaticPrompt() {
        let options = AppLockLaunchOptions(usesFakeLock: true)
        let preferences = AppLockPreferences(storage: MockKeyStorable())

        options.applyToPreferences(preferences)

        XCTAssertTrue(preferences.isEnabled)
        XCTAssertFalse(options.promptsAutomatically)
        XCTAssertTrue(options.authenticator is FakeDeviceOwnerAuthenticator)
    }

    func testAvailableKeepsTheLockOffWithTheFakeAuthenticator() {
        let options = AppLockLaunchOptions(arguments: ["-StackFakeAppLock", "available"], isFakeDataMode: true)
        let preferences = AppLockPreferences(storage: MockKeyStorable())

        options.applyToPreferences(preferences)

        XCTAssertFalse(options.usesFakeLock)
        XCTAssertFalse(preferences.isEnabled, "Off: the onboarding can offer it")
        XCTAssertTrue(options.authenticator is FakeDeviceOwnerAuthenticator)
        XCTAssertTrue(options.authenticator.canAuthenticate)
        XCTAssertFalse(options.promptsAutomatically)
        XCTAssertTrue(AppLockLaunchOptions(arguments: ["-StackFakeAppLock", "available"], isFakeDataMode: false).authenticator
                      is LocalDeviceOwnerAuthenticator)
    }

    func testWithoutTheSwitchNothingChanges() {
        let options = AppLockLaunchOptions(usesFakeLock: false)
        let preferences = AppLockPreferences(storage: MockKeyStorable())

        options.applyToPreferences(preferences)

        XCTAssertFalse(preferences.isEnabled)
        XCTAssertTrue(options.promptsAutomatically)
        XCTAssertTrue(options.authenticator is LocalDeviceOwnerAuthenticator)
    }
}

// MARK: - Deep links behind the lock

@MainActor
final class AppLockDeepLinkTests: XCTestCase {

    func testPendingLinkWaitsForTheUnlock() {
        let router = DeepLinkRouter(analytics: MockAnalyticsTracker())
        let lock = MockAppLock(isLocked: true)
        var received: [URL] = []
        let cancellable = router.pendingWhenUnlocked(lock).sink { received.append($0) }
        defer { cancellable.cancel() }

        router.open(DeepLink.testFlight.url, source: .notification)
        XCTAssertTrue(received.isEmpty, "Nothing opens behind the lock screen")

        lock.isLocked = false
        XCTAssertEqual(received, [DeepLink.testFlight.url], "Performed once unlocked")

        // Handled and cleared, like the Home's deep link modifier does.
        router.pending = nil
        lock.isLocked = true
        lock.isLocked = false
        XCTAssertEqual(received.count, 1, "A handled link never comes back")
    }

    func testPendingLinkOpensRightAwayWhileUnlocked() {
        let router = DeepLinkRouter(analytics: MockAnalyticsTracker())
        let lock = MockAppLock(isLocked: false)
        var received: [URL] = []
        let cancellable = router.pendingWhenUnlocked(lock).sink { received.append($0) }
        defer { cancellable.cancel() }

        router.open(DeepLink.testFlight.url)

        XCTAssertEqual(received, [DeepLink.testFlight.url])
    }
}
