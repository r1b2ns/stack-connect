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

    /// The `kind` of the onboarding's app lock events.
    var analyticsValue: String {
        switch self {
        case .faceID:   return "face_id"
        case .touchID:  return "touch_id"
        case .opticID:  return "optic_id"
        case .passcode: return "passcode"
        }
    }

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

/// How an owner authentication ended.
enum DeviceOwnerAuthenticationOutcome: Equatable, Sendable {
    case success
    /// The user (or the system) dismissed the prompt.
    case cancelled
    /// Not recognized, locked out, or unavailable.
    case failed
}

/// Confirms the device owner: Face ID / Touch ID / Optic ID, or the passcode
/// as a fallback.
protocol DeviceOwnerAuthenticating: Sendable {
    /// The biometry this device offers right now.
    var biometry: AppLockBiometry { get }
    /// The device can confirm its owner at all (a passcode is set): the app
    /// lock can be turned on.
    var canAuthenticate: Bool { get }
    func authenticate(reason: String) async -> Bool
    /// `authenticate(reason:)`, telling a cancelled prompt from a failure.
    func authenticateWithOutcome(reason: String) async -> DeviceOwnerAuthenticationOutcome
}

extension DeviceOwnerAuthenticating {
    var canAuthenticate: Bool { true }

    func authenticateWithOutcome(reason: String) async -> DeviceOwnerAuthenticationOutcome {
        await authenticate(reason: reason) ? .success : .cancelled
    }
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

    var canAuthenticate: Bool {
        var error: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
    }

    func authenticate(reason: String) async -> Bool {
        await authenticateWithOutcome(reason: reason) == .success
    }

    func authenticateWithOutcome(reason: String) async -> DeviceOwnerAuthenticationOutcome {
        let context = LAContext()
        var error: NSError?
        // `.deviceOwnerAuthentication` falls back to the passcode when
        // biometrics are unavailable or fail.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            Log.print.warning("[AppLock] Owner authentication unavailable: \(error?.localizedDescription ?? "", privacy: .public)")
            return .failed
        }
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) ? .success : .failed
        } catch let error as LAError where [.userCancel, .appCancel, .systemCancel].contains(error.code) {
            Log.print.info("[AppLock] Owner authentication cancelled")
            return .cancelled
        } catch {
            Log.print.info("[AppLock] Owner authentication declined")
            return .failed
        }
    }
}
