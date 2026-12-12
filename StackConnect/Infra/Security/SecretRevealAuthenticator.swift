import Foundation
import LocalAuthentication

/// The answer of a device owner check made before a secret is shown or copied.
enum SecretRevealAuthResult: Equatable, Sendable {
    /// Face ID / Touch ID / Optic ID or the passcode confirmed the owner.
    case authenticated
    /// The prompt was cancelled or failed: the secret stays hidden.
    case denied
    /// The device has no passcode, so the owner can't be confirmed: secrets
    /// are never shown on such a device.
    case passcodeNotSet
}

/// Confirms the device owner before a secret leaves its mask (Settings ›
/// Accounts › an account › Credentials). Unlike `DeviceOwnerAuthenticating`
/// (the app lock), it tells a device without a passcode apart from a
/// cancelled prompt, so the screen can explain why nothing is revealed.
protocol SecretRevealAuthenticating: Sendable {
    func authenticate(reason: String) async -> SecretRevealAuthResult
}

struct LocalSecretRevealAuthenticator: SecretRevealAuthenticating {

    func authenticate(reason: String) async -> SecretRevealAuthResult {
        let context = LAContext()
        var error: NSError?
        // `.deviceOwnerAuthentication` falls back to the passcode when
        // biometrics are unavailable or fail.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            Log.print.warning("[Credentials] Owner authentication unavailable: \(error?.localizedDescription ?? "", privacy: .public)")
            if let error, error.domain == LAError.errorDomain, error.code == LAError.Code.passcodeNotSet.rawValue {
                return .passcodeNotSet
            }
            return .denied
        }
        do {
            let success = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            return success ? .authenticated : .denied
        } catch {
            Log.print.info("[Credentials] Owner authentication declined")
            return .denied
        }
    }
}
