import Foundation

/// Parses the `otpauth://` URIs of two-factor setup QR codes (Google
/// Authenticator "Key Uri Format"):
///
///     otpauth://totp/ACME%20Co:john@example.com?secret=JBSWY3DPEHPK3PXP&issuer=ACME%20Co&algorithm=SHA1&digits=6&period=30
///
/// The issuer comes from the `issuer` parameter, or else from the label
/// prefix before `:`. Only TOTP is supported in this version: `hotp` URIs are
/// refused with `.unsupportedType`.
enum OTPAuthURIParser {

    enum ParseError: Error, Equatable {
        /// Not an `otpauth://` URI at all.
        case notOTPAuth
        /// `otpauth://hotp/…` or another type.
        case unsupportedType(String)
        case missingSecret
        case invalidSecret
        case unsupportedAlgorithm(String)
        case unsupportedDigits(String)
        case unsupportedPeriod(String)
    }

    static func parse(_ string: String) throws -> AuthenticatorDraft {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        // Some generators leave spaces unencoded, which `URLComponents` refuses.
        let components = URLComponents(string: trimmed)
            ?? URLComponents(string: trimmed.replacingOccurrences(of: " ", with: "%20"))
        guard let components,
              components.scheme?.lowercased() == "otpauth" else {
            throw ParseError.notOTPAuth
        }

        let type = (components.host ?? "").lowercased()
        guard type == "totp" else {
            throw type.isEmpty ? ParseError.notOTPAuth : ParseError.unsupportedType(type)
        }

        var parameters: [String: String] = [:]
        for item in components.queryItems ?? [] {
            // First occurrence wins; names are case-insensitive in practice.
            let name = item.name.lowercased()
            if parameters[name] == nil, let value = item.value {
                parameters[name] = value
            }
        }

        guard let secretText = parameters["secret"], !secretText.isEmpty else {
            throw ParseError.missingSecret
        }
        guard let secret = try? Base32.decode(secretText), !secret.isEmpty else {
            throw ParseError.invalidSecret
        }

        // `URLComponents.path` is already percent-decoded.
        var label = components.path
        if label.hasPrefix("/") { label.removeFirst() }
        let (labelIssuer, accountName) = splitLabel(label)

        let issuerParameter = parameters["issuer"]?.trimmingCharacters(in: .whitespaces)
        let issuer = (issuerParameter?.isEmpty == false ? issuerParameter : labelIssuer) ?? ""

        var draft = AuthenticatorDraft(issuer: issuer, accountName: accountName, secret: secret)

        if let algorithm = parameters["algorithm"] {
            guard let value = OTPAlgorithm(rawValue: algorithm.uppercased().replacingOccurrences(of: "-", with: "")) else {
                throw ParseError.unsupportedAlgorithm(algorithm)
            }
            draft.algorithm = value
        }
        if let digits = parameters["digits"] {
            guard let value = Int(digits), TOTPGenerator.supportedDigits.contains(value) else {
                throw ParseError.unsupportedDigits(digits)
            }
            draft.digits = value
        }
        if let period = parameters["period"] {
            guard let value = Int(period), value > 0, value <= 300 else {
                throw ParseError.unsupportedPeriod(period)
            }
            draft.period = TimeInterval(value)
        }
        return draft
    }

    /// "Issuer:account" → ("Issuer", "account"); "account" → (nil, "account").
    private static func splitLabel(_ label: String) -> (issuer: String?, account: String) {
        guard let colon = label.firstIndex(of: ":") else {
            return (nil, label.trimmingCharacters(in: .whitespaces))
        }
        let issuer = label[..<colon].trimmingCharacters(in: .whitespaces)
        let account = label[label.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        return (issuer.isEmpty ? nil : issuer, account)
    }

    /// The user-facing reason a scanned code can't be added.
    static func message(for error: Error) -> String {
        switch error as? ParseError {
        case .unsupportedType:
            return String(localized: "Counter-based (HOTP) codes aren't supported yet.", comment: "Authenticator: a scanned QR code is an HOTP setup code.")
        case .missingSecret, .invalidSecret:
            return String(localized: "This QR code has no valid setup key.", comment: "Authenticator: a scanned otpauth QR code has no or an invalid secret.")
        case .unsupportedAlgorithm, .unsupportedDigits, .unsupportedPeriod:
            return String(localized: "This QR code uses settings that aren't supported.", comment: "Authenticator: a scanned otpauth QR code has an unsupported algorithm, digits or period.")
        case .notOTPAuth, .none:
            return String(localized: "This isn't a two-factor setup QR code.", comment: "Authenticator: the scanned QR code is not an otpauth URI.")
        }
    }
}
