import Foundation

/// Reads the two-factor codes of an unencrypted Bitwarden export:
///
/// - **Bitwarden Authenticator** `.json` (`{"encrypted": false, "items": [{"name",
///   "login": {"totp", "username"}}]}`) and `.csv`;
/// - **Bitwarden password manager** unencrypted vault `.json` (same item shape)
///   and `.csv` (`folder,favorite,type,name,notes,fields,reprompt,login_uri,
///   login_username,login_password,login_totp`).
///
/// `login.totp` / `login_totp` is an `otpauth://` URI or a bare Base32 secret
/// (then issuer = item name, account = username). Items without one are
/// ignored; `steam://` and unreadable values are skipped with a reason.
/// Encrypted exports are refused (`.encrypted`).
enum BitwardenExportParser {

    enum ParseError: Error, Equatable {
        /// `"encrypted": true` or a password-protected export.
        case encrypted
        /// Neither a Bitwarden JSON nor a CSV with a `login_totp` column.
        case unrecognized
    }

    static func parse(_ data: Data) throws -> AuthenticatorImportResult {
        guard var text = String(data: data, encoding: .utf8) else { throw ParseError.unrecognized }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{") {
            return try parseJSON(Data(trimmed.utf8))
        }
        return try parseCSV(trimmed)
    }

    /// The user-facing reason a file can't be imported.
    static func message(for error: Error) -> String {
        switch error as? ParseError {
        case .encrypted:
            return String(localized: "This export is encrypted. In Bitwarden, export again and choose an unencrypted .json or .csv file.", comment: "Authenticator import: the picked Bitwarden export is encrypted or password-protected.")
        case .unrecognized, .none:
            return String(localized: "This file isn't a Bitwarden export.", comment: "Authenticator import: the picked file isn't a Bitwarden JSON or CSV export.")
        }
    }

    // MARK: - JSON

    private static func parseJSON(_ data: Data) throws -> AuthenticatorImportResult {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw ParseError.unrecognized
        }
        if root["encrypted"] as? Bool == true || root["passwordProtected"] as? Bool == true {
            throw ParseError.encrypted
        }
        guard let items = root["items"] as? [[String: Any]] else { throw ParseError.unrecognized }

        var result = AuthenticatorImportResult()
        for item in items {
            let login = item["login"] as? [String: Any]
            guard let totp = login?["totp"] as? String else { continue }
            append(
                totp: totp,
                name: item["name"] as? String ?? "",
                username: login?["username"] as? String ?? "",
                to: &result
            )
        }
        return result
    }

    // MARK: - CSV

    private static func parseCSV(_ text: String) throws -> AuthenticatorImportResult {
        let rows = CSVParser.rows(in: text)
        guard let header = rows.first?.map({ $0.trimmingCharacters(in: .whitespaces).lowercased() }),
              let totpColumn = header.firstIndex(of: "login_totp") else {
            throw ParseError.unrecognized
        }
        let nameColumn = header.firstIndex(of: "name")
        let usernameColumn = header.firstIndex(of: "login_username")
        func value(_ row: [String], _ column: Int?) -> String {
            guard let column, column < row.count else { return "" }
            return row[column]
        }

        var result = AuthenticatorImportResult()
        for row in rows.dropFirst() {
            append(
                totp: value(row, totpColumn),
                name: value(row, nameColumn),
                username: value(row, usernameColumn),
                to: &result
            )
        }
        return result
    }

    // MARK: - Entries

    private static func append(totp: String, name: String, username: String, to result: inout AuthenticatorImportResult) {
        let value = totp.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return } // a login without two-factor code
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = [name, username].first { !$0.isEmpty } ?? AuthenticatorImportSkip.unnamedTitle
        let lowercased = value.lowercased()

        if lowercased.hasPrefix("steam://") {
            result.skipped.append(AuthenticatorImportSkip(title: title, reason: .steam))
        } else if lowercased.hasPrefix("otpauth://") {
            do {
                var draft = try OTPAuthURIParser.parse(value)
                if draft.issuer.isEmpty { draft.issuer = name }
                if draft.accountName.isEmpty { draft.accountName = username }
                result.drafts.append(draft)
            } catch {
                result.skipped.append(AuthenticatorImportSkip(title: title, reason: AuthenticatorImportSkip.reason(for: error)))
            }
        } else if lowercased.contains("://") {
            result.skipped.append(AuthenticatorImportSkip(title: title, reason: .unreadable))
        } else if let secret = try? Base32.decode(value), !secret.isEmpty {
            result.drafts.append(AuthenticatorDraft(issuer: name, accountName: username, secret: secret))
        } else {
            result.skipped.append(AuthenticatorImportSkip(title: title, reason: .invalidSecret))
        }
    }
}
