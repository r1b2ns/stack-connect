import Foundation
import CryptoKit

/// The field of an App Store Connect API key form a local format check
/// rejected. The raw values are the analytics `error_field` values: never
/// rename them.
enum AppStoreConnectKeyField: String, CaseIterable, Sendable {
    case issuerID = "issuer_id"
    case keyID = "key_id"
    case privateKey = "private_key"
    /// The Issuer ID and the Key ID look typed into each other's field.
    case swappedIDs = "swapped_ids"
}

/// The kind of App Store Connect API key, chosen on the account wizard's
/// Method step.
enum AppleAPIKeyType: String, CaseIterable, Sendable {
    /// Users and Access › Integrations › Team Keys (Admins): Issuer ID,
    /// Key ID, `.p8`.
    case team
    /// Users and Access › the user's own profile › "Individual API Key" ›
    /// Generate API Key (any user with that permission): Key ID and `.p8`,
    /// no Issuer ID (saved with an empty one; the core then signs an
    /// individual-key JWT).
    case individual
}

/// Why the App Store Connect API key form can't be sent to Apple: found
/// locally, before any network call.
struct AppStoreConnectKeyIssue: Error, Equatable, Sendable {
    let field: AppStoreConnectKeyField
    let message: String
}

/// Offline format checks and normalization of an App Store Connect API key
/// (Issuer ID, Key ID, `.p8`).
///
/// - Issuer ID: a team key's, a UUID. An individual key has none.
/// - Key ID: 8 to 20 uppercase letters and digits (team keys have 10,
///   individual keys 12 today; the range doesn't pin either).
/// - `.p8`: a P-256 private key, as the full PEM or its bare base64 body.
///
/// Never logs or returns any of the values it checks.
enum AppStoreConnectKeyFormat {

    // MARK: - Normalization

    /// Characters that sneak in when copying from web pages, PDFs or chats and
    /// are invisible in a text field: zero-width spaces / joiners, the word
    /// joiner, the byte order mark, soft hyphens and non-breaking spaces.
    private static let invisibleScalars: Set<Unicode.Scalar> = [
        "\u{00A0}", "\u{00AD}", "\u{180E}",
        "\u{200B}", "\u{200C}", "\u{200D}", "\u{200E}", "\u{200F}",
        "\u{2060}", "\u{2061}", "\u{2062}", "\u{2063}", "\u{2064}",
        "\u{FEFF}"
    ]

