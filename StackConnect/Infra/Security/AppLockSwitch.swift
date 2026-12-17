import Foundation

/// Turns the app lock ("Require Face ID") on or off after the device owner
/// confirms it: the one path behind Settings › Security and the onboarding's
/// app lock step.
@MainActor
struct AppLockSwitch {

    let preferences: AppLockPreferences
    let lock: AppLocking
    let authenticator: DeviceOwnerAuthenticating

    /// The app's lock (`AppLockController.shared`) and its preferences.
    static func live() -> AppLockSwitch {
        AppLockSwitch(preferences: AppLockPreferences(), lock: AppLockController.shared,
                      authenticator: AppLockController.shared.authenticator)
    }

    var isEnabled: Bool { preferences.isEnabled }
    var biometry: AppLockBiometry { authenticator.biometry }
    /// A passcode is set: the lock can be turned on.
    var isAvailable: Bool { authenticator.canAuthenticate }

    /// Asks for Face ID / the passcode, then saves the setting and tells the
    /// lock. Nothing changes unless the owner confirmed it.
    func setEnabled(_ enabled: Bool) async -> DeviceOwnerAuthenticationOutcome {
        guard enabled != preferences.isEnabled else { return .success }
        let reason = enabled
            ? String(localized: "Turn on the app lock.", comment: "Settings › Security: Face ID / passcode prompt when turning the app lock on.")
            : String(localized: "Turn off the app lock.", comment: "Settings › Security: Face ID / passcode prompt when turning the app lock off.")
        let outcome = await authenticator.authenticateWithOutcome(reason: reason)
        guard outcome == .success else { return outcome }
        preferences.isEnabled = enabled
        lock.settingDidChange()
        Log.print.info("[AppLock] Require Face ID: \(enabled)")
        return .success
    }
}
