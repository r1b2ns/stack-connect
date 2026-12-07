import Foundation

/// One QR code of a Google Authenticator export ("Transfer accounts ›
/// Export accounts"): its codes and where it sits in a multi-QR export.
struct GoogleAuthenticatorMigrationBatch: Hashable, Sendable {
    let result: AuthenticatorImportResult
    /// How many QR codes the export has (at least 1).
    let batchSize: Int
    /// This code's position, from 0.
    let batchIndex: Int
    /// Shared by every QR code of one export (random, may be negative).
    let batchId: Int
}

/// Decodes `otpauth-migration://offline?data=<base64>` links, whose `data` is
/// a protobuf `MigrationPayload`:
///
///     message MigrationPayload {
///       repeated OtpParameters otp_parameters = 1;
///       int32 version = 2; int32 batch_size = 3; int32 batch_index = 4; int32 batch_id = 5;
///     }
///     message OtpParameters {
///       bytes secret = 1; string name = 2; string issuer = 3;
///       Algorithm algorithm = 4; DigitCount digits = 5; OtpType type = 6; int64 counter = 7;
///     }
///
/// `secret` is the raw key (not Base32). HOTP and MD5 entries are returned as
/// skipped, with their reason.
enum GoogleAuthenticatorMigrationParser {

    static let scheme = "otpauth-migration"

    enum ParseError: Error, Equatable {
        /// Not an `otpauth-migration://` link.
        case notMigration
        /// No `data` parameter.
        case missingData
        /// `data` isn't Base64.
        case invalidBase64
        /// `data` isn't a `MigrationPayload`.
        case malformedPayload
    }

    /// Whether `string` is a Google Authenticator export link (cheap check).
    static func isMigrationURI(_ string: String) -> Bool {
        string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix(scheme + ":")
    }

    static func parse(_ string: String) throws -> GoogleAuthenticatorMigrationBatch {
        guard isMigrationURI(string) else { throw ParseError.notMigration }
        guard let encoded = dataParameter(of: string.trimmingCharacters(in: .whitespacesAndNewlines)),
              !encoded.isEmpty else {
            throw ParseError.missingData
        }
        guard let payload = base64Data(encoded) else { throw ParseError.invalidBase64 }
        return try decodePayload(payload)
    }

    /// Decodes a raw `MigrationPayload`.
    static func decodePayload(_ data: Data) throws -> GoogleAuthenticatorMigrationBatch {
        let fields: [ProtobufReader.Field]
        do {
            fields = try ProtobufReader.fields(of: data)
        } catch {
            throw ParseError.malformedPayload
        }

        var result = AuthenticatorImportResult()
        var batchSize = 1
        var batchIndex = 0
        var batchId = 0
        for field in fields {
            switch (field.number, field.value) {
            case (1, .lengthDelimited(let message)):
                try appendEntry(message, to: &result)
            case (3, .varint(let value)):
                batchSize = max(1, int32(value))
            case (4, .varint(let value)):
                batchIndex = max(0, int32(value))
            case (5, .varint(let value)):
                batchId = int32(value)
            case (1, _), (2, .lengthDelimited), (3, _), (4, _), (5, _):
                // A known field with the wrong wire type.
                throw ParseError.malformedPayload
            default:
                continue // version, or a field added later
            }
        }
        return GoogleAuthenticatorMigrationBatch(result: result, batchSize: batchSize, batchIndex: batchIndex, batchId: batchId)
    }

    /// The user-facing reason an export code can't be read.
    static func message(for error: Error) -> String {
        String(localized: "This Google Authenticator export code couldn't be read.", comment: "Authenticator import: an otpauth-migration QR code is malformed.")
    }

    // MARK: - OtpParameters

