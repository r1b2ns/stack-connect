import Foundation

// MARK: - Relay refusals

/// A 401 of the relay's App Attest gate (`{"error": "attest_..."}`), told
/// apart from the plain `unauthorized` (unknown device). Internal to
/// `PushRelayClient`: callers only ever see `PushRelayError`.
enum PushRelayAttestRejection: Error, Equatable, Sendable {
    /// `attest_required`: the write call carried no valid assertion (none,
    /// stale timestamp, counter out of order, unknown key), or a production
    /// device registered without an attestation.
    case required
    /// `attest_challenge`: the challenge expired or was already used.
    case challenge
    /// `attest_invalid`: Apple's attestation didn't verify.
    case invalid
    /// `attest_environment`: a production device attested with the
    /// development environment.
    case environment

    init?(code: String) {
        switch code {
        case "attest_required":    self = .required
        case "attest_challenge":   self = .challenge
        case "attest_invalid":     self = .invalid
        case "attest_environment": self = .environment
        default:                   return nil
        }
    }

    /// The 401 body's `error`, when it is one of the App Attest refusals.
    static func from(body: Data) -> PushRelayAttestRejection? {
        struct Wire: Decodable { let error: String? }
        guard let code = (try? JSONDecoder().decode(Wire.self, from: body))?.error else { return nil }
        return PushRelayAttestRejection(code: code)
    }

    /// Fixed value for logs.
    var category: String {
        switch self {
        case .required:    return "attest_required"
        case .challenge:   return "attest_challenge"
        case .invalid:     return "attest_invalid"
        case .environment: return "attest_environment"
        }
    }
}

// MARK: - Wire

/// `attestation` of `POST /v1/devices` and the body of
/// `POST /v1/devices/me/attest`: the key id (as `generateKey()` returned it),
/// the attestation object (standard base64) and the challenge it signed.
struct PushRelayAttestation: Encodable, Equatable, Sendable {
    let keyId: String
    let attestation: String
    let challenge: String
}

/// `POST /v1/attest/challenge`.
struct PushRelayAttestChallenge: Decodable, Equatable, Sendable {
    let challenge: String
    let expiresIn: Int?
}

// MARK: - Assertion

/// What a signed write call proves (relay `assertionClientData`): the
/// UTF-8 of `"METHOD\n/path\n<hex SHA-256 of the body>\n<timestamp>"`. The
/// assertion signs its SHA-256.
enum PushRelayAssertion {
    static let timestampHeader = "X-Attest-Timestamp"
    static let assertionHeader = "X-Attest-Assertion"

    /// `path`: the URL path only, no query. `body`: the exact bytes sent
    /// (`nil`: none, hashed as empty data).
    static func clientData(method: String, path: String, body: Data?, timestamp: String) -> Data {
        let bodyHash = (body ?? Data()).sha256Hex
        return Data("\(method.uppercased())\n\(path)\n\(bodyHash)\n\(timestamp)".utf8)
    }

    /// Whether `method path` must carry an assertion once the device is
    /// attested: every write except leaving (`DELETE /v1/devices/me`) and
    /// attesting (`POST /v1/devices/me/attest`).
    static func isSigned(method: String, path: String) -> Bool {
        let method = method.uppercased()
        guard method != "GET" else { return false }
        if method == "DELETE", path == "/v1/devices/me" { return false }
        if method == "POST", path == "/v1/devices/me/attest" { return false }
        return true
    }
}

// MARK: - Serial gate

/// Lets one signed write call through at a time, in arrival order: the relay
/// requires each assertion's counter to be higher than the last one it
/// accepted, so two calls signed in one order must not reach it in the
/// other. Not reentrant.
@MainActor
final class PushRelaySerialGate {

    private var isBusy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        guard isBusy else {
            isBusy = true
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    /// Hands the gate to the next waiter (it stays busy), else frees it.
    func release() {
        if waiters.isEmpty {
            isBusy = false
        } else {
            waiters.removeFirst().resume()
        }
    }

    func run<T>(_ body: () async throws -> T) async rethrows -> T {
        await acquire()
        defer { release() }
        return try await body()
    }
}
