import CryptoKit
import Foundation

/// HMAC algorithm of a TOTP account (`algorithm=` of an `otpauth://` URI).
enum OTPAlgorithm: String, Codable, CaseIterable, Hashable, Sendable {
    case sha1 = "SHA1"
    case sha256 = "SHA256"
    case sha512 = "SHA512"

    var displayName: String { rawValue.replacingOccurrences(of: "SHA", with: "SHA-") }
}

/// RFC 6238 time-based one-time passwords (RFC 4226 HOTP over a time counter),
/// computed with CryptoKit. Pure functions: no clock, no state.
enum TOTPGenerator {

    static let supportedDigits = [6, 8]
    static let supportedPeriods: [TimeInterval] = [30, 60]

    /// The moving factor for `date`: whole periods since the Unix epoch.
    static func counter(at date: Date, period: TimeInterval) -> UInt64 {
        guard period > 0 else { return 0 }
        let seconds = max(0, date.timeIntervalSince1970)
        return UInt64(floor(seconds / period))
    }

    /// The code for `date`, left-padded with zeros to `digits`.
    static func code(
        secret: Data,
        at date: Date,
        algorithm: OTPAlgorithm = .sha1,
        digits: Int = 6,
        period: TimeInterval = 30
    ) -> String {
        hotp(secret: secret, counter: counter(at: date, period: period), algorithm: algorithm, digits: digits)
    }

    /// RFC 4226 §5.3: HMAC of the big-endian counter, dynamic truncation, modulo 10^digits.
    static func hotp(secret: Data, counter: UInt64, algorithm: OTPAlgorithm, digits: Int) -> String {
        var bigEndian = counter.bigEndian
        let message = withUnsafeBytes(of: &bigEndian) { Data($0) }
        let key = SymmetricKey(data: secret)

        let mac: [UInt8]
        switch algorithm {
        case .sha1:   mac = Array(HMAC<Insecure.SHA1>.authenticationCode(for: message, using: key))
        case .sha256: mac = Array(HMAC<SHA256>.authenticationCode(for: message, using: key))
        case .sha512: mac = Array(HMAC<SHA512>.authenticationCode(for: message, using: key))
        }

        let offset = Int(mac[mac.count - 1] & 0x0F)
        let binary = (UInt32(mac[offset] & 0x7F) << 24)
            | (UInt32(mac[offset + 1]) << 16)
            | (UInt32(mac[offset + 2]) << 8)
            | UInt32(mac[offset + 3])

        let modulo = UInt32(pow(10, Double(digits)))
        let value = binary % modulo
        let text = String(value)
        return String(repeating: "0", count: max(0, digits - text.count)) + text
    }

    /// Whole seconds until the code changes (1...period).
    static func secondsRemaining(at date: Date, period: TimeInterval) -> Int {
        guard period > 0 else { return 0 }
        let elapsed = date.timeIntervalSince1970.truncatingRemainder(dividingBy: period)
        return max(1, Int(ceil(period - elapsed)))
    }

    /// Fraction of the period still left (1 → just changed, 0 → about to change).
    static func progressRemaining(at date: Date, period: TimeInterval) -> Double {
        guard period > 0 else { return 0 }
        let elapsed = date.timeIntervalSince1970.truncatingRemainder(dividingBy: period)
        return min(1, max(0, (period - elapsed) / period))
    }

    /// "123 456" / "1234 5678": two halves, easier to read out and type.
    static func formatted(_ code: String) -> String {
        guard code.count >= 6, code.count % 2 == 0 else { return code }
        let middle = code.index(code.startIndex, offsetBy: code.count / 2)
        return "\(code[..<middle]) \(code[middle...])"
    }
}
