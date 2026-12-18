import Foundation
@testable import StackConnect

/// `AppAttestServicing` without the Secure Enclave: keys are `key-1`,
/// `key-2`, ...; the attestation of a key is the UTF-8 of
/// `attestation-<keyId>`; each assertion is the UTF-8 of `assertion-<n>`
/// (n counts every assertion made, like the real counter). Records every
/// call with its client data hash.
final class MockAppAttestService: AppAttestServicing, @unchecked Sendable {

    private let lock = NSLock()
    private var _isSupported = true
    private var keyCount = 0
    private var assertionCount = 0
    private var _attestErrors: [AppAttestError] = []
    private var _assertionErrors: [AppAttestError] = []
    private var _invalidKeys: Set<String> = []
    private var _attestCalls: [(keyId: String, clientDataHash: Data)] = []
    private var _assertionCalls: [(keyId: String, clientDataHash: Data)] = []
    private var _generatedKeys: [String] = []

    var isSupported: Bool {
        get { lock.withLock { _isSupported } }
        set { lock.withLock { _isSupported = newValue } }
    }

    /// Thrown in order by the next `attestKey` calls.
    var attestErrors: [AppAttestError] {
        get { lock.withLock { _attestErrors } }
        set { lock.withLock { _attestErrors = newValue } }
    }

    /// Thrown in order by the next `generateAssertion` calls.
    var assertionErrors: [AppAttestError] {
        get { lock.withLock { _assertionErrors } }
        set { lock.withLock { _assertionErrors = newValue } }
    }

    /// Keys whose assertions throw `.invalidKey` (gone after a reinstall).
    var invalidKeys: Set<String> {
        get { lock.withLock { _invalidKeys } }
        set { lock.withLock { _invalidKeys = newValue } }
    }

    var attestCalls: [(keyId: String, clientDataHash: Data)] { lock.withLock { _attestCalls } }
    var assertionCalls: [(keyId: String, clientDataHash: Data)] { lock.withLock { _assertionCalls } }
    var generatedKeys: [String] { lock.withLock { _generatedKeys } }

    static func attestation(of keyId: String) -> Data { Data("attestation-\(keyId)".utf8) }

    func generateKey() async throws -> String {
        lock.withLock {
            keyCount += 1
            let keyId = "key-\(keyCount)"
            _generatedKeys.append(keyId)
            return keyId
        }
    }

    func attestKey(_ keyId: String, clientDataHash: Data) async throws -> Data {
        try lock.withLock {
            _attestCalls.append((keyId, clientDataHash))
            if !_attestErrors.isEmpty { throw _attestErrors.removeFirst() }
            return Self.attestation(of: keyId)
        }
    }

    func generateAssertion(_ keyId: String, clientDataHash: Data) async throws -> Data {
        try lock.withLock {
            _assertionCalls.append((keyId, clientDataHash))
            if _invalidKeys.contains(keyId) { throw AppAttestError.invalidKey }
            if !_assertionErrors.isEmpty { throw _assertionErrors.removeFirst() }
            assertionCount += 1
            return Data("assertion-\(assertionCount)".utf8)
        }
    }
}

/// `AppAttestKeyStoring` in memory.
@MainActor
final class InMemoryAppAttestKeyStore: AppAttestKeyStoring {
    var keyId: String?

    init(keyId: String? = nil) {
        self.keyId = keyId
    }

    func saveKeyId(_ keyId: String?) {
        self.keyId = keyId
    }
}
