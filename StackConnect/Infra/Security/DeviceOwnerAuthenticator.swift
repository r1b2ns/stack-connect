import Foundation
import LocalAuthentication

// MARK: - Biometry

/// What the device unlocks with: drives the app lock's titles and icons.
enum AppLockBiometry: Equatable, Sendable {
    case faceID
    case touchID
    case opticID
    /// No biometrics enrolled or available: the passcode only.
    case passcode

    /// SF Symbol of the Unlock button and the lock screen.
    var symbolName: String {
        switch self {
        case .faceID:   return "faceid"
        case .touchID:  return "touchid"
        case .opticID:  return "opticid"
        case .passcode: return "lock.fill"
        }
    }

    /// Settings › Security: the app lock toggle.
    var requireTitle: String {
        switch self {
        case .faceID:   return String(localized: "Require Face ID", comment: "Settings › Security: lock the app behind Face ID.")
        case .touchID:  return String(localized: "Require Touch ID", comment: "Settings › Security: lock the app behind Touch ID.")
        case .opticID:  return String(localized: "Require Optic ID", comment: "Settings › Security: lock the app behind Optic ID.")
        case .passcode: return String(localized: "Require Passcode", comment: "Settings › Security: lock the app behind the device passcode (no biometrics on this device).")
        }
    }
}

// MARK: - Owner authentication

/// Confirms the device owner: Face ID / Touch ID / Optic ID, or the passcode
/// as a fallback.
protocol DeviceOwnerAuthenticating: Sendable {
    /// The biometry this device offers right now.
    var biometry: AppLockBiometry { get }
    func authenticate(reason: String) async -> Bool
}

struct LocalDeviceOwnerAuthenticator: DeviceOwnerAuthenticating {

    var biometry: AppLockBiometry {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            return .passcode
        }
        switch context.biometryType {
        case .faceID:  return .faceID
        case .touchID: return .touchID
        case .opticID: return .opticID
        default:       return .passcode
        }
    }

    func authenticate(reason: String) async -> Bool {
        let context = LAContext()
        var error: NSError?
        // `.deviceOwnerAuthentication` falls back to the passcode when
        // biometrics are unavailable or fail.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            Log.print.warning("[AppLock] Owner authentication unavailable: \(error?.localizedDescription ?? "", privacy: .public)")
            return false
        }
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            Log.print.info("[AppLock] Owner authentication declined")
            return false
        }
    }
}