    /// Removes the invisible characters above, anywhere in `text`.
    static func removingInvisibleCharacters(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { !invisibleScalars.contains($0) }))
    }

    /// An Issuer ID or Key ID as typed or pasted, without surrounding
    /// whitespace / newlines and without invisible characters.
    static func normalizedID(_ text: String) -> String {
        removingInvisibleCharacters(text).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The base64 body of a pasted or imported `.p8`: PEM armor lines
    /// (`-----BEGIN … -----` / `-----END … -----`), whitespace, newlines,
    /// carriage returns and invisible characters removed. This is the format
    /// the Keychain item has always stored.
    static func normalizedPrivateKeyBody(_ text: String) -> String {
        var body = removingInvisibleCharacters(text)
        if let armor = try? NSRegularExpression(pattern: "-----(BEGIN|END)[^-]*-----") {
            body = armor.stringByReplacingMatches(
                in: body,
                range: NSRange(body.startIndex..., in: body),
                withTemplate: ""
            )
        }
        return String(body.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.map(Character.init))
    }

    // MARK: - Checks

    /// A UUID, in any letter case (`8-4-4-4-12` hex digits).
    static func isUUID(_ text: String) -> Bool {
        UUID(uuidString: text) != nil
    }

    /// The lengths a Key ID may have.
    static let keyIDLengths = 8...20

    /// Letters or digits in any case, of a Key ID's length: the shape of a
    /// Key ID typed where it doesn't belong.
    static func looksLikeKeyID(_ text: String) -> Bool {
        keyIDLengths.contains(text.count) && text.unicodeScalars.allSatisfy { isASCIIAlphanumeric($0) }
    }

    /// 8 to 20 uppercase letters (A–Z) or digits.
    static func isValidKeyID(_ text: String) -> Bool {
        keyIDLengths.contains(text.count)
            && text.unicodeScalars.allSatisfy { ("A"..."Z").contains($0) || ("0"..."9").contains($0) }
    }

    /// Whether `text` (full PEM or bare base64 body) is a P-256 private key in
    /// the PKCS#8 form App Store Connect downloads as `.p8`.
    static func isValidPrivateKey(_ text: String) -> Bool {
        let body = normalizedPrivateKeyBody(text)
        guard !body.isEmpty, Data(base64Encoded: body) != nil else { return false }
        return (try? P256.Signing.PrivateKey(pemRepresentation: pem(fromBody: body))) != nil
    }

    /// The first problem of the form of a `keyType` key, or `nil` when it
    /// can be sent to Apple. IDs are normalized (`normalizedID`) before being
    /// checked. An individual key's `issuerID` is ignored (it has none).
    static func issue(
        keyType: AppleAPIKeyType,
        issuerID rawIssuerID: String,
        keyID rawKeyID: String,
        privateKey: String
    ) -> AppStoreConnectKeyIssue? {
        let keyID = normalizedID(rawKeyID)

        switch keyType {
        case .team:
            let issuerID = normalizedID(rawIssuerID)
            if isUUID(keyID) || (!issuerID.isEmpty && !isUUID(issuerID) && looksLikeKeyID(issuerID)) {
                return AppStoreConnectKeyIssue(field: .swappedIDs, message: Copy.swappedIDs)
            }
            if issuerID.isEmpty {
                return AppStoreConnectKeyIssue(field: .issuerID, message: Copy.missingIssuerID)
            }
            if !isUUID(issuerID) {
                return AppStoreConnectKeyIssue(field: .issuerID, message: Copy.invalidIssuerID)
            }
        case .individual:
            if isUUID(keyID) {
                return AppStoreConnectKeyIssue(field: .keyID, message: Copy.issuerIDInKeyID)
            }
        }
        if keyID.isEmpty {
            return AppStoreConnectKeyIssue(field: .keyID, message: Copy.missingKeyID)
        }
        if !isValidKeyID(keyID) {
            return AppStoreConnectKeyIssue(field: .keyID, message: Copy.invalidKeyID)
        }
        if normalizedPrivateKeyBody(privateKey).isEmpty {
            return AppStoreConnectKeyIssue(field: .privateKey, message: Copy.missingPrivateKey)
        }
        if !isValidPrivateKey(privateKey) {
            return AppStoreConnectKeyIssue(field: .privateKey, message: Copy.invalidPrivateKey)
        }
        return nil
    }

    // MARK: - File name

    /// The Key ID in the name App Store Connect gives the downloaded key,
    /// `AuthKey_<KEYID>.p8`. A copy renamed by the system (`AuthKey_<KEYID> (1).p8`,
    /// `AuthKey_<KEYID>-1.p8`) still counts. `nil` for any other name.
    static func keyID(fromFileName fileName: String) -> String? {
        let name = normalizedID(fileName)
        let pattern = #"^AuthKey_([A-Z0-9]{8,20})(?:\s*\(\d+\)|[-_ ]\d+)?\.p8$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)),
              let range = Range(match.range(at: 1), in: name) else {
            return nil
        }
        let keyID = String(name[range])
        // The prefix and extension may be in any case; the Key ID itself may not.
        return isValidKeyID(keyID) ? keyID : nil
    }

    // MARK: - Private

    private static func isASCIIAlphanumeric(_ scalar: Unicode.Scalar) -> Bool {
        ("A"..."Z").contains(scalar) || ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar)
    }

    private static func pem(fromBody body: String) -> String {
        var lines: [Substring] = []
        var rest = Substring(body)
        while !rest.isEmpty {
            lines.append(rest.prefix(64))
            rest = rest.dropFirst(64)
        }
        return (["-----BEGIN PRIVATE KEY-----"] + lines.map(String.init) + ["-----END PRIVATE KEY-----"])
            .joined(separator: "\n")
    }

    enum Copy {
        static var swappedIDs: String {
            String(localized: "The Issuer ID and Key ID look swapped. The Issuer ID is a long code with dashes; the Key ID is the short code after AuthKey_ in the .p8 file name.",
                   comment: "Add App Store Connect account (team key): the Issuer ID and Key ID fields hold each other's value.")
        }
        static var missingIssuerID: String {
            String(localized: "Enter the Issuer ID shown at the top of the Team Keys page in App Store Connect.",
                   comment: "Add App Store Connect account (team key): the Issuer ID field is empty.")
        }
        static var invalidIssuerID: String {
            String(localized: "The Issuer ID isn't valid. Copy it from the top of the Team Keys page in App Store Connect.",
                   comment: "Add App Store Connect account (team key): the Issuer ID is not a UUID.")
        }
        static var issuerIDInKeyID: String {
            String(localized: "That's an Issuer ID, not a Key ID. Copy the Key ID shown next to your key in App Store Connect.",
                   comment: "Add App Store Connect account (individual key): a UUID was typed in the Key ID field.")
        }
        static var missingKeyID: String {
            String(localized: "Enter the Key ID shown next to your key in App Store Connect.",
                   comment: "Add App Store Connect account: the Key ID field is empty.")
        }
        static var invalidKeyID: String {
            String(localized: "The Key ID isn't valid. Copy it from the Key ID column in App Store Connect; it's the part after AuthKey_ in the .p8 file name.",
                   comment: "Add App Store Connect account: the Key ID is not 8 to 20 uppercase letters and digits.")
        }
        static var missingPrivateKey: String {
            String(localized: "Paste or import the .p8 private key file.",
                   comment: "Add App Store Connect account: the private key field is empty.")
        }
        static var invalidPrivateKey: String {
            String(localized: "The private key isn't a valid App Store Connect .p8 key. Import the AuthKey_<Key ID>.p8 file you downloaded, or paste its full content.",
                   comment: "Add App Store Connect account: the private key can't be read as a P-256 key.")
        }
    }
}