    private static func appendEntry(_ message: Data, to result: inout AuthenticatorImportResult) throws {
        let fields: [ProtobufReader.Field]
        do {
            fields = try ProtobufReader.fields(of: message)
        } catch {
            throw ParseError.malformedPayload
        }

        var secret = Data()
        var name = ""
        var issuerField = ""
        var algorithm: UInt64 = 0
        var digits: UInt64 = 0
        var type: UInt64 = 0
        for field in fields {
            switch field.number {
            case 1: secret = field.value.dataValue ?? secret
            case 2: name = field.value.stringValue ?? name
            case 3: issuerField = field.value.stringValue ?? issuerField
            case 4: algorithm = field.value.varintValue ?? algorithm
            case 5: digits = field.value.varintValue ?? digits
            case 6: type = field.value.varintValue ?? type
            default: continue // counter, unknown fields
            }
        }

        let (issuer, accountName) = splitName(name, issuerField: issuerField)
        let title = [issuer, accountName].first { !$0.isEmpty } ?? AuthenticatorImportSkip.unnamedTitle
        func skip(_ reason: AuthenticatorImportSkip.Reason) {
            result.skipped.append(AuthenticatorImportSkip(title: title, reason: reason))
        }

        // OtpType: 0 unspecified (treated as TOTP), 1 HOTP, 2 TOTP.
        guard type != 1 else { return skip(.counterBased) }
        guard type == 0 || type == 2 else { return skip(.unreadable) }

        // Algorithm: 0 unspecified → SHA1, 1 SHA1, 2 SHA256, 3 SHA512, 4 MD5.
        let otpAlgorithm: OTPAlgorithm
        switch algorithm {
        case 0, 1: otpAlgorithm = .sha1
        case 2:    otpAlgorithm = .sha256
        case 3:    otpAlgorithm = .sha512
        case 4:    return skip(.unsupportedAlgorithm("MD5"))
        default:   return skip(.unsupportedAlgorithm("#\(algorithm)"))
        }

        // DigitCount: 0 unspecified → 6, 1 six, 2 eight.
        let digitCount: Int
        switch digits {
        case 0, 1: digitCount = 6
        case 2:    digitCount = 8
        default:   return skip(.unsupportedDigits)
        }

        guard !secret.isEmpty else { return skip(.missingSecret) }

        result.drafts.append(AuthenticatorDraft(
            issuer: issuer,
            accountName: accountName,
            secret: secret,
            algorithm: otpAlgorithm,
            digits: digitCount
        ))
    }

    /// "Issuer:account" → the account after the colon; the issuer field wins
    /// over the prefix when present.
    static func splitName(_ name: String, issuerField: String) -> (issuer: String, account: String) {
        let issuer = issuerField.trimmingCharacters(in: .whitespaces)
        guard let colon = name.firstIndex(of: ":") else {
            return (issuer, name.trimmingCharacters(in: .whitespaces))
        }
        let prefix = name[..<colon].trimmingCharacters(in: .whitespaces)
        let account = name[name.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        return (issuer.isEmpty ? prefix : issuer, account)
    }

    // MARK: - Link and Base64

    /// The raw value of the `data` query parameter, percent-decoded. Parsed by
    /// hand: `URLComponents` refuses some links QR readers produce, and turns
    /// nothing into spaces, but we need `+` kept as is.
    private static func dataParameter(of link: String) -> String? {
        guard let query = link.split(separator: "?", maxSplits: 1).dropFirst().first else { return nil }
        for pair in query.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0].lowercased() == "data" else { continue }
            let raw = String(parts[1])
            return raw.removingPercentEncoding ?? raw
        }
        return nil
    }

    /// Standard or URL-safe Base64, padded or not. A `+` some readers turned
    /// into a space is restored.
    static func base64Data(_ string: String) -> Data? {
        var text = string
            .replacingOccurrences(of: " ", with: "+")
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
            .filter { !$0.isNewline }
        while text.hasSuffix("=") { text.removeLast() }
        let remainder = text.count % 4
        guard remainder != 1 else { return nil }
        if remainder > 0 {
            text += String(repeating: "=", count: 4 - remainder)
        }
        return Data(base64Encoded: text)
    }

    /// An `int32` field: negative values are encoded as 10-byte varints.
    private static func int32(_ value: UInt64) -> Int {
        Int(Int32(truncatingIfNeeded: value))
    }
}
