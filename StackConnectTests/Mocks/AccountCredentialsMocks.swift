import Foundation
@testable import StackConnect

/// Face ID / passcode stand-in for the Credentials screen, with a scripted
/// answer.
final class MockSecretRevealAuthenticator: SecretRevealAuthenticating, @unchecked Sendable {
    var result: SecretRevealAuthResult
    private(set) var callCount = 0
    private(set) var reasons: [String] = []
    /// Called inside `authenticate`, before it answers (e.g. to background
    /// the app while the prompt is up).
    var onAuthenticate: (@MainActor () -> Void)?

    init(result: SecretRevealAuthResult = .authenticated) {
        self.result = result
    }

    func authenticate(reason: String) async -> SecretRevealAuthResult {
        callCount += 1
        reasons.append(reason)
        if let onAuthenticate { await onAuthenticate() }
        return result
    }
}

/// Records what was copied and with which options.
@MainActor
final class MockSecretPasteboard: SecretPasteboardWriting {
    private(set) var copies: [(text: String, options: SecretPasteboardOptions)] = []

    func copy(_ text: String, options: SecretPasteboardOptions) {
        copies.append((text, options))
    }
}
