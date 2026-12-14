import Foundation
import APIProviderFirebase

/// Why a pasted / imported Firebase service account key can't be used, found
/// offline before any network call. `message` is the user-facing copy;
/// `analyticsFailure` the fixed values `create_account` reports.
enum FirebaseServiceAccountKeyIssue: Error, Equatable, Sendable {
    case empty
    /// Not a JSON object (or a known field of the wrong JSON type).
    case notJSON
    /// The app's Firebase config file (`google-services.json` or the text of
    /// `GoogleService-Info.plist`) instead of a service account key.
    case appConfigFile
    /// A JSON declaring a `type` other than `service_account`.
    case notServiceAccount
    case missingField(Field)
    /// The `private_key` is there but is not a readable RSA key.
    case unreadablePrivateKey

    /// The key-file fields signing in needs, named as they appear in the JSON
    /// (also the `error_field` values).
    enum Field: String, CaseIterable, Sendable {
        case projectId = "project_id"
        case clientEmail = "client_email"
        case privateKey = "private_key"
    }

    /// The `error_code` sent with `error_category=validation`.
    enum Code: String, CaseIterable, Sendable {
        case empty = "empty"
        case notJSON = "not_json"
        case appConfigFile = "app_config_file"
        case wrongType = "wrong_type"
        case missingField = "missing_field"
        case unreadablePrivateKey = "unreadable_private_key"
    }

    var code: Code {
        switch self {
        case .empty: return .empty
        case .notJSON: return .notJSON
        case .appConfigFile: return .appConfigFile
        case .notServiceAccount: return .wrongType
        case .missingField: return .missingField
        case .unreadablePrivateKey: return .unreadablePrivateKey
        }
    }

    var message: String {
        switch self {
        case .empty:
            return String(localized: "Service Account JSON is required.")
        case .notJSON:
            return String(localized: "This isn't a valid JSON file. Paste or import the full service account key downloaded from Firebase Console.")
        case .appConfigFile:
            return String(localized: "This is your app's Firebase config file (google-services.json / GoogleService-Info.plist), not a service account key. In Firebase Console › Project settings › Service accounts, tap \"Generate new private key\" and import that .json file.")
        case .notServiceAccount:
            return String(localized: "This JSON isn't a service account key. In Firebase Console › Project settings › Service accounts, tap \"Generate new private key\" and import that .json file.")
        case .missingField(let field):
            return String(localized: "The service account key is missing \"\(field.rawValue)\". Download a new JSON key from Firebase Console.")
        case .unreadablePrivateKey:
            return String(localized: "The private key in this file can't be read. Download a new JSON key from Firebase Console.")
        }
    }

    /// `error_category=validation`, `error_code`, and `error_field` for a
    /// missing / unreadable field. Never the file's content.
    var analyticsFailure: AnalyticsFailure {
        let field: AnalyticsErrorField?
        switch self {
        case .missingField(let missing): field = AnalyticsErrorField(missing)
        case .unreadablePrivateKey: field = .privateKey
        case .empty, .notJSON, .appConfigFile, .notServiceAccount: field = nil
        }
        return AnalyticsFailure(category: .validation, field: field, errorCode: code.rawValue)
    }
}

/// Offline format check of a Firebase service account JSON key (Add Account),
/// before `FirebaseConfiguration` is built and before any network call.
enum FirebaseServiceAccountKeyFormat {

    /// The first problem of `json`, or `nil` when it looks like a usable key.
    static func issue(in json: String) -> FirebaseServiceAccountKeyIssue? {
        let trimmed = json.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .empty }
        if isAppConfigFile(trimmed) { return .appConfigFile }

        let file: GoogleServiceAccountKeyFile
        do {
            file = try GoogleServiceAccountKeyFile.decode(trimmed)
        } catch {
            return .notJSON
        }
        guard file.isServiceAccountType else { return .notServiceAccount }
        if file.clientEmail == nil { return .missingField(.clientEmail) }
        if file.privateKey == nil { return .missingField(.privateKey) }
        if file.projectId == nil { return .missingField(.projectId) }
        return nil
    }

    /// Builds the configuration of a key that passed `issue(in:)`: decoding
    /// and RSA key failures become an issue, never raw framework text.
    static func configuration(fromJSON json: String) throws -> FirebaseConfiguration {
        if let issue = issue(in: json) { throw issue }
        let data = Data(json.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        do {
            return try FirebaseConfiguration(serviceAccountJSON: data)
        } catch let error as FirebaseAuthError {
            switch error {
            case .invalidPrivateKey, .secKeyCreationFailed:
                throw FirebaseServiceAccountKeyIssue.unreadablePrivateKey
            case .invalidJWTPayload, .signingFailed, .tokenExchangeFailed, .invalidTokenResponse:
                throw error
            }
        } catch is DecodingError {
            // Unreachable once `issue(in:)` passed; never surface its text.
            throw FirebaseServiceAccountKeyIssue.notJSON
        }
    }

    // MARK: - App config file

    /// Top-level keys of `google-services.json` (Android app config).
    private static let googleServicesKeys: Set<String> = ["project_info", "client", "configuration_version"]
    /// Keys of `GoogleService-Info.plist` (Apple app config).
    private static let googleServiceInfoKeys = ["GOOGLE_APP_ID", "GCM_SENDER_ID"]

    /// `google-services.json`, or the text of `GoogleService-Info.plist` (XML
    /// or pasted key/value pairs).
    static func isAppConfigFile(_ text: String) -> Bool {
        if let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] {
            return !googleServicesKeys.isDisjoint(with: object.keys) && object["private_key"] == nil
        }
        return googleServiceInfoKeys.contains { text.contains($0) }
    }
}

extension AnalyticsErrorField {
    init(_ field: FirebaseServiceAccountKeyIssue.Field) {
        switch field {
        case .projectId: self = .projectId
        case .clientEmail: self = .clientEmail
        case .privateKey: self = .privateKey
        }
    }
}
