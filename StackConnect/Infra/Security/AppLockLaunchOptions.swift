import Foundation

/// The launch switch of the app lock for UI tests (DEBUG, fake data mode only):
///
/// - `-StackFakeAppLock YES` turns the app lock on at launch (in the fake data
///   mode's own preferences store, never the real one) with a fake
///   authenticator that always succeeds and never shows a system prompt. The
///   lock screen does not prompt on its own then, so a test sees it and taps
///   Unlock.
/// - `-StackFakeAppLock available` keeps the lock off but uses the same fake
///   authenticator, so the device "can" lock: the onboarding offers its app
///   lock step (a simulator without a passcode never would).
///
/// Release builds, and launches without the switch, use the real
/// `LocalDeviceOwnerAuthenticator` and the user's own setting.
struct AppLockLaunchOptions {

    static let fakeAppLockArgumentKey = "StackFakeAppLock"

    /// Lock on, fake authenticator.
    let usesFakeLock: Bool
    /// Fake authenticator (lock on or off).
    let usesFakeAuthenticator: Bool

    static let current: AppLockLaunchOptions = {
        #if DEBUG
        return AppLockLaunchOptions(
            arguments: ProcessInfo.processInfo.arguments,
            isFakeDataMode: FakeDataMode.current.isEnabled
        )
        #else
        return AppLockLaunchOptions(usesFakeLock: false)
        #endif
    }()

    init(usesFakeLock: Bool, usesFakeAuthenticator: Bool? = nil) {
        self.usesFakeLock = usesFakeLock
        self.usesFakeAuthenticator = usesFakeAuthenticator ?? usesFakeLock
    }

    /// Reads `-StackFakeAppLock YES` (only together with the fake data mode).
    init(arguments: [String], isFakeDataMode: Bool) {
        guard isFakeDataMode,
              let index = arguments.firstIndex(of: "-\(Self.fakeAppLockArgumentKey)"),
              arguments.indices.contains(index + 1) else {
            self.init(usesFakeLock: false)
            return
        }
        let value = arguments[index + 1].lowercased()
        let locked = ["yes", "true", "1"].contains(value)
        self.init(usesFakeLock: locked, usesFakeAuthenticator: locked || value == "available")
    }

    var authenticator: DeviceOwnerAuthenticating {
        usesFakeAuthenticator ? FakeDeviceOwnerAuthenticator() : LocalDeviceOwnerAuthenticator()
    }

    /// The UI tests tap Unlock themselves.
    var promptsAutomatically: Bool { !usesFakeAuthenticator }

    /// Turns the lock on (immediately) before the controller reads it.
    func applyToPreferences(_ preferences: AppLockPreferences) {
        guard usesFakeLock else { return }
        preferences.isEnabled = true
        preferences.interval = .immediately
    }
}

/// UI tests' stand-in for Face ID: succeeds at once, no system prompt.
struct FakeDeviceOwnerAuthenticator: DeviceOwnerAuthenticating {
    var biometry: AppLockBiometry { .faceID }

    func authenticate(reason: String) async -> Bool {
        Log.print.info("[AppLock] Fake owner authentication (UI tests)")
        return true
    }
}
