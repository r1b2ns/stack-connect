import Foundation

/// Where a batch of imported codes came from.
enum AuthenticatorImportSource: String, Hashable, Sendable {
    /// Google Authenticator's "Transfer accounts › Export accounts" QR codes.
    case googleAuthenticator = "google_authenticator"
    /// A Bitwarden Authenticator or password manager unencrypted export file.
    case bitwarden = "bitwarden"
}

/// What an import source yielded: the codes we can add, and the entries we
/// can't, each with the reason. Holds secrets (in `drafts`): never log it.
struct AuthenticatorImportResult: Hashable, Sendable {
    var drafts: [AuthenticatorDraft] = []
    var skipped: [AuthenticatorImportSkip] = []

    /// Nothing at all was found (neither codes nor skipped entries).
    var isEmpty: Bool { drafts.isEmpty && skipped.isEmpty }

    mutating func append(_ other: AuthenticatorImportResult) {
        drafts += other.drafts
        skipped += other.skipped
    }
}

/// An entry of an import that can't be added.
struct AuthenticatorImportSkip: Hashable, Sendable {

    enum Reason: Hashable, Sendable {
        /// HOTP (counter-based) codes.
        case counterBased
        /// MD5 and other algorithms the generator doesn't support.
        case unsupportedAlgorithm(String)
        case unsupportedDigits
        case unsupportedPeriod
        /// Steam Guard codes (`steam://`).
        case steam
        case missingSecret
        case invalidSecret
        /// Anything else that couldn't be read.
        case unreadable
    }

    /// The entry's issuer / name, to tell the user which one was skipped.
    let title: String
    let reason: Reason

    /// The user-facing reason.
    var message: String {
        switch reason {
        case .counterBased:
            return String(localized: "Counter-based (HOTP) codes aren't supported yet.", comment: "Authenticator: a scanned QR code is an HOTP setup code.")
        case .unsupportedAlgorithm(let name):
            return String(localized: "The \(name) algorithm isn't supported.", comment: "Authenticator import: an entry uses an unsupported hash algorithm such as MD5. The parameter is the algorithm name.")
        case .unsupportedDigits, .unsupportedPeriod:
            return String(localized: "This code uses settings that aren't supported.", comment: "Authenticator import: an entry has unsupported digits or period.")
        case .steam:
            return String(localized: "Steam Guard codes aren't supported.", comment: "Authenticator import: a Bitwarden entry is a steam:// code.")
        case .missingSecret, .invalidSecret:
            return String(localized: "This entry has no valid setup key.", comment: "Authenticator import: an entry has no or an invalid secret.")
        case .unreadable:
            return String(localized: "This entry couldn't be read.", comment: "Authenticator import: an entry couldn't be parsed.")
        }
    }

    /// The skip reason for an `otpauth://` URI that didn't parse.
    static func reason(for error: Error) -> Reason {
        switch error as? OTPAuthURIParser.ParseError {
        case .unsupportedType(let type) where type == "hotp":
            return .counterBased
        case .missingSecret:
            return .missingSecret
        case .invalidSecret:
            return .invalidSecret
        case .unsupportedAlgorithm(let name):
            return .unsupportedAlgorithm(name.uppercased())
        case .unsupportedDigits:
            return .unsupportedDigits
        case .unsupportedPeriod:
            return .unsupportedPeriod
        case .unsupportedType, .notOTPAuth, .none:
            return .unreadable
        }
    }

    /// The title shown for an entry without any name.
    static var unnamedTitle: String {
        String(localized: "Unnamed code", comment: "Authenticator import: title of a skipped entry that has no name.")
    }
}
