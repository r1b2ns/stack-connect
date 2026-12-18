import CryptoKit
import DeviceCheck
import Foundation

// MARK: - Errors

/// What an App Attest call can fail with, reduced to what the relay client
/// acts on (`PushRelayClient`).
enum AppAttestError: Error, Equatable, Sendable {
    /// The stored key is unusable: it is gone (a reinstall keeps the key id
    /// in the Keychain, never the key) or was already attested. A new key
    /// fixes it. Comes from `DCError.invalidKey` and also from
    /// `DCError.invalidInput`: after a reinstall iOS reports the lost key id
    /// as `invalidInput`, not `invalidKey`. Our only other input, the
    /// `clientDataHash`, is always a 32-byte SHA-256, so `invalidInput` can
    /// only mean an unusable key id.
    case invalidKey
    /// `DCError.serverUnavailable`: Apple's attestation server didn't answer.
    /// Worth a retry after a short wait.
    case serverUnavailable
    /// `DCError.featureUnsupported`, or `isSupported` is `false` (Simulator,
    /// unsupported devices).
    case unsupported
    /// Any other failure (`unknownSystemFailure`, ...).
    case failed

    init(_ error: Error) {
        if let error = error as? AppAttestError {
            self = error
            return
        }
        guard let error = error as? DCError else {
            self = .failed
            return
        }
        switch error.code {
        case .invalidKey,
             .invalidInput:       self = .invalidKey
        case .serverUnavailable:  self = .serverUnavailable
        case .featureUnsupported: self = .unsupported
        default:                  self = .failed
        }
    }

    /// Fixed, non-identifying value for logs.
    var category: String {
        switch self {
        case .invalidKey:        return "invalid_key"
        case .serverUnavailable: return "server_unavailable"
        case .unsupported:       return "unsupported"
        case .failed:            return "failed"
        }
    }
}

// MARK: - Service

/// App Attest (`DCAppAttestService`) behind a protocol, so the relay client
/// can be tested without the Secure Enclave. Every method throws
/// `AppAttestError`.
protocol AppAttestServicing: Sendable {
    /// `false` on the Simulator and unsupported devices: the app then never
    /// attests and never signs a relay call.
    var isSupported: Bool { get }
    /// A new key pair in the Secure Enclave; its id (base64).
    func generateKey() async throws -> String
    /// The attestation object of `keyId` over `clientDataHash` (Apple's
    /// server signs it). A key can be attested only once.
    func attestKey(_ keyId: String, clientDataHash: Data) async throws -> Data
    /// The assertion object of `keyId` over `clientDataHash`.
    func generateAssertion(_ keyId: String, clientDataHash: Data) async throws -> Data
}

/// `AppAttestServicing` over `DCAppAttestService.shared`.
final class AppAttestService: AppAttestServicing, @unchecked Sendable {

    // `DCAppAttestService` is thread-safe; it is just not marked Sendable.
    private let service: DCAppAttestService

    init(service: DCAppAttestService = .shared) {
        self.service = service
    }

    var isSupported: Bool { service.isSupported }

    func generateKey() async throws -> String {
        guard isSupported else { throw AppAttestError.unsupported }
        do {
            return try await service.generateKey()
        } catch {
            throw AppAttestError(error)
        }
    }

    func attestKey(_ keyId: String, clientDataHash: Data) async throws -> Data {
        guard isSupported else { throw AppAttestError.unsupported }
        do {
            return try await service.attestKey(keyId, clientDataHash: clientDataHash)
        } catch {
            throw AppAttestError(error)
        }
    }

    func generateAssertion(_ keyId: String, clientDataHash: Data) async throws -> Data {
        guard isSupported else { throw AppAttestError.unsupported }
        do {
            return try await service.generateAssertion(keyId, clientDataHash: clientDataHash)
        } catch {
            throw AppAttestError(error)
        }
    }
}

// MARK: - Key store

/// Where the id of the App Attest key the relay accepted lives: the Keychain
/// (device-only, never synced to iCloud). The id survives a reinstall while
/// the key itself does not; the relay client then gets `.invalidKey` (iOS
/// reports `DCError.invalidKey` or `.invalidInput`) and attests a new key.
@MainActor
protocol AppAttestKeyStoring: AnyObject {
    var keyId: String? { get }
    func saveKeyId(_ keyId: String?)
}

@MainActor
final class AppAttestKeyStore: AppAttestKeyStoring {

    static let keyIdKey = "pushRelay.appAttestKeyId"

    private let keychain: KeyStorable

    init(keychain: KeyStorable = KeychainStorable.shared) {
        self.keychain = keychain
    }

    var keyId: String? {
        keychain.string(forKey: Self.keyIdKey)
    }

    func saveKeyId(_ keyId: String?) {
        if let keyId {
            keychain.set(keyId, forKey: Self.keyIdKey)
        } else {
            keychain.removeObject(forKey: Self.keyIdKey)
        }
    }
}

// MARK: - Hashing

extension Data {
    /// SHA-256 of these bytes.
    var sha256Digest: Data {
        Data(SHA256.hash(data: self))
    }

    /// Lowercase hex of the SHA-256 of these bytes.
    var sha256Hex: String {
        sha256Digest.pushTokenHex
    }
}
